import Foundation
import Network
import Observation

final class SelfSignedTLSDelegate: NSObject, URLSessionDelegate {
    let allowInsecure: Bool

    init(allowInsecure: Bool) {
        self.allowInsecure = allowInsecure
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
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
@Observable
final class TransportRouter {
    var nodes: [EndpointNode] = [] {
        didSet { persistNodes() }
    }

    var routingStrategy: RoutingStrategy = .smartAuto {
        didSet {
            UserDefaults.standard.set(routingStrategy.rawValue, forKey: Keys.routingStrategy)
            Task { await probeAllNodes(reason: "策略变更") }
        }
    }

    var pinnedNodeID: UUID? {
        didSet {
            UserDefaults.standard.set(pinnedNodeID?.uuidString, forKey: Keys.pinnedNodeID)
        }
    }

    var streamTransportMode: StreamTransportMode = .auto {
        didSet {
            UserDefaults.standard.set(streamTransportMode.rawValue, forKey: Keys.streamTransportMode)
        }
    }

    var autoProbeInterval: TimeInterval = 20 {
        didSet {
            UserDefaults.standard.set(autoProbeInterval, forKey: Keys.autoProbeInterval)
            restartProbeTimer()
        }
    }

    private(set) var activeNode: EndpointNode?
    private(set) var nodeLatencies: [UUID: Int] = [:]
    private(set) var nodeReachable: [UUID: Bool] = [:]
    private(set) var networkTransport: NetworkTransport = .wifi
    private(set) var isProbing: Bool = false
    private(set) var statusMessage: String = "尚未配置节点，请导入原生链接或扫描局域网"
    private(set) var lastProbedAt: Date?

    let logger: DiagnosticLogStore

    private enum Keys {
        static let nodes = "agy_ios17_nodes_v1"
        static let routingStrategy = "agy_ios17_routing_strategy_v1"
        static let pinnedNodeID = "agy_ios17_pinned_node_v1"
        static let streamTransportMode = "agy_ios17_stream_mode_v1"
        static let autoProbeInterval = "agy_ios17_probe_interval_v1"
    }

    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.antigravity.remote.ios17.path")
    private nonisolated(unsafe) var probeTimer: Timer?

    init(logger: DiagnosticLogStore) {
        self.logger = logger
        loadPersistedState()
        startNetworkMonitor()
        restartProbeTimer()
        Task { await probeAllNodes(reason: "启动初始化") }
    }

    deinit {
        pathMonitor.cancel()
        probeTimer?.invalidate()
    }

    // MARK: - Computed Helpers

    func nodes(in category: RouteCategory) -> [EndpointNode] {
        nodes
            .filter { $0.category == category }
            .sorted { lhs, rhs in
                if lhs.priority != rhs.priority {
                    return lhs.priority < rhs.priority
                }
                return lhs.createdAt < rhs.createdAt
            }
    }

    var activeLatencyMs: Int? {
        guard let id = activeNode?.id else { return nil }
        return nodeLatencies[id]
    }

    var activeAuthToken: String {
        guard let id = activeNode?.id else { return "" }
        return KeychainStore.loadToken(for: id)
    }

    // MARK: - Node CRUD & Import

    func upsertNode(_ node: EndpointNode, token: String? = nil) {
        if let idx = nodes.firstIndex(where: { $0.id == node.id }) {
            nodes[idx] = node
        } else {
            nodes.append(node)
        }
        if let token {
            KeychainStore.saveToken(token, for: node.id)
        }
        logger.log(.info, category: "Router", "已保存节点「\(node.name)」(\(node.category.badgeText))")
        Task { await probeAllNodes(reason: "节点更新") }
    }

    func deleteNode(_ id: UUID) {
        KeychainStore.deleteToken(for: id)
        nodes.removeAll { $0.id == id }
        nodeLatencies.removeValue(forKey: id)
        nodeReachable.removeValue(forKey: id)
        if pinnedNodeID == id {
            pinnedNodeID = nil
            if routingStrategy == .pinnedNode {
                routingStrategy = .smartAuto
            }
        }
        if activeNode?.id == id {
            activeNode = nil
        }
        Task { await probeAllNodes(reason: "节点删除") }
    }

    func pinAndActivate(_ node: EndpointNode) {
        pinnedNodeID = node.id
        routingStrategy = .pinnedNode
        activeNode = node
        statusMessage = "已固定使用：\(node.name)"
        logger.log(.info, category: "Router", "手动切换并固定节点：\(node.name)")
    }

    func addBonjourNode(name: String, urlString: String) -> EndpointNode {
        if var existing = nodes.first(where: { $0.category == .lan && $0.baseURL == urlString }) {
            existing.name = name.isEmpty ? existing.name : name
            existing.isEnabled = true
            upsertNode(existing)
            return existing
        }
        let node = EndpointNode(
            name: name.isEmpty ? "局域网节点" : name,
            category: .lan,
            baseURL: urlString,
            priority: 1,
            engineMode: .autoDetect,
            allowInsecureTLS: true
        )
        upsertNode(node)
        return node
    }

    @discardableResult
    func importLink(_ raw: String, activateImmediately: Bool = true) -> EndpointNode? {
        guard let parsed = NativeLinkParser.parse(raw) else {
            logger.log(.warning, category: "Import", "无法解析链接：\(raw.prefix(64))")
            return nil
        }

        let targetNode: EndpointNode
        if var existing = nodes.first(where: {
            $0.baseURL == parsed.node.baseURL ||
            (!parsed.node.remoteSessionID.isEmpty && $0.remoteSessionID == parsed.node.remoteSessionID)
        }) {
            existing.baseURL = parsed.node.baseURL
            existing.directRemoteURL = parsed.node.directRemoteURL
            existing.accountEmail = parsed.node.accountEmail
            existing.isEnabled = true
            targetNode = existing
        } else {
            targetNode = parsed.node
        }

        upsertNode(targetNode, token: parsed.extractedToken)
        logger.log(.success, category: "Import", "已导入\(targetNode.category.displayName)：\(targetNode.name)")

        if activateImmediately {
            if targetNode.category == .nativeLink {
                pinnedNodeID = targetNode.id
                routingStrategy = .pinnedNode
                activeNode = targetNode
                statusMessage = "已接入原生远程链接：\(targetNode.name)"
            } else {
                Task { await probeAllNodes(reason: "导入新节点") }
            }
        }
        return targetNode
    }

    @discardableResult
    func importLinksBatch(_ multiline: String) -> [EndpointNode] {
        let parsedList = NativeLinkParser.parseBatch(multiline)
        guard !parsedList.isEmpty else { return [] }

        var imported: [EndpointNode] = []
        for (offset, parsed) in parsedList.enumerated() {
            var candidate = parsed.node
            if candidate.category == .relay {
                candidate.priority = 10 + offset
            }
            if let saved = upsertImportedNode(candidate, token: parsed.extractedToken) {
                imported.append(saved)
            }
        }

        if imported.count == 1, let only = imported.first, only.category == .nativeLink {
            pinnedNodeID = only.id
            routingStrategy = .pinnedNode
            activeNode = only
            statusMessage = "已接入原生远程链接：\(only.name)"
        } else {
            Task { await probeAllNodes(reason: "批量导入 \(imported.count) 个节点") }
        }
        return imported
    }

    private func upsertImportedNode(_ node: EndpointNode, token: String?) -> EndpointNode? {
        let targetNode: EndpointNode
        if var existing = nodes.first(where: {
            $0.baseURL == node.baseURL ||
            (!node.remoteSessionID.isEmpty && $0.remoteSessionID == node.remoteSessionID)
        }) {
            existing.baseURL = node.baseURL
            existing.directRemoteURL = node.directRemoteURL
            existing.accountEmail = node.accountEmail
            existing.isEnabled = true
            targetNode = existing
        } else {
            targetNode = node
        }

        if let idx = nodes.firstIndex(where: { $0.id == targetNode.id }) {
            nodes[idx] = targetNode
        } else {
            nodes.append(targetNode)
        }
        if let token {
            KeychainStore.saveToken(token, for: targetNode.id)
        }
        logger.log(.success, category: "Import", "已导入\(targetNode.category.displayName)：\(targetNode.name)")
        return targetNode
    }

    // MARK: - Concurrent Multi-Channel Probing & Selection

    func probeAllNodes(reason: String = "手动测速") async {
        guard !isProbing else { return }
        isProbing = true
        defer {
            isProbing = false
            lastProbedAt = Date()
        }

        let enabledNodes = nodes.filter(\.isEnabled)
        guard !enabledNodes.isEmpty else {
            activeNode = nil
            statusMessage = "暂无节点，请粘贴原生链接、添加中转或扫描局域网"
            return
        }

        if networkTransport == .offline {
            activeNode = nil
            statusMessage = "当前设备无网络连接"
            logger.log(.warning, category: "Network", "设备处于离线状态")
            return
        }

        logger.log(.info, category: "Probe", "开始并发测速 (\(enabledNodes.count) 节点 · \(reason))")

        let currentTransport = networkTransport
        let results: [(UUID, Int?)] = await withTaskGroup(of: (UUID, Int?).self) { group in
            for node in enabledNodes {
                group.addTask {
                    if currentTransport == .cellular && node.category == .lan {
                        return (node.id, nil)
                    }
                    let token = KeychainStore.loadToken(for: node.id)
                    let rtt = await Self.probeSingleNode(node, token: token)
                    return (node.id, rtt)
                }
            }
            var collected: [(UUID, Int?)] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }

        for (id, rtt) in results {
            if let rtt {
                nodeLatencies[id] = rtt
                nodeReachable[id] = true
            } else {
                nodeLatencies.removeValue(forKey: id)
                nodeReachable[id] = false
            }
        }

        selectBestNode(from: enabledNodes)
    }

    func failoverFromActiveNode(reason: String) {
        guard let current = activeNode else { return }
        nodeReachable[current.id] = false
        nodeLatencies.removeValue(forKey: current.id)
        logger.log(.warning, category: "Failover", "节点「\(current.name)」异常（\(reason)），尝试故障转移")

        guard routingStrategy != .pinnedNode else {
            statusMessage = "固定节点「\(current.name)」响应异常"
            return
        }

        let candidates = nodes.filter { $0.isEnabled && $0.id != current.id }
        selectBestNode(from: candidates)
    }

    private func selectBestNode(from enabledNodes: [EndpointNode]) {
        func bestHealthy(in category: RouteCategory) -> EndpointNode? {
            enabledNodes
                .filter { $0.category == category && nodeReachable[$0.id] == true }
                .sorted { lhs, rhs in
                    if lhs.priority != rhs.priority {
                        return lhs.priority < rhs.priority
                    }
                    return (nodeLatencies[lhs.id] ?? Int.max) < (nodeLatencies[rhs.id] ?? Int.max)
                }
                .first
        }

        let chosen: EndpointNode?
        switch routingStrategy {
        case .pinnedNode:
            if let pinnedID = pinnedNodeID,
               let found = enabledNodes.first(where: { $0.id == pinnedID }) {
                chosen = found
            } else {
                chosen = enabledNodes.first
            }

        case .lanOnly:
            chosen = bestHealthy(in: .lan) ?? enabledNodes.first(where: { $0.category == .lan })

        case .relayPoolOnly:
            chosen = bestHealthy(in: .relay) ?? enabledNodes.first(where: { $0.category == .relay })

        case .smartAuto:
            if networkTransport == .cellular {
                chosen = bestHealthy(in: .relay)
                    ?? bestHealthy(in: .nativeLink)
                    ?? enabledNodes.first(where: { $0.category == .nativeLink })
                    ?? enabledNodes.first(where: { $0.category == .relay })
            } else {
                chosen = bestHealthy(in: .lan)
                    ?? bestHealthy(in: .relay)
                    ?? bestHealthy(in: .nativeLink)
                    ?? enabledNodes.first(where: { $0.category == .nativeLink })
                    ?? enabledNodes.first
            }
        }

        activeNode = chosen
        if let chosen {
            if let rtt = nodeLatencies[chosen.id] {
                statusMessage = "\(chosen.category.displayName) · \(chosen.name) (\(rtt)ms)"
                logger.log(.success, category: "Router", "选中节点「\(chosen.name)」[\(chosen.category.badgeText)] \(rtt)ms")
            } else {
                statusMessage = "\(chosen.category.displayName) · \(chosen.name)（直连尝试中）"
            }
        } else {
            statusMessage = "当前策略下无可用节点，请检查网络或切换策略"
        }
    }

    // MARK: - URL Builders

    func makeURLSession(for node: EndpointNode? = nil, timeout: TimeInterval = 20) -> URLSession {
        let target = node ?? activeNode
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = max(timeout * 2, 60)
        let delegate = SelfSignedTLSDelegate(allowInsecure: target?.allowInsecureTLS ?? true)
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    func makeAPIURL(path: String, for node: EndpointNode? = nil) -> URL? {
        guard let target = node ?? activeNode,
              let base = target.resolvedBaseURL else { return nil }
        var baseStr = base.absoluteString
        if baseStr.hasSuffix("/") { baseStr.removeLast() }
        let prefix = target.apiPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPrefix = prefix.isEmpty ? "" : (prefix.hasPrefix("/") ? prefix : "/\(prefix)")
        let cleanPath = path.hasPrefix("/") ? path : "/\(path)"
        return URL(string: "\(baseStr)\(cleanPrefix)\(cleanPath)")
    }

    func makeWebSocketURL(sessionId: String, for node: EndpointNode? = nil) -> URL? {
        guard let target = node ?? activeNode,
              let base = target.resolvedBaseURL,
              var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        comps.scheme = (comps.scheme == "https") ? "wss" : "ws"
        let wsPrefix = target.wsPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanWS = wsPrefix.hasPrefix("/") ? wsPrefix : "/\(wsPrefix)"
        comps.path = "\(cleanWS)/sessions/\(sessionId)"
        let token = KeychainStore.loadToken(for: target.id)
        if !token.isEmpty {
            var q = comps.queryItems ?? []
            q.append(URLQueryItem(name: "token", value: token))
            comps.queryItems = q
        }
        return comps.url
    }

    func makeSSEURL(sessionId: String, for node: EndpointNode? = nil) -> URL? {
        guard let target = node ?? activeNode,
              let base = target.resolvedBaseURL else { return nil }
        var baseStr = base.absoluteString
        if baseStr.hasSuffix("/") { baseStr.removeLast() }
        let ssePrefix = target.ssePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSSE = ssePrefix.hasPrefix("/") ? ssePrefix : "/\(ssePrefix)"
        return URL(string: "\(baseStr)\(cleanSSE)/sessions/\(sessionId)")
    }

    // MARK: - Backup Export / Import

    func exportNodesJSON() -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(nodes),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }

    func importNodesJSON(_ json: String) throws -> Int {
        guard let data = json.data(using: .utf8) else {
            throw NSError(domain: "AGYImport", code: 1, userInfo: [NSLocalizedDescriptionKey: "无效的 UTF-8 文本"])
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let decoded = try dec.decode([EndpointNode].self, from: data)
        for item in decoded {
            if let idx = nodes.firstIndex(where: { $0.id == item.id }) {
                nodes[idx] = item
            } else {
                nodes.append(item)
            }
        }
        logger.log(.success, category: "Backup", "已导入 \(decoded.count) 个节点配置")
        Task { await probeAllNodes(reason: "导入备份") }
        return decoded.count
    }

    // MARK: - Probe Implementation

    private static func probeSingleNode(_ node: EndpointNode, token: String) async -> Int? {
        guard let base = node.resolvedBaseURL else { return nil }
        let probeURL: URL
        let trimmedHealth = node.healthPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if node.category == .nativeLink || trimmedHealth.isEmpty || trimmedHealth == "/" {
            probeURL = base
        } else {
            var baseStr = base.absoluteString
            if baseStr.hasSuffix("/") { baseStr.removeLast() }
            let clean = trimmedHealth.hasPrefix("/") ? trimmedHealth : "/\(trimmedHealth)"
            probeURL = URL(string: baseStr + clean) ?? base
        }

        let timeout: TimeInterval = (node.category == .lan) ? 2.0 : 4.5
        var req = URLRequest(url: probeURL)
        req.httpMethod = node.category == .nativeLink ? "HEAD" : "GET"
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        for (k, v) in node.customHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        let delegate = SelfSignedTLSDelegate(allowInsecure: node.allowInsecureTLS)
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let start = CFAbsoluteTimeGetCurrent()
        do {
            let (_, response) = try await session.data(for: req)
            let ms = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000))
            if let http = response as? HTTPURLResponse, (100...499).contains(http.statusCode) {
                return ms
            }
            return nil
        } catch {
            if req.httpMethod == "HEAD" {
                req.httpMethod = "GET"
                do {
                    let (_, response) = try await session.data(for: req)
                    let ms = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000))
                    if let http = response as? HTTPURLResponse, (100...499).contains(http.statusCode) {
                        return ms
                    }
                } catch {
                    return nil
                }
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
                guard let self else { return }
                let changed = self.networkTransport != transport
                self.networkTransport = transport
                if changed {
                    self.logger.log(.info, category: "Network", "网络已切换为：\(transport.rawValue)")
                    await self.probeAllNodes(reason: "网络切换(\(transport.rawValue))")
                }
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    private func restartProbeTimer() {
        probeTimer?.invalidate()
        guard autoProbeInterval >= 5 else { return }
        probeTimer = Timer.scheduledTimer(withTimeInterval: autoProbeInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.routingStrategy == .smartAuto && !self.nodes.isEmpty {
                    await self.probeAllNodes(reason: "定时巡检")
                }
            }
        }
    }

    // MARK: - Persistence

    private func loadPersistedState() {
        if let data = UserDefaults.standard.data(forKey: Keys.nodes),
           let decoded = try? JSONDecoder().decode([EndpointNode].self, from: data) {
            nodes = decoded
        }

        if let rawStrat = UserDefaults.standard.string(forKey: Keys.routingStrategy),
           let strat = RoutingStrategy(rawValue: rawStrat) {
            routingStrategy = strat
        }

        if let pinnedStr = UserDefaults.standard.string(forKey: Keys.pinnedNodeID),
           let uuid = UUID(uuidString: pinnedStr),
           nodes.contains(where: { $0.id == uuid }) {
            pinnedNodeID = uuid
        }

        if let rawStream = UserDefaults.standard.string(forKey: Keys.streamTransportMode),
           let mode = StreamTransportMode(rawValue: rawStream) {
            streamTransportMode = mode
        }

        let interval = UserDefaults.standard.double(forKey: Keys.autoProbeInterval)
        if interval >= 5 {
            autoProbeInterval = interval
        }
    }

    private func persistNodes() {
        if let data = try? JSONEncoder().encode(nodes) {
            UserDefaults.standard.set(data, forKey: Keys.nodes)
        }
    }
}
