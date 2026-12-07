import SwiftUI

struct SessionChatView: View {
    let session: RemoteSession

    @EnvironmentObject private var apiClient: AntigravityAPIClient
    @EnvironmentObject private var connectionManager: ConnectionManager

    @State private var messages: [ChatMessage] = []
    @State private var inputText: String = ""
    @State private var isLoadingHistory = false
    @State private var isSending = false
    @State private var currentStatus: SessionStatus
    @State private var errorText: String?
    @State private var showDiffSheet = false

    init(session: RemoteSession) {
        self.session = session
        _currentStatus = State(initialValue: session.status)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let errorText = errorText {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                    Text(errorText)
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    Button("重试") {
                        Task { await loadMessages() }
                    }
                    .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.12))
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        if isLoadingHistory && messages.isEmpty {
                            ProgressView("正在同步远程会话...")
                                .padding(.top, 40)
                        } else if messages.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "bubble.left.and.bubble.right")
                                    .font(.largeTitle)
                                    .foregroundColor(.secondary)
                                Text("发送指令即可远程操控 Antigravity")
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.top, 60)
                        } else {
                            ForEach(messages) { message in
                                messageRow(message)
                                    .id(message.id)
                            }
                        }
                    }
                    .padding(12)
                }
                .onChange(of: messages.count) { _ in
                    if let lastID = messages.last?.id {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }
            }

            Divider()
            composerBar
        }
        .navigationTitle(session.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                HStack(spacing: 12) {
                    Button {
                        showDiffSheet = true
                    } label: {
                        Image(systemName: "doc.text.magnifyingglass")
                    }
                    .accessibilityLabel("查看代码变更")

                    if currentStatus == .running {
                        Button {
                            Task {
                                try? await apiClient.cancelSession(sessionId: session.id)
                                currentStatus = .idle
                            }
                        } label: {
                            Image(systemName: "stop.circle.fill")
                                .foregroundColor(.red)
                        }
                        .accessibilityLabel("停止执行")
                    }
                }
            }
        }
        .sheet(isPresented: $showDiffSheet) {
            DiffInspectorView(sessionId: session.id)
                .environmentObject(apiClient)
        }
        .onAppear {
            Task { await loadMessages() }
            apiClient.connectStream(sessionId: session.id) { event in
                handleStreamEvent(event)
            }
        }
        .onDisappear {
            apiClient.disconnectStream()
        }
    }

    private var composerBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("输入指令发送给远程 Agent...", text: $inputText)
                .textFieldStyle(RoundedBorderTextFieldStyle())
                .disabled(isSending)

            Button {
                Task { await sendCurrentInput() }
            } label: {
                if isSending {
                    ProgressView()
                        .frame(width: 32, height: 32)
                } else {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 30))
                        .foregroundColor(trimmedInput.isEmpty ? .gray : .accentColor)
                }
            }
            .disabled(trimmedInput.isEmpty || isSending)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground))
    }

    private var trimmedInput: String {
        inputText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @ViewBuilder
    private func messageRow(_ message: ChatMessage) -> some View {
        VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 8) {
            if !message.thinking.isEmpty {
                DisclosureGroup("思考过程") {
                    Text(message.thinking)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                }
                .font(.caption.weight(.semibold))
                .padding(10)
                .background(Color(.tertiarySystemBackground))
                .cornerRadius(10)
            }

            ForEach(message.toolCalls) { tool in
                toolCallCard(tool)
            }

            if let approval = message.approval {
                approvalCard(approval, messageId: message.id)
            }

            if !message.content.isEmpty || message.isStreaming {
                HStack {
                    if message.role == .user { Spacer(minLength: 36) }
                    VStack(alignment: .leading, spacing: 4) {
                        markdownText(message.content.isEmpty ? "正在生成..." : message.content)
                            .font(.body)
                            .foregroundColor(message.role == .user ? .white : .primary)
                        if message.isStreaming {
                            ProgressView()
                                .scaleEffect(0.7)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(message.role == .user ? Color.accentColor : Color(.secondarySystemBackground))
                    .cornerRadius(14)
                    if message.role != .user { Spacer(minLength: 24) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
    }

    private func toolCallCard(_ tool: ToolCallItem) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                if !tool.arguments.isEmpty {
                    Text(tool.arguments)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(.secondary)
                }
                if !tool.output.isEmpty {
                    ScrollView(.horizontal, showsIndicators: true) {
                        Text(tool.output)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundColor(.primary)
                            .padding(8)
                    }
                    .background(Color(.systemBackground))
                    .cornerRadius(6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: toolIcon(for: tool.status))
                    .foregroundColor(toolColor(for: tool.status))
                Text(tool.name)
                    .font(.caption.weight(.bold))
                Text(tool.summary)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(10)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(10)
    }

    private func approvalCard(_ approval: ApprovalRequest, messageId: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "hand.raised.fill")
                    .foregroundColor(.orange)
                Text("需要确认：\(approval.toolName)")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(approvalBadge(approval.status))
                    .font(.caption2.weight(.bold))
                    .foregroundColor(approval.status == .pending ? .orange : .secondary)
            }

            if !approval.description.isEmpty {
                Text(approval.description)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            if !approval.commandOrDiff.isEmpty {
                ScrollView(.horizontal, showsIndicators: true) {
                    Text(approval.commandOrDiff)
                        .font(.system(.caption2, design: .monospaced))
                        .padding(8)
                }
                .background(Color(.systemBackground))
                .cornerRadius(6)
            }

            if approval.status == .pending {
                HStack(spacing: 12) {
                    Button {
                        Task { await respond(approval: approval, messageId: messageId, approved: true) }
                    } label: {
                        Label("批准执行", systemImage: "checkmark.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button(role: .destructive) {
                        Task { await respond(approval: approval, messageId: messageId, approved: false) }
                    } label: {
                        Label("拒绝", systemImage: "xmark.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.1))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.orange.opacity(0.35), lineWidth: 1)
        )
        .cornerRadius(12)
    }

    private func markdownText(_ text: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(text)
    }

    private func toolIcon(for status: ToolCallStatus) -> String {
        switch status {
        case .running: return "gearshape.2.fill"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "xmark.octagon.fill"
        }
    }

    private func toolColor(for status: ToolCallStatus) -> Color {
        switch status {
        case .running: return .blue
        case .completed: return .green
        case .failed: return .red
        }
    }

    private func approvalBadge(_ status: ApprovalStatus) -> String {
        switch status {
        case .pending: return "等待操作"
        case .approved: return "已批准"
        case .rejected: return "已拒绝"
        }
    }

    // MARK: - Actions & Stream Handling

    private func loadMessages() async {
        isLoadingHistory = true
        errorText = nil
        defer { isLoadingHistory = false }
        do {
            messages = try await apiClient.fetchMessages(sessionId: session.id)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func sendCurrentInput() async {
        let prompt = trimmedInput
        guard !prompt.isEmpty else { return }
        inputText = ""
        isSending = true
        errorText = nil

        let optimisticUser = ChatMessage(role: .user, content: prompt)
        messages.append(optimisticUser)
        currentStatus = .running

        do {
            let reply = try await apiClient.sendMessage(sessionId: session.id, content: prompt)
            if !messages.contains(where: { $0.id == reply.id }) {
                messages.append(reply)
            }
        } catch {
            errorText = error.localizedDescription
            currentStatus = .errored
        }
        isSending = false
    }

    private func respond(approval: ApprovalRequest, messageId: String, approved: Bool) async {
        do {
            try await apiClient.respondApproval(sessionId: session.id, approvalId: approval.id, approved: approved)
            if let idx = messages.firstIndex(where: { $0.id == messageId }) {
                messages[idx].approval?.status = approved ? .approved : .rejected
            }
            currentStatus = approved ? .running : .idle
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func handleStreamEvent(_ event: StreamEventEnvelope) {
        let targetId = event.messageId ?? messages.last(where: { $0.role == .assistant })?.id ?? UUID().uuidString

        func ensureAssistantIndex() -> Int {
            if let idx = messages.firstIndex(where: { $0.id == targetId }) {
                return idx
            }
            let newMsg = ChatMessage(id: targetId, role: .assistant, content: "", isStreaming: true)
            messages.append(newMsg)
            return messages.count - 1
        }

        switch event.type {
        case "text_delta":
            let idx = ensureAssistantIndex()
            messages[idx].content += event.delta ?? ""
            messages[idx].isStreaming = true
            currentStatus = .running

        case "thinking_delta":
            let idx = ensureAssistantIndex()
            messages[idx].thinking += event.delta ?? ""
            messages[idx].isStreaming = true

        case "tool_start":
            guard let tool = event.toolCall else { return }
            let idx = ensureAssistantIndex()
            if !messages[idx].toolCalls.contains(where: { $0.id == tool.id }) {
                messages[idx].toolCalls.append(tool)
            }

        case "tool_output":
            guard let toolId = event.toolId, let chunk = event.outputChunk else { return }
            let idx = ensureAssistantIndex()
            if let tIdx = messages[idx].toolCalls.firstIndex(where: { $0.id == toolId }) {
                messages[idx].toolCalls[tIdx].output += chunk
            }

        case "tool_end":
            guard let tool = event.toolCall else { return }
            let idx = ensureAssistantIndex()
            if let tIdx = messages[idx].toolCalls.firstIndex(where: { $0.id == tool.id }) {
                messages[idx].toolCalls[tIdx] = tool
            }

        case "approval_required":
            guard let req = event.approval else { return }
            let idx = ensureAssistantIndex()
            messages[idx].approval = req
            currentStatus = .waitingApproval

        case "status_changed":
            if let st = event.status {
                currentStatus = st
            }

        case "done":
            if let idx = messages.firstIndex(where: { $0.id == targetId }) {
                messages[idx].isStreaming = false
            }
            currentStatus = .idle

        case "error":
            if let idx = messages.firstIndex(where: { $0.id == targetId }) {
                messages[idx].isStreaming = false
            }
            errorText = event.errorMessage ?? "流式连接中断"
            currentStatus = .errored

        default:
            break
        }
    }
}
