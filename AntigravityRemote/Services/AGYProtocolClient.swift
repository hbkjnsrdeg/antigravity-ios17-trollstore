import Foundation
import Observation

enum AGYProtocolError: LocalizedError {
    case noActiveNode
    case invalidEndpoint
    case httpStatus(Int, String)
    case decodingFailure(String)

    var errorDescription: String? {
        switch self {
        case .noActiveNode:
            return "当前没有可用节点，请先导入原生链接、添加中转或扫描局域网。"
        case .invalidEndpoint:
            return "节点接口地址格式无效。"
        case .httpStatus(let code, let detail):
            return "节点返回 HTTP \(code)：\(detail)"
        case .decodingFailure(let msg):
            return "协议 JSON 解析失败：\(msg)"
        }
    }
}

@MainActor
@Observable
final class AGYProtocolClient {
    var sessions: [RemoteSession] = []
    var isLoadingSessions: Bool = false
    var lastError: String?
    var isStreamConnected: Bool = false
    var activeStreamKind: String = "未连接"

    private let router: TransportRouter
    private var wsTask: URLSessionWebSocketTask?
    private var wsSession: URLSession?
    private var pingTask: Task<Void, Never>?
    private var sseTask: Task<Void, Never>?
    private var isStreaming = false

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

    init(router: TransportRouter) {
        self.router = router
    }

    // MARK: - REST Control Plane

    func fetchSessions() async {
        guard let node = router.activeNode, node.effectiveEngine == .nativeAPI else { return }
        isLoadingSessions = true
        lastError = nil
        defer { isLoadingSessions = false }

        do {
            let list: [RemoteSession] = try await sendRequest(path: "/sessions", method: "GET")
            sessions = list.sorted { $0.updatedAt > $1.updatedAt }
            router.logger.log(.success, category: "API", "同步到 \(sessions.count) 个远程会话")
        } catch {
            lastError = error.localizedDescription
            router.logger.log(.error, category: "API", "拉取会话失败：\(error.localizedDescription)")
            router.failoverFromActiveNode(reason: error.localizedDescription)
        }
    }

    func createSession(title: String, workspace: String, model: String = "default") async throws -> RemoteSession {
        struct Payload: Encodable {
            let title: String
            let workspace: String
            let model: String
        }
        let created: RemoteSession = try await sendRequest(
            path: "/sessions",
            method: "POST",
            body: Payload(title: title, workspace: workspace, model: model)
        )
        sessions.insert(created, at: 0)
        router.logger.log(.success, category: "API", "创建会话：\(created.title)")
        return created
    }

    func deleteSession(sessionId: String) async throws {
        struct Empty: Decodable {}
        let _: Empty? = try? await sendRequest(path: "/sessions/\(sessionId)", method: "DELETE")
        sessions.removeAll { $0.id == sessionId }
    }

    func fetchMessages(sessionId: String) async throws -> [ChatMessage] {
        try await sendRequest(path: "/sessions/\(sessionId)/messages", method: "GET")
    }

    func sendMessage(sessionId: String, content: String) async throws -> ChatMessage {
        struct Payload: Encodable {
            let content: String
        }
        return try await sendRequest(
            path: "/sessions/\(sessionId)/messages",
            method: "POST",
            body: Payload(content: content)
        )
    }

    func cancelSession(sessionId: String) async throws {
        struct Empty: Decodable {}
        let _: Empty? = try? await sendRequest(path: "/sessions/\(sessionId)/cancel", method: "POST")
        router.logger.log(.info, category: "API", "已发送停止执行指令")
    }

    func respondApproval(sessionId: String, approvalId: String, approved: Bool) async throws {
        struct Payload: Encodable {
            let approved: Bool
        }
        struct Empty: Decodable {}
        let _: Empty? = try? await sendRequest(
            path: "/sessions/\(sessionId)/approvals/\(approvalId)",
            method: "POST",
            body: Payload(approved: approved)
        )
        router.logger.log(.info, category: "Approval", approved ? "已批准工具操作" : "已拒绝工具操作")
    }

    func fetchDiffs(sessionId: String) async throws -> [FileDiffItem] {
        try await sendRequest(path: "/sessions/\(sessionId)/diff", method: "GET")
    }

    func fetchWorkspaceFiles(sessionId: String, dirPath: String = "") async throws -> [RemoteFileEntry] {
        let encoded = dirPath.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let query = encoded.isEmpty ? "" : "?path=\(encoded)"
        return try await sendRequest(path: "/sessions/\(sessionId)/files\(query)", method: "GET")
    }

    func fetchFileContent(sessionId: String, filePath: String) async throws -> String {
        let encoded = filePath.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let res: RemoteFileContentResponse = try await sendRequest(
            path: "/sessions/\(sessionId)/file?path=\(encoded)",
            method: "GET"
        )
        return res.content
    }

    // MARK: - Dual Stream Transport (WebSocket + SSE Auto-Fallback)

    func connectStream(sessionId: String, onEvent: @escaping @MainActor (StreamEventEnvelope) -> Void) {
        disconnectStream()
        isStreaming = true

        switch router.streamTransportMode {
        case .sseOnly:
            startSSE(sessionId: sessionId, onEvent: onEvent)
        case .webSocketOnly:
            startWebSocket(sessionId: sessionId, allowSSEFallback: false, onEvent: onEvent)
        case .auto:
            startWebSocket(sessionId: sessionId, allowSSEFallback: true, onEvent: onEvent)
        }
    }

    func disconnectStream() {
        isStreaming = false
        isStreamConnected = false
        activeStreamKind = "未连接"
        pingTask?.cancel()
        pingTask = nil
        sseTask?.cancel()
        sseTask = nil
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        wsSession?.invalidateAndCancel()
        wsSession = nil
    }

    private func startWebSocket(
        sessionId: String,
        allowSSEFallback: Bool,
        onEvent: @escaping @MainActor (StreamEventEnvelope) -> Void
    ) {
        guard let node = router.activeNode,
              let wsURL = router.makeWebSocketURL(sessionId: sessionId, for: node) else {
            if allowSSEFallback {
                startSSE(sessionId: sessionId, onEvent: onEvent)
            }
            return
        }

        var req = URLRequest(url: wsURL)
        applyAuthAndHeaders(to: &req, node: node)

        let session = router.makeURLSession(for: node, timeout: 30)
        let task = session.webSocketTask(with: req)
        wsSession = session
        wsTask = task
        activeStreamKind = "WebSocket"
        task.resume()
        isStreamConnected = true
        router.logger.log(.info, category: "WS", "建立 WebSocket 流：\(wsURL.host ?? "")")

        startPingLoop()
        receiveWSLoop(sessionId: sessionId, allowSSEFallback: allowSSEFallback, onEvent: onEvent)
    }

    private func startPingLoop() {
        pingTask?.cancel()
        pingTask = Task { @MainActor [weak self] in
            while let self, self.isStreaming, let task = self.wsTask {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                if Task.isCancelled || !self.isStreaming { break }
                task.sendPing { _ in }
            }
        }
    }

    private func receiveWSLoop(
        sessionId: String,
        allowSSEFallback: Bool,
        onEvent: @escaping @MainActor (StreamEventEnvelope) -> Void
    ) {
        guard isStreaming, let task = wsTask else { return }
        task.receive { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.isStreaming else { return }
                switch result {
                case .success(let msg):
                    self.isStreamConnected = true
                    switch msg {
                    case .string(let text):
                        if let data = text.data(using: .utf8),
                           let env = try? self.decoder.decode(StreamEventEnvelope.self, from: data) {
                            onEvent(env)
                        }
                    case .data(let data):
                        if let env = try? self.decoder.decode(StreamEventEnvelope.self, from: data) {
                            onEvent(env)
                        }
                    @unknown default:
                        break
                    }
                    self.receiveWSLoop(sessionId: sessionId, allowSSEFallback: allowSSEFallback, onEvent: onEvent)

                case .failure(let err):
                    self.isStreamConnected = false
                    self.router.logger.log(.warning, category: "WS", "WebSocket 断开：\(err.localizedDescription)")
                    if allowSSEFallback && self.isStreaming {
                        self.router.logger.log(.info, category: "SSE", "自动回退至 SSE 流式通道")
                        self.startSSE(sessionId: sessionId, onEvent: onEvent)
                    } else {
                        self.router.failoverFromActiveNode(reason: "WebSocket 中断")
                    }
                }
            }
        }
    }

    private func startSSE(sessionId: String, onEvent: @escaping @MainActor (StreamEventEnvelope) -> Void) {
        sseTask?.cancel()
        guard let node = router.activeNode,
              let sseURL = router.makeSSEURL(sessionId: sessionId, for: node) else { return }

        var req = URLRequest(url: sseURL)
        req.httpMethod = "GET"
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        applyAuthAndHeaders(to: &req, node: node)

        activeStreamKind = "SSE"
        let session = router.makeURLSession(for: node, timeout: 60)

        sseTask = Task { @MainActor [weak self] in
            defer { session.finishTasksAndInvalidate() }
            do {
                let (bytes, response) = try await session.bytes(for: req)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    self?.isStreamConnected = false
                    return
                }
                self?.isStreamConnected = true
                for try await line in bytes.lines {
                    guard let self, self.isStreaming, !Task.isCancelled else { break }
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard trimmed.hasPrefix("data:") else { continue }
                    let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    if payload == "[DONE]" {
                        onEvent(StreamEventEnvelope(
                            type: "done",
                            messageId: nil,
                            delta: nil,
                            toolCall: nil,
                            toolId: nil,
                            outputChunk: nil,
                            approval: nil,
                            status: .idle,
                            errorMessage: nil
                        ))
                        break
                    }
                    if let data = payload.data(using: .utf8),
                       let env = try? self.decoder.decode(StreamEventEnvelope.self, from: data) {
                        onEvent(env)
                    }
                }
            } catch {
                self?.isStreamConnected = false
                if self?.isStreaming == true {
                    self?.router.logger.log(.warning, category: "SSE", "SSE 连接中断：\(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - HTTP Core

    private func sendRequest<T: Decodable>(path: String, method: String) async throws -> T {
        try await execute(path: path, method: method, bodyData: nil)
    }

    private func sendRequest<T: Decodable, B: Encodable>(path: String, method: String, body: B) async throws -> T {
        let data = try encoder.encode(body)
        return try await execute(path: path, method: method, bodyData: data)
    }

    private func execute<T: Decodable>(path: String, method: String, bodyData: Data?) async throws -> T {
        guard let node = router.activeNode else {
            throw AGYProtocolError.noActiveNode
        }
        guard let url = router.makeAPIURL(path: path, for: node) else {
            throw AGYProtocolError.invalidEndpoint
        }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bodyData {
            req.httpBody = bodyData
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        applyAuthAndHeaders(to: &req, node: node)

        let session = router.makeURLSession(for: node, timeout: 20)
        defer { session.finishTasksAndInvalidate() }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw AGYProtocolError.httpStatus(0, "无效的 HTTP 响应")
        }
        guard (200...299).contains(http.statusCode) else {
            let detail = String(data: data, encoding: .utf8) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw AGYProtocolError.httpStatus(http.statusCode, detail)
        }

        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw AGYProtocolError.decodingFailure(error.localizedDescription)
        }
    }

    private func applyAuthAndHeaders(to request: inout URLRequest, node: EndpointNode) {
        let token = KeychainStore.loadToken(for: node.id)
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        for (key, value) in node.customHeaders where !key.isEmpty {
            request.setValue(value, forHTTPHeaderField: key)
        }
    }
}
