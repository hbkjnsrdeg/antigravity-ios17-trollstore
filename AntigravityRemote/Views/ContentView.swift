import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var connectionManager: ConnectionManager
    @EnvironmentObject private var apiClient: AntigravityAPIClient

    @State private var showCreateSession = false
    @State private var newSessionTitle = ""
    @State private var newSessionWorkspace = "~/workspace"
    @State private var createError: String?

    var body: some View {
        TabView {
            sessionsTab
                .tabItem {
                    Label("会话", systemImage: "bubble.left.and.bubble.right.fill")
                }

            BonjourScannerView()
                .tabItem {
                    Label("Bonjour", systemImage: "bonjour")
                }

            SettingsView()
                .tabItem {
                    Label("节点", systemImage: "server.rack")
                }
        }
    }

    private var sessionsTab: some View {
        NavigationView {
            VStack(spacing: 0) {
                channelStatusHeader

                List {
                    if let error = apiClient.lastError {
                        Section {
                            VStack(alignment: .leading, spacing: 6) {
                                Label("同步远程会话失败", systemImage: "exclamationmark.triangle.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(.orange)
                                Text(error)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    Section(header: Text("远程 Agent 会话 (\(apiClient.sessions.count))")) {
                        if apiClient.isLoadingSessions && apiClient.sessions.isEmpty {
                            HStack {
                                Spacer()
                                ProgressView("正在拉取远程会话...")
                                Spacer()
                            }
                            .padding(.vertical, 20)
                        } else if apiClient.sessions.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("暂无远程会话")
                                    .font(.headline)
                                Text("请先在「Bonjour」扫描局域网节点或在「节点」配置中转地址，然后下拉刷新或点击右上角 + 创建新会话。")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 10)
                        } else {
                            ForEach(apiClient.sessions) { session in
                                NavigationLink(destination: SessionChatView(session: session)) {
                                    sessionRow(session)
                                }
                            }
                        }
                    }
                }
                .listStyle(InsetGroupedListStyle())
                .refreshable {
                    await connectionManager.evaluateChannels(forceCheck: false)
                    await apiClient.fetchSessions()
                }
            }
            .navigationTitle("Antigravity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        Task {
                            await connectionManager.evaluateChannels(forceCheck: true)
                            await apiClient.fetchSessions()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showCreateSession = true
                    } label: {
                        Image(systemName: "plus.bubble.fill")
                    }
                }
            }
            .sheet(isPresented: $showCreateSession) {
                createSessionSheet
            }
            .onAppear {
                Task { await apiClient.fetchSessions() }
            }
            .onChange(of: connectionManager.activeBaseURL) { _ in
                Task { await apiClient.fetchSessions() }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var channelStatusHeader: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(ChannelMode.allCases) { mode in
                    Button {
                        connectionManager.channelMode = mode
                    } label: {
                        if connectionManager.channelMode == mode {
                            Label(mode.displayName, systemImage: "checkmark")
                        } else {
                            Text(mode.displayName)
                        }
                    }
                }
                Divider()
                Button {
                    Task { await connectionManager.evaluateChannels(forceCheck: true) }
                } label: {
                    Label("重新探测双通道", systemImage: "arrow.triangle.2.circlepath")
                }
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(channelColor)
                        .frame(width: 8, height: 8)
                    Text(connectionManager.activeChannel.badgeText)
                        .font(.caption.weight(.bold))
                        .foregroundColor(channelColor)
                    if let rtt = connectionManager.activeLatencyMs {
                        Text("\(rtt)ms")
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(channelColor.opacity(0.12))
                .cornerRadius(8)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(connectionManager.currentProfile.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text(connectionManager.statusMessage)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Text(connectionManager.networkTransport.rawValue)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground))
    }

    private func sessionRow(_ session: RemoteSession) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(session.title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Text(session.status.displayText)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(statusColor(session.status).opacity(0.15))
                    .foregroundColor(statusColor(session.status))
                    .cornerRadius(4)
            }
            if !session.lastPreview.isEmpty {
                Text(session.lastPreview)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }
            HStack {
                Label(session.workspace, systemImage: "folder")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer()
                Text(session.model)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var createSessionSheet: some View {
        NavigationView {
            Form {
                Section(header: Text("新建远程会话")) {
                    TextField("会话标题（例如：修复登录 Bug）", text: $newSessionTitle)
                    TextField("远程工作区路径", text: $newSessionWorkspace)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                }
                if let createError = createError {
                    Section {
                        Text(createError)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                }
            }
            .navigationTitle("新建会话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") {
                        showCreateSession = false
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("创建") {
                        Task {
                            createError = nil
                            let title = newSessionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                            do {
                                _ = try await apiClient.createSession(
                                    title: title.isEmpty ? "新远程任务" : title,
                                    workspace: newSessionWorkspace
                                )
                                newSessionTitle = ""
                                showCreateSession = false
                            } catch {
                                createError = error.localizedDescription
                            }
                        }
                    }
                    .font(.body.weight(.semibold))
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var channelColor: Color {
        switch connectionManager.activeChannel {
        case .lan: return .green
        case .relay: return .blue
        case .checking: return .orange
        case .offline: return .red
        }
    }

    private func statusColor(_ status: SessionStatus) -> Color {
        switch status {
        case .idle: return .secondary
        case .running: return .blue
        case .waitingApproval: return .orange
        case .errored: return .red
        }
    }
}
