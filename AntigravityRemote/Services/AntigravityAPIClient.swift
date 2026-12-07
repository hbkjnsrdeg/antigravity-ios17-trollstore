import Foundation

enum AntigravityAPIError: LocalizedError {
    case noActiveEndpoint
    case invalidURL
    case httpError(Int, String)
    case decodingError(String)

    var errorDescription: String? {
        switch self {
        case .noActiveEndpoint:
            return "当前没有可用的连接通道，请先配置局域网或中转节点。"
        case .invalidURL:
            return "节点 API 地址格式无效。"
        case .httpError(let code, let detail):
            return "节点返回错误 (HTTP \(code))：\(detail)"
        case .decodingError(let msg):
            return "协议响应解析失败：\(msg)"
        }
    }
}

@MainActor
final class AntigravityAPIClient: ObservableObject {
    @Published var sessions: [RemoteSession] = []
    @Published var isLoadingSessions: Bool = false
    @Published var lastError: String?

    private let connectionManager: ConnectionManager
    private var wsTask: URLSessionWebSocketTask?
    private var wsSession: URLSession?
    private var isStreamActive = false

    private let decoder: JSONDecoder = {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }()

    private let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        return enc
    }()

    init(connectionManager: ConnectionManager) {
        self.connectionManager = connectionManager
    }

    // MARK: - REST API

    func fetchSessions() async {
        isLoadingSessions = true
        lastError = nil
        defer { isLoadingSessions = false }

        do {
            let list: [RemoteSession] = try await request(path: "/sessions", method: "GET")
            sessions = list.sorted { $0.updatedAt > $1.updatedAt }
        } catch {
            lastError = error.localizedDescription
            connectionManager.reportTransportFailure()
        }
    }

    func createSession(title: String, workspace: String) async throws -> RemoteSession {
        struct CreateBody: Encodable {
            let title: String
            let workspace: String
        }
        let created: RemoteSession = try await request(
            path: "/sessions",
            method: "POST",
            body: CreateBody(title: title, workspace: workspace)
        )
        sessions.insert(created, at: 0)
        return created
    }

    func fetchMessages(sessionId: String) async throws -> [ChatMessage] {
        try await request(path: "/sessions/\(sessionId)/messages", method: "GET")
    }

    func sendMessage(sessionId: String, content: String) async throws -> ChatMessage {
        struct SendBody: Encodable {
            let content: String
        }
        return try await request(
            path: "/sessions/\(sessionId)/messages",
            method: "POST",
            body: SendBody(content: content)
        )
    }

    func cancelSession(sessionId: String) async throws {
        struct EmptyResponse: Decodable {}
        let _: EmptyResponse? = try? await request(path: "/sessions/\(sessionId)/cancel", method: "POST")
    }

    func respondApproval(sessionId: String, approvalId: String, approved: Bool) async throws {
        struct ApprovalBody: Encodable {
            let approved: Bool
        }
        struct EmptyResponse: Decodable {}
        let _: EmptyResponse? = try? await request(
            path: "/sessions/\(sessionId)/approvals/\(approvalId)",
            method: "POST",
            body: ApprovalBody(approved: approved)
        )
    }

    func fetchDiffs(sessionId: String) async throws -> [FileDiffItem] {
        try await request(path: "/sessions/\(sessionId)/diff", method: "GET")
    }

    // MARK: - Native WebSocket Streaming

    func connectStream(sessionId: String, onEvent: @escaping @MainActor (StreamEventEnvelope) -> Void) {
        disconnectStream()
        guard let wsURL = connectionManager.makeWebSocketURL(sessionId: sessionId) else { return }

        var req = URLRequest(url: wsURL)
        let token = connectionManager.currentAuthToken
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let session = connectionManager.makeURLSession(timeout: 30)
        let task = session.webSocketTask(with: req)
        self.wsSession = session
        self.wsTask = task
        self.isStreamActive = true
        task.resume()

        receiveLoop(onEvent: onEvent)
    }

    func disconnectStream() {
        isStreamActive = false
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        wsSession?.invalidateAndCancel()
        wsSession = nil
    }

    private func receiveLoop(onEvent: @escaping @MainActor (StreamEventEnvelope) -> Void) {
        guard isStreamActive, let task = wsTask else { return }
        task.receive { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self = self, self.isStreamActive else { return }
                switch result {
                case .success(let message):
                    switch message {
                    case .string(let text):
                        if let data = text.data(using: .utf8),
                           let envelope = try? self.decoder.decode(StreamEventEnvelope.self, from: data) {
                            onEvent(envelope)
                        }
                    case .data(let data):
                        if let envelope = try? self.decoder.decode(StreamEventEnvelope.self, from: data) {
                            onEvent(envelope)
                        }
                    @unknown default:
                        break
                    }
                    self.receiveLoop(onEvent: onEvent)
                case .failure:
                    self.isStreamActive = false
                    self.connectionManager.reportTransportFailure()
                }
            }
        }
    }

    // MARK: - Generic Request Helper

    private func request<T: Decodable>(path: String, method: String) async throws -> T {
        try await performRequest(path: path, method: method, bodyData: nil)
    }

    private func request<T: Decodable, B: Encodable>(path: String, method: String, body: B) async throws -> T {
        let data = try encoder.encode(body)
        return try await performRequest(path: path, method: method, bodyData: data)
    }

    private func performRequest<T: Decodable>(path: String, method: String, bodyData: Data?) async throws -> T {
        guard connectionManager.activeBaseURL != nil else {
            throw AntigravityAPIError.noActiveEndpoint
        }
        guard let url = connectionManager.makeAPIURL(path: path) else {
            throw AntigravityAPIError.invalidURL
        }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bodyData = bodyData {
            req.httpBody = bodyData
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let token = connectionManager.currentAuthToken
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let session = connectionManager.makeURLSession(timeout: 20)
        defer { session.finishTasksAndInvalidate() }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw AntigravityAPIError.httpError(0, "无效的 HTTP 响应")
        }
        guard (200...299).contains(http.statusCode) else {
            let detail = String(data: data, encoding: .utf8) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw AntigravityAPIError.httpError(http.statusCode, detail)
        }

        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw AntigravityAPIError.decodingError(error.localizedDescription)
        }
    }
}
