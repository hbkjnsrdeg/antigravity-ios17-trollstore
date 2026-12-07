import Foundation
import Network
import Combine

final class SelfSignedTLSDelegate: NSObject, URLSessionDelegate {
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
            Task { await evaluateChannels(forceCheck: true) }
        }
    }
    @Published var autoSwitchInterval: TimeInterval = 15 {
        didSet {
            UserDefaults.standard.set(autoSwitchInterval, forKey: Keys.autoSwitchInterval)
            restartHealthTimer()
        }
    }

    @Published private(set) var activeChannel: ActiveChannel = .checking
    @Published private(set) var activeBaseURL: URL?
    @Published private(set) var lanLatencyMs: Int?
    @Published private(set) var relayLatencyMs: Int?
    @Published private(set) var networkTransport: NetworkTransport = .wifi
    @Published private(set) var statusMessage: String = "正在初始化双通道..."
    @Published private(set) var lastCheckedAt: Date?

    private enum Keys {
        static let profiles = "ag_native_profiles_v2"
        static let selectedProfileID = "ag_native_selected_profile_v2"
        static let channelMode = "ag_native_channel_mode_v2"
        static let autoSwitchInterval = "ag_native_interval_v2"
    }

    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.antigravity.remote.path-monitor")
    private var healthTimer: Timer?
    private var isEvaluating = false

    var currentProfile: ServerProfile {
        if let id = selectedProfileID,
           let found = profiles.first(where: { $0.id == id }) {
            return found
        }
        return profiles.first ?? ServerProfile()
    }

    var currentAuthToken: String {
        KeychainStore.loadToken(for: currentProfile.id)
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
        Task { await evaluateChannels(forceCheck: true) }
    }

    deinit {
        pathMonitor.cancel()
        healthTimer?.invalidate()
    }

    // MARK: - Profile & Token Management

    func updateProfile(_ profile: ServerProfile, token: String? = nil) {
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
        if let token = token {
            KeychainStore.saveToken(token, for: profile.id)
        }
        if selectedProfileID == nil {
            selectedProfileID = profile.id
        }
        Task { await evaluateChannels(forceCheck: true) }
    }

    func selectProfile(_ id: UUID) {
        selectedProfileID = id
        Task { await evaluateChannels(forceCheck: true) }
    }

    func deleteProfiles(at offsets: IndexSet) {
        for index in offsets {
            KeychainStore.deleteToken(for: profiles[index].id)
        }
        profiles.remove(atOffsets: offsets)
        if profiles.isEmpty {
            let fallback = ServerProfile()
            profiles = [fallback]
            selectedProfileID = fallback.id
        } else if let selected = selectedProfileID,
                  !profiles.contains(where: { $0.id == selected }) {
            selectedProfileID = profiles.first?.id
        }
        Task { await evaluateChannels(forceCheck: true) }
    }

    func applyBonjourService(name: String, urlString: String, createNewProfile: Bool) {
        if createNewProfile {
            let newProfile = ServerProfile(
                name: name.isEmpty ? "局域网节点" : name,
                lanURL: urlString,
                relayURL: currentProfile.relayURL,
                apiPrefix: currentProfile.apiPrefix,
                wsPath: currentProfile.wsPath,
                healthPath: currentProfile.healthPath,
                allowInsecureTLS: true
            )
            profiles.append(newProfile)
            selectedProfileID = newProfile.id
        } else {
            var updated = currentProfile
            updated.lanURL = urlString
            if updated.name == "默认 Antigravity 节点" && !name.isEmpty {
                updated.name = name
            }
            updateProfile(updated)
            return
        }
        Task { await evaluateChannels(forceCheck: true) }
    }

    // MARK: - Endpoint Builders

    func makeAPIURL(path: String) -> URL? {
        guard let base = activeBaseURL else { return nil }
        let prefix = currentProfile.apiPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPrefix = prefix.hasPrefix("/") ? prefix : "/\(prefix)"
        let cleanPath = path.hasPrefix("/") ? path : "/\(path)"
        let combined = cleanPrefix == "/" ? cleanPath : "\(cleanPrefix)\(cleanPath)"
        return URL(string: base.absoluteString + combined)
    }

    func makeWebSocketURL(sessionId: String) -> URL? {
        guard let base = activeBaseURL,
              var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.scheme = (components.scheme == "https") ? "wss" : "ws"
        let wsPrefix = currentProfile.wsPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanWS = wsPrefix.hasPrefix("/") ? wsPrefix : "/\(wsPrefix)"
        components.path = "\(cleanWS)/sessions/\(sessionId)"
        let token = currentAuthToken
        if !token.isEmpty {
            components.queryItems = [URLQueryItem(name: "token", value: token)]
        }
        return components.url
    }

    func makeURLSession(timeout: TimeInterval = 20) -> URLSession {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = max(timeout * 2, 60)
        let delegate = SelfSignedTLSDelegate(allowInsecure: currentProfile.allowInsecureTLS)
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    // MARK: - Dual-Channel Auto-Switch

    func evaluateChannels(forceCheck: Bool) async {
        guard !isEvaluating else { return }
        isEvaluating = true
        defer {
            isEvaluating = false
            lastCheckedAt = Date()
        }

        let profile = currentProfile

        if networkTransport == .offline {
            activeChannel = .offline
            activeBaseURL = nil
            statusMessage = "设备离线，请检查网络连接"
            return
        }

        if forceCheck {
            activeChannel = .checking
            statusMessage = "正在探测局域网 / 中转通道..."
        }

        switch channelMode {
        case .lanOnly:
            await applyFixedChannel(target: .lan, url: profile.resolvedLANURL, profile: profile)
        case .relayOnly:
            await applyFixedChannel(target: .relay, url: profile.resolvedRelayURL, profile: profile)
        case .auto:
            await evaluateAutoChannels(profile: profile)
        }
    }

    func reportTransportFailure() {
        guard channelMode == .auto else { return }
        let profile = currentProfile
        if activeChannel == .lan, let relay = profile.resolvedRelayURL {
            lanLatencyMs = nil
            activeChannel = .relay
            activeBaseURL = relay
            statusMessage = "局域网请求异常，已自动故障转移至中转通道"
        } else {
            Task { await evaluateChannels(forceCheck: false) }
        }
    }

    private func evaluateAutoChannels(profile: ServerProfile) async {
        let lanURL = profile.resolvedLANURL
        let relayURL = profile.resolvedRelayURL

        // On Cellular, route straight to Relay without wasting time probing LAN.
        if networkTransport == .cellular {
            lanLatencyMs = nil
            if let relay = relayURL {
                let rtt = await probe(baseURL: relay, profile: profile, timeout: 4.5)
                relayLatencyMs = rtt
                activeChannel = .relay
                activeBaseURL = relay
                statusMessage = rtt != nil ? "蜂窝网络 · 中转通道 (\(rtt!)ms)" : "蜂窝网络 · 使用中转通道"
            } else {
                activeChannel = .offline
                activeBaseURL = nil
                statusMessage = "蜂窝网络下请先配置中转节点地址"
            }
            return
        }

        // On Wi-Fi / Wired, prefer LAN direct first.
        if let lan = lanURL {
            let lanRTT = await probe(baseURL: lan, profile: profile, timeout: 2.0)
            lanLatencyMs = lanRTT
            if let rtt = lanRTT {
                activeChannel = .lan
                activeBaseURL = lan
                statusMessage = "局域网直连已就绪 (\(rtt)ms)"
                return
            }
        } else {
            lanLatencyMs = nil
        }

        // Fall back to Relay.
        if let relay = relayURL {
            let relayRTT = await probe(baseURL: relay, profile: profile, timeout: 4.5)
            relayLatencyMs = relayRTT
            activeChannel = .relay
            activeBaseURL = relay
            if let rtt = relayRTT {
                statusMessage = lanURL == nil
                    ? "中转通道已就绪 (\(rtt)ms)"
                    : "局域网不可达 · 已自动切至中转 (\(rtt)ms)"
            } else {
                statusMessage = "已切换至中转通道（等待节点响应）"
            }
        } else {
            activeChannel = .offline
            activeBaseURL = nil
            statusMessage = "未配置可用节点，请通过 Bonjour 扫描或手动填写"
        }
    }

    private func applyFixedChannel(target: ActiveChannel, url: URL?, profile: ServerProfile) async {
        guard let url = url else {
            activeChannel = .offline
            activeBaseURL = nil
            statusMessage = target == .lan ? "未配置局域网地址" : "未配置中转地址"
            return
        }
        let rtt = await probe(baseURL: url, profile: profile, timeout: target == .lan ? 2.5 : 4.5)
        if target == .lan {
            lanLatencyMs = rtt
        } else {
            relayLatencyMs = rtt
        }
        activeChannel = target
        activeBaseURL = url
        statusMessage = rtt != nil ? "\(target.label) (\(rtt!)ms)" : "\(target.label)（探测超时）"
    }

    private func probe(baseURL: URL, profile: ServerProfile, timeout: TimeInterval) async -> Int? {
        let path = profile.healthPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let probeURL: URL
        if path.isEmpty || path == "/" {
            probeURL = baseURL
        } else {
            let clean = path.hasPrefix("/") ? path : "/\(path)"
            probeURL = URL(string: baseURL.absoluteString + clean) ?? baseURL
        }

        var request = URLRequest(url: probeURL)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let token = KeychainStore.loadToken(for: profile.id)
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        let delegate = SelfSignedTLSDelegate(allowInsecure: profile.allowInsecureTLS)
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let start = CFAbsoluteTimeGetCurrent()
        do {
            let (_, response) = try await session.data(for: request)
            let ms = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000))
            if let http = response as? HTTPURLResponse, (100...499).contains(http.statusCode) {
                return ms
            }
            return nil
        } catch {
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
                    await self.evaluateChannels(forceCheck: false)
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
                    await self.evaluateChannels(forceCheck: false)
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
            let fallback = ServerProfile()
            profiles = [fallback]
            selectedProfileID = fallback.id
        }

        if let idStr = UserDefaults.standard.string(forKey: Keys.selectedProfileID),
           let uuid = UUID(uuidString: idStr),
           profiles.contains(where: { $0.id == uuid }) {
            selectedProfileID = uuid
        } else {
            selectedProfileID = profiles.first?.id
        }

        if let modeRaw = UserDefaults.standard.string(forKey: Keys.channelMode),
           let mode = ChannelMode(rawValue: modeRaw) {
            channelMode = mode
        }

        let interval = UserDefaults.standard.double(forKey: Keys.autoSwitchInterval)
        if interval >= 5 {
            autoSwitchInterval = interval
        }
    }

    private func persistProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(data, forKey: Keys.profiles)
        }
    }
}
