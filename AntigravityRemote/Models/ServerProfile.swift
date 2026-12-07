import Foundation

enum ChannelMode: String, CaseIterable, Codable, Identifiable {
    case auto = "auto"
    case lanOnly = "lanOnly"
    case relayOnly = "relayOnly"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "智能双通道"
        case .lanOnly: return "仅局域网"
        case .relayOnly: return "仅中转"
        }
    }
}

enum ActiveChannel: String, Equatable {
    case lan
    case relay
    case checking
    case offline

    var label: String {
        switch self {
        case .lan: return "局域网直连"
        case .relay: return "中转通道"
        case .checking: return "探测通道中"
        case .offline: return "未连接"
        }
    }

    var badgeText: String {
        switch self {
        case .lan: return "LAN"
        case .relay: return "RELAY"
        case .checking: return "..."
        case .offline: return "OFFLINE"
        }
    }
}

enum NetworkTransport: String, Equatable {
    case wifi = "Wi-Fi"
    case cellular = "蜂窝网络"
    case wired = "有线网络"
    case other = "其他网络"
    case offline = "无网络"
}

struct ServerProfile: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var lanURL: String
    var relayURL: String
    var apiPrefix: String
    var wsPath: String
    var healthPath: String
    var allowInsecureTLS: Bool

    init(
        id: UUID = UUID(),
        name: String = "默认 Antigravity 节点",
        lanURL: String = "",
        relayURL: String = "",
        apiPrefix: String = "/api",
        wsPath: String = "/ws",
        healthPath: String = "/api/health",
        allowInsecureTLS: Bool = true
    ) {
        self.id = id
        self.name = name
        self.lanURL = lanURL
        self.relayURL = relayURL
        self.apiPrefix = apiPrefix
        self.wsPath = wsPath
        self.healthPath = healthPath
        self.allowInsecureTLS = allowInsecureTLS
    }

    var resolvedLANURL: URL? {
        Self.normalizeURL(lanURL, defaultScheme: "http")
    }

    var resolvedRelayURL: URL? {
        Self.normalizeURL(relayURL, defaultScheme: "https")
    }

    static func normalizeURL(_ raw: String, defaultScheme: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let clean = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        if clean.contains("://") {
            return URL(string: clean)
        }
        return URL(string: "\(defaultScheme)://\(clean)")
    }
}
