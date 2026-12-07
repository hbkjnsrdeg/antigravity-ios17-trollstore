import Foundation
import Network
import Combine

private final class InsecureTLSDelegate: NSObject, URLSessionDelegate {
    let allowInsecure: Bool

    init(allowInsecure: Bool) {
        self.allowInsecure = allowInsecure
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if allowInsecure,
           challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}

@MainActor
final class ConnectionManager: ObservableObject {
    @Published var profiles: [ServerProfile] = [] {
        didSet { persistProfiles() }
    }
    @Published var selectedProfileID: UUID? {
        didSet {
            UserDefaults.standard.set(selectedProfileID?.uuidString, forKey: Keys.selectedProfileID)
        }
    }
    @Published var channelMode: ChannelMode = .auto {
        didSet {
            UserDefaults.standard.set(channelMode.rawValue, forKey: Keys.channelMode)
            Task { await evaluateChannels(forceReload: false) }
        }
    }
    @Published var autoSwitchInterval: TimeInterval = 15 {
        didSet {
            UserDefaults.standard.set(autoSwitchInterval, forKey: Keys.autoSwitchInterval)
            restartHealthTimer()
        }
    }

    @Published private(set) var activeChannel: ActiveChannel = .checking
    @Published private(set) var activeURL: URL?
    @Published private(set) var lanLatencyMs: Int?
    @Published private(set) var relayLatencyMs: Int?
    @Published private(set) var networkTransport: NetworkTransport = .wifi
    @Published private(set) var statusMessage: String = "正在初始化连接..."
    @Published private(set) var lastCheckedAt: Date?

    private enum Keys {
        static let profiles = "ag_server_profiles_v1"
        static let selectedProfileID = "ag_selected_profile_id_v1"
        static let channelMode = "ag_channel_mode_v1"
        static let autoSwitchInterval = "ag_auto_switch_interval_v1"
    }

    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.antigravity.remote.network-monitor")
    private var healthTimer: Timer?
    private var isEvaluating = false

    var currentProfile: ServerProfile {
        if let id = selectedProfileID,
           let found = profiles.first(where: { $0.id == id }) {
            return found
        }
        return profiles.first ?? ServerProfile()
    }

    var activeLatencyMs: Int? {
        switch activeChannel {
        case .lan: return lanLatencyMs
        case .relay: return relayLatencyMs
        case .checking, .offline: return nil
        }
    }

    init() {
        loadPersistedState()
        startNetworkMonitor()
        restartHealthTimer()
        Task { await evaluateChannels(forceReload: true) }
    }

    deinit {
        pathMonitor.cancel()
        healthTimer?.invalidate()
    }

    // MARK: - Profile Management

    func updateProfile(_ profile: ServerProfile) {
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
        if selectedProfileID == nil {
            selectedProfileID = profile.id
        }
        Task { await evaluateChannels(forceReload: true) }
    }

    func selectProfile(_ id: UUID) {
        selectedProfileID = id
        Task { await evaluateChannels(forceReload: true) }
    }

    func deleteProfiles(at offsets: IndexSet) {
        profiles.remove(atOffsets: offsets)
        if profiles.isEmpty {
            let fallback = ServerProfile()
            profiles = [fallback]
            selectedProfileID = fallback.id
        } else if let selected = selectedProfileID,
                  !profiles.contains(where: { $0.id == selected }) {
            selectedProfileID = profiles.first?.id
        }
        Task { await evaluateChannels(forceReload: true) }
    }

    func applyBonjourService(name: String, urlString: String, createNewProfile: Bool) {
        if createNewProfile {
            var newProfile = ServerProfile(
                name: name,
                lanURL: urlString,
                relayURL: currentProfile.relayURL,
                healthPath: currentProfile.healthPath,
                allowInsecureTLS: true,
                useDesktopUserAgent: currentProfile.useDesktopUserAgent
            )
            if newProfile.name.isEmpty {
                newProfile.name = "局域网主机"
            }
            profiles.append(newProfile)
            selectedProfileID = newProfile.id
        } else {
            var updated = currentProfile
            updated.lanURL = urlString
            if updated.name == "默认主机" && !name.isEmpty {
                updated.name = name
            }
            updateProfile(updated)
            return
        }
        Task { await evaluateChannels(forceReload: true) }
    }

    // MARK: - Channel Evaluation & Dual-Channel Switching

    func evaluateChannels(forceReload: Bool) async {
        guard !isEvaluating else { return }
        isEvaluating = true
        defer {
            isEvaluating = false
            lastCheckedAt = Date()
        }

        let profile = currentProfile

        if networkTransport == .offline {
            activeChannel = .offline
            statusMessage = "当前设备无网络连接"
            return
        }

        if forceReload {
            activeChannel = .checking
            statusMessage = "正在检测最佳通道..."
        }

        switch channelMode {
        case .lanOnly:
            await applySingleChannel(
                target: .lan,
                url: profile.resolvedLANURL,
                healthPath: profile.healthPath,
                allowInsecureTLS: profile.allowInsecureTLS
            )

        case .relayOnly:
            await applySingleChannel(
                target: .relay,
                url: profile.resolvedRelayURL,
                healthPath: profile.healthPath,
                allowInsecureTLS: profile.allowInsecureTLS
            )

        case .auto:
            await evaluateAutoMode(profile: profile)
        }
    }

    func reportWebViewLoadFailure() {
        guard channelMode == .auto else { return }
        let profile = currentProfile
        if activeChannel == .lan, let relayURL = profile.resolvedRelayURL {
            lanLatencyMs = nil
            activeChannel = .relay
            activeURL = relayURL
            statusMessage = "局域网加载失败，已自动切换至中转通道"
        } else if activeChannel == .relay,
                  networkTransport != .cellular,
                  let lanURL = profile.resolvedLANURL {
            Task {
                let probe = await probeEndpoint(
                    baseURL: lanURL,
                    healthPath: profile.healthPath,
                    timeout: 2.0,
                    allowInsecureTLS: profile.allowInsecureTLS
                )
                if let latency = probe {
                    lanLatencyMs = latency
                    activeChannel = .lan
                    activeURL = lanURL
                    statusMessage = "中转异常，已切换至局域网直连 (\(latency)ms)"
                }
            }
        }
    }

    private func evaluateAutoMode(profile: ServerProfile) async {
        let lanURL = profile.resolvedLANURL
        let relayURL = profile.resolvedRelayURL

        // On cellular, skip LAN probe and use Relay directly to avoid unnecessary timeout delay.
        if networkTransport == .cellular {
            lanLatencyMs = nil
            if let relay = relayURL {
                let relayRTT = await probeEndpoint(
                    baseURL: relay,
                    healthPath: profile.healthPath,
                    timeout: 4.5,
                    allowInsecureTLS: profile.allowInsecureTLS
                )
                relayLatencyMs = relayRTT
                activeChannel = .relay
                activeURL = relay
                if let rtt = relayRTT {
                    statusMessage = "蜂窝网络 · 已走中转通道 (\(rtt)ms)"
                } else {
                    statusMessage = "蜂窝网络 · 正在使用中转通道"
                }
            } else {
                activeChannel = .offline
                statusMessage = "蜂窝网络下未配置中转地址"
            }
            return
        }

        // Wi-Fi / Wired: prefer LAN if configured and reachable.
        if let lan = lanURL {
            let lanRTT = await probeEndpoint(
                baseURL: lan,
                healthPath: profile.healthPath,
                timeout: 2.2,
                allowInsecureTLS: profile.allowInsecureTLS
            )
            lanLatencyMs = lanRTT
            if let rtt = lanRTT {
                activeChannel = .lan
                activeURL = lan
                statusMessage = "局域网直连可用 (\(rtt)ms)"
                return
            }
        } else {
            lanLatencyMs = nil
        }

        // LAN unreachable or not configured -> fall back to Relay.
        if let relay = relayURL {
            let relayRTT = await probeEndpoint(
                baseURL: relay,
                healthPath: profile.healthPath,
                timeout: 4.5,
                allowInsecureTLS: profile.allowInsecureTLS
            )
            relayLatencyMs = relayRTT
            activeChannel = .relay
            activeURL = relay
            if let rtt = relayRTT {
                statusMessage = lanURL == nil
                    ? "未配置局域网 · 已走中转通道 (\(rtt)ms)"
                    : "局域网不可达 · 已自动切换至中转 (\(rtt)ms)"
            } else {
                statusMessage = "已回退至中转通道（探测超时，仍尝试加载）"
            }
        } else {
            activeChannel = .offline
            activeURL = nil
            statusMessage = "局域网不可达且未配置中转地址"
        }
    }

    private func applySingleChannel(
        target: ActiveChannel,
        url: URL?,
        healthPath: String,
        allowInsecureTLS: Bool
    ) async {
        guard let url = url else {
            activeChannel = .offline
            activeURL = nil
            statusMessage = target == .lan ? "未配置局域网地址" : "未配置中转地址"
            return
        }

        let rtt = await probeEndpoint(
            baseURL: url,
            healthPath: healthPath,
            timeout: target == .lan ? 2.5 : 4.5,
            allowInsecureTLS: allowInsecureTLS
        )

        if target == .lan {
            lanLatencyMs = rtt
        } else {
            relayLatencyMs = rtt
        }

        activeChannel = target
        activeURL = url
        if let rtt = rtt {
            statusMessage = "\(target.label) (\(rtt)ms)"
        } else {
            statusMessage = "\(target.label)（健康检查无响应，尝试直接加载）"
        }
    }

    private func probeEndpoint(
        baseURL: URL,
        healthPath: String,
        timeout: TimeInterval,
        allowInsecureTLS: Bool
    ) async -> Int? {
        let probeURL: URL
        let trimmedPath = healthPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedPath.isEmpty || trimmedPath == "/" {
            probeURL = baseURL
        } else if let combined = URL(string: trimmedPath, relativeTo: baseURL)?.absoluteURL {
            probeURL = combined
        } else {
            probeURL = baseURL
        }

        var request = URLRequest(url: probeURL)
        request.httpMethod = "HEAD"
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        let delegate = InsecureTLSDelegate(allowInsecure: allowInsecureTLS)
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let start = CFAbsoluteTimeGetCurrent()
        do {
            let (_, response) = try await session.data(for: request)
            let elapsedMs = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000))
            if let http = response as? HTTPURLResponse {
                // 2xx, 3xx, 401/403 (auth required), 405 (HEAD not allowed) all confirm server reachability.
                if (100...499).contains(http.statusCode) {
                    return elapsedMs
                }
            }
            return elapsedMs
        } catch {
            // Retry with lightweight GET if HEAD was rejected at transport/proxy layer
            var getRequest = request
            getRequest.httpMethod = "GET"
            do {
                let (_, response) = try await session.data(for: getRequest)
                let elapsedMs = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000))
                if let http = response as? HTTPURLResponse, (100...499).contains(http.statusCode) {
                    return elapsedMs
                }
            } catch {
                return nil
            }
            return nil
        }
    }

    // MARK: - Network Monitor & Timer

    private func startNetworkMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let transport: NetworkTransport
            if path.status != .satisfied {
                transport = .offline
            } else if path.usesInterfaceType(.wifi) {
                transport = .wifi
            } else if path.usesInterfaceType(.wiredEthernet) {
                transport = .wired
            } else if path.usesInterfaceType(.cellular) {
                transport = .cellular
            } else {
                transport = .other
            }

            Task { @MainActor [weak self] in
                guard let self = self else { return }
                let changed = self.networkTransport != transport
                self.networkTransport = transport
                if changed {
                    await self.evaluateChannels(forceReload: false)
                }
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    private func restartHealthTimer() {
        healthTimer?.invalidate()
        guard autoSwitchInterval >= 5 else { return }
        healthTimer = Timer.scheduledTimer(withTimeInterval: autoSwitchInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.channelMode == .auto {
                    await self.evaluateChannels(forceReload: false)
                }
            }
        }
    }

    // MARK: - Persistence

    private func loadPersistedState() {
        if let data = UserDefaults.standard.data(forKey: Keys.profiles),
           let decoded = try? JSONDecoder().decode([ServerProfile].self, from: data),
           !decoded.isEmpty {
            profiles = decoded
        } else {
            let defaultProfile = ServerProfile()
            profiles = [defaultProfile]
            selectedProfileID = defaultProfile.id
        }

        if let idString = UserDefaults.standard.string(forKey: Keys.selectedProfileID),
           let uuid = UUID(uuidString: idString),
           profiles.contains(where: { $0.id == uuid }) {
            selectedProfileID = uuid
        } else {
            selectedProfileID = profiles.first?.id
        }

        if let modeRaw = UserDefaults.standard.string(forKey: Keys.channelMode),
           let mode = ChannelMode(rawValue: modeRaw) {
            channelMode = mode
        }

        let savedInterval = UserDefaults.standard.double(forKey: Keys.autoSwitchInterval)
        if savedInterval >= 5 {
            autoSwitchInterval = savedInterval
        }
    }

    private func persistProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(data, forKey: Keys.profiles)
        }
    }
}
