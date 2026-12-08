import Foundation

enum RouteCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case lan = "lan"
    case relay = "relay"
    case nativeLink = "nativeLink"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .lan: return "局域网直连"
        case .relay: return "中转节点"
        case .nativeLink: return "原生远程链接"
        }
    }

    var badgeText: String {
        switch self {
        case .lan: return "LAN"
        case .relay: return "RELAY"
        case .nativeLink: return "NATIVE"
        }
    }

    var iconName: String {
        switch self {
        case .lan: return "wifi"
        case .relay: return "arrow.triangle.branch"
        case .nativeLink: return "link.circle.fill"
        }
    }
}

enum EngineMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case autoDetect = "autoDetect"
    case nativeAPI = "nativeAPI"
    case officialPanel = "officialPanel"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .autoDetect: return "智能识别引擎"
        case .nativeAPI: return "纯原生协议工作台"
        case .officialPanel: return "官方远程面板运行时"
        }
    }
}

enum RoutingStrategy: String, CaseIterable, Codable, Identifiable, Sendable {
    case smartAuto = "smartAuto"
    case lanOnly = "lanOnly"
    case relayPoolOnly = "relayPoolOnly"
    case pinnedNode = "pinnedNode"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .smartAuto: return "智能择优 (LAN→最优中转→原生链接)"
        case .lanOnly: return "仅局域网直连"
        case .relayPoolOnly: return "仅中转节点池"
        case .pinnedNode: return "固定指定节点"
        }
    }
}

enum StreamTransportMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case auto = "auto"
    case webSocketOnly = "webSocketOnly"
    case sseOnly = "sseOnly"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "WebSocket 优先 (SSE 自动回退)"
        case .webSocketOnly: return "仅 WebSocket"
        case .sseOnly: return "仅 SSE 流式"
        }
    }
}

enum NetworkTransport: String, Equatable, Sendable {
    case wifi = "Wi-Fi"
    case cellular = "5G/蜂窝"
    case wired = "有线网络"
    case other = "其他网络"
    case offline = "无网络"
}

struct EndpointNode: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: UUID
    var name: String
    var category: RouteCategory
    var baseURL: String
    var directRemoteURL: String
    var accountEmail: String
    var remoteSessionID: String
    var priority: Int
    var isEnabled: Bool
    var engineMode: EngineMode
    var apiPrefix: String
    var wsPath: String
    var ssePath: String
    var healthPath: String
    var allowInsecureTLS: Bool
    var customHeaders: [String: String]
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        category: RouteCategory,
        baseURL: String,
        directRemoteURL: String = "",
        accountEmail: String = "",
        remoteSessionID: String = "",
        priority: Int = 10,
        isEnabled: Bool = true,
        engineMode: EngineMode = .autoDetect,
        apiPrefix: String = "/api",
        wsPath: String = "/ws",
        ssePath: String = "/sse",
        healthPath: String = "/api/health",
        allowInsecureTLS: Bool = true,
        customHeaders: [String: String] = [:],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.baseURL = baseURL
        self.directRemoteURL = directRemoteURL
        self.accountEmail = accountEmail
        self.remoteSessionID = remoteSessionID
        self.priority = priority
        self.isEnabled = isEnabled
        self.engineMode = engineMode
        self.apiPrefix = apiPrefix
        self.wsPath = wsPath
        self.ssePath = ssePath
        self.healthPath = healthPath
        self.allowInsecureTLS = allowInsecureTLS
        self.customHeaders = customHeaders
        self.createdAt = createdAt
    }

    var resolvedBaseURL: URL? {
        Self.normalizeURL(baseURL, defaultScheme: category == .lan ? "http" : "https")
    }

    var resolvedPanelURL: URL? {
        if let base = resolvedBaseURL {
            return base
        }
        return Self.normalizeURL(directRemoteURL, defaultScheme: "https")
    }

    var effectiveEngine: EngineMode {
        switch engineMode {
        case .nativeAPI:
            return .nativeAPI
        case .officialPanel:
            return .officialPanel
        case .autoDetect:
            let lower = (baseURL + " " + directRemoteURL).lowercased()
            if lower.contains("antigravity.google.com") || lower.contains("accounts.google.com") {
                return .officialPanel
            }
            return .nativeAPI
        }
    }

    static func normalizeURL(_ raw: String, defaultScheme: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("://") {
            return URL(string: trimmed)
        }
        return URL(string: "\(defaultScheme)://\(trimmed)")
    }
}

struct ParsedRemoteLink: Equatable, Sendable {
    let node: EndpointNode
    let extractedToken: String?
}

enum NativeLinkParser {
    static func parseBatch(_ multilineInput: String) -> [ParsedRemoteLink] {
        let lines = multilineInput
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        return lines.compactMap { parse($0) }
    }

    static func parse(_ rawInput: String) -> ParsedRemoteLink? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Custom app deep-links: antigravity-remote://connect?url=...&token=...&name=...
        let lowerTrimmed = trimmed.lowercased()
        if (lowerTrimmed.hasPrefix("antigravity-remote://")
            || lowerTrimmed.hasPrefix("agy-remote://")
            || lowerTrimmed.hasPrefix("antigravity://")
            || lowerTrimmed.hasPrefix("agy://")),
           let comps = URLComponents(string: trimmed) {
            let items = comps.queryItems ?? []
            if let innerURL = items.first(where: { $0.name == "url" || $0.name == "target" || $0.name == "server" })?.value,
               var parsed = parse(innerURL) {
                if let customName = items.first(where: { $0.name == "name" })?.value, !customName.isEmpty {
                    var updated = parsed.node
                    updated.name = customName
                    parsed = ParsedRemoteLink(node: updated, extractedToken: parsed.extractedToken)
                }
                let explicitToken = items.first(where: { $0.name == "token" || $0.name == "secret" })?.value
                return ParsedRemoteLink(node: parsed.node, extractedToken: explicitToken ?? parsed.extractedToken)
            }
        }

        let normalizedStr = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: normalizedStr),
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = comps.host?.lowercased() else {
            return nil
        }

        let queryItems = comps.queryItems ?? []

        // 2. Google AccountChooser wrapper around Antigravity Remote URL:
        //    https://accounts.google.com/AccountChooser?Email=xxx&continue=https%3A%2F%2Fantigravity.google.com%2Fr%2F<uuid>-v2
        if host.contains("accounts.google.com"),
           let continueRaw = queryItems.first(where: { $0.name.lowercased() == "continue" })?.value,
           let continueURL = URL(string: continueRaw),
           (continueURL.host?.lowercased().contains("antigravity.google") ?? false) {
            let email = queryItems.first(where: { $0.name.lowercased() == "email" })?.value ?? ""
            let remoteID = extractAntigravityRemoteID(from: continueURL) ?? ""
            let shortID = remoteID.isEmpty ? "Official" : String(remoteID.prefix(8))
            let displayName = email.isEmpty ? "AGY 原生节点 (\(shortID))" : "AGY · \(email.components(separatedBy: "@").first ?? shortID)"

            let node = EndpointNode(
                name: displayName,
                category: .nativeLink,
                baseURL: trimmed,
                directRemoteURL: continueURL.absoluteString,
                accountEmail: email,
                remoteSessionID: remoteID,
                priority: 50,
                engineMode: .officialPanel,
                healthPath: "/",
                allowInsecureTLS: false
            )
            return ParsedRemoteLink(node: node, extractedToken: nil)
        }

        // 3. Direct official Antigravity remote link: https://antigravity.google.com/r/<uuid>-v2
        if host.contains("antigravity.google") {
            let remoteID = extractAntigravityRemoteID(from: url) ?? ""
            let shortID = remoteID.isEmpty ? "Official" : String(remoteID.prefix(8))
            let node = EndpointNode(
                name: "AGY 原生远程 (\(shortID))",
                category: .nativeLink,
                baseURL: url.absoluteString,
                directRemoteURL: url.absoluteString,
                remoteSessionID: remoteID,
                priority: 45,
                engineMode: .officialPanel,
                healthPath: "/",
                allowInsecureTLS: false
            )
            return ParsedRemoteLink(node: node, extractedToken: nil)
        }

        // 4. Generic LAN / Relay / Tunnel link (with optional ?token=... or ?secret=...)
        let tokenKeys = Set(["token", "secret", "auth", "key", "pairing_token"])
        let extractedToken = queryItems.first(where: { tokenKeys.contains($0.name.lowercased()) })?.value
        let sessionHint = queryItems.first(where: { $0.name.lowercased() == "session" || $0.name.lowercased() == "sessionid" })?.value ?? ""

        // Strip secret query params from persisted base URL
        var cleanComps = comps
        let remainingItems = queryItems.filter { !tokenKeys.contains($0.name.lowercased()) }
        cleanComps.queryItems = remainingItems.isEmpty ? nil : remainingItems
        var cleanBase = cleanComps.url?.absoluteString ?? url.absoluteString
        if cleanBase.hasSuffix("/") {
            cleanBase.removeLast()
        }

        let category = classifyCategory(host: host)
        let defaultName: String
        switch category {
        case .lan:
            defaultName = "局域网 (\(host))"
        case .relay:
            defaultName = "中转 (\(host))"
        case .nativeLink:
            defaultName = "原生节点 (\(host))"
        }

        let node = EndpointNode(
            name: defaultName,
            category: category,
            baseURL: cleanBase,
            remoteSessionID: sessionHint,
            priority: category == .lan ? 1 : 20,
            engineMode: .autoDetect,
            allowInsecureTLS: category == .lan
        )
        return ParsedRemoteLink(node: node, extractedToken: extractedToken)
    }

    private static func extractAntigravityRemoteID(from url: URL) -> String? {
        let parts = url.pathComponents.filter { $0 != "/" }
        if let rIdx = parts.firstIndex(of: "r"), rIdx + 1 < parts.count {
            return parts[rIdx + 1]
        }
        return parts.last
    }

    private static func classifyCategory(host: String) -> RouteCategory {
        if host == "localhost"
            || host == "127.0.0.1"
            || host.hasSuffix(".local")
            || host.hasPrefix("192.168.")
            || host.hasPrefix("10.")
            || isPrivate172(host) {
            return .lan
        }
        return .relay
    }

    private static func isPrivate172(_ host: String) -> Bool {
        let parts = host.split(separator: ".")
        guard parts.count == 4, parts[0] == "172", let second = Int(parts[1]) else {
            return false
        }
        return (16...31).contains(second)
    }
}
