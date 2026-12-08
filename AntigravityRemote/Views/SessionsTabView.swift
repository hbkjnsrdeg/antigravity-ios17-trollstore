import SwiftUI
import UIKit

struct SessionsTabView: View {
    @Environment(TransportRouter.self) private var router
    @Environment(AGYProtocolClient.self) private var apiClient
    @Environment(OfficialPanelController.self) private var panelController

    @State private var searchText = ""
    @State private var showQuickImport = false
    @State private var showQRScanner = false
    @State private var quickLinkInput = ""
    @State private var importFeedback: String?
    @State private var showCreateSession = false
    @State private var newSessionTitle = ""
    @State private var newSessionWorkspace = "~/workspace"
    @State private var createError: String?
    @State private var isImmersivePanel = false

    private var filteredSessions: [RemoteSession] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return apiClient.sessions }
        return apiClient.sessions.filter {
            $0.title.lowercased().contains(q)
                || $0.workspace.lowercased().contains(q)
                || $0.lastPreview.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !isImmersivePanel {
                    routeCapsuleBar
                }

                if let activeNode = router.activeNode {
                    if activeNode.effectiveEngine == .officialPanel,
                       let panelURL = activeNode.resolvedPanelURL {
                        officialRuntimeContainer(node: activeNode, url: panelURL)
                    } else {
                        nativeSessionsList
                    }
                } else {
                    emptyOnboardingView
                }
            }
            .navigationTitle("Antigravity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(isImmersivePanel ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task {
                            await router.probeAllNodes(reason: "顶部刷新")
                            await apiClient.fetchSessions()
                        }
                    } label: {
                        if router.isProbing {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showQuickImport = true
                    } label: {
                        Image(systemName: "link.badge.plus")
                    }
                    .accessibilityLabel("导入原生链接")

                    if router.activeNode?.effectiveEngine == .nativeAPI {
                        Button {
                            showCreateSession = true
                        } label: {
                            Image(systemName: "plus.bubble.fill")
                        }
                        .accessibilityLabel("新建会话")
                    }
                }
            }
            .sheet(isPresented: $showQuickImport) {
                quickImportSheet
            }
            .sheet(isPresented: $showQRScanner) {
                QRScannerSheet { scanned in
                    quickLinkInput = scanned
                    if router.importLink(scanned, activateImmediately: true) != nil {
                        showQuickImport = false
                    }
                }
            }
            .sheet(isPresented: $showCreateSession) {
                createSessionSheet
            }
            .task(id: router.activeNode?.id) {
                await apiClient.fetchSessions()
            }
        }
    }

    // MARK: - Top Multi-Channel Route Capsule

    private var routeCapsuleBar: some View {
        HStack(spacing: 8) {
            Menu {
                Section("路由策略") {
                    ForEach(RoutingStrategy.allCases) { strategy in
                        Button {
                            router.routingStrategy = strategy
                        } label: {
                            if router.routingStrategy == strategy {
                                Label(strategy.displayName, systemImage: "checkmark")
                            } else {
                                Text(strategy.displayName)
                            }
                        }
                    }
                }

                if !router.nodes.isEmpty {
                    Section("快捷切换节点") {
                        ForEach(router.nodes) { node in
                            Button {
                                router.pinAndActivate(node)
                            } label: {
                                let rttStr = router.nodeLatencies[node.id].map { " (\($0)ms)" } ?? ""
                                if router.activeNode?.id == node.id {
                                    Label("[\(node.category.badgeText)] \(node.name)\(rttStr)", systemImage: "checkmark")
                                } else {
                                    Text("[\(node.category.badgeText)] \(node.name)\(rttStr)")
                                }
                            }
                        }
                    }
                }

                Divider()

                Button {
                    Task { await router.probeAllNodes(reason: "胶囊测速") }
                } label: {
                    Label("全节点并发测速", systemImage: "speedometer")
                }
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(activeBadgeColor)
                        .frame(width: 8, height: 8)
                    Text(router.activeNode?.category.badgeText ?? "OFFLINE")
                        .font(.caption.bold())
                        .foregroundStyle(activeBadgeColor)
                    if let rtt = router.activeLatencyMs {
                        Text("\(rtt)ms")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(activeBadgeColor.opacity(0.14), in: Capsule())
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(router.activeNode?.name ?? "未连接节点")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text(router.statusMessage)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Text(router.networkTransport.rawValue)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground))
    }

    // MARK: - Official Remote Runtime (Google AccountChooser & antigravity.google.com/r/...)

    @ViewBuilder
    private func officialRuntimeContainer(node: EndpointNode, url: URL) -> some View {
        VStack(spacing: 0) {
            if panelController.isLoading && panelController.estimatedProgress < 1.0 {
                ProgressView(value: panelController.estimatedProgress)
                    .progressViewStyle(.linear)
                    .frame(height: 2)
            }

            ZStack(alignment: .topTrailing) {
                OfficialRemoteRuntimeView(
                    url: url,
                    allowInsecureTLS: node.allowInsecureTLS,
                    customHeaders: node.customHeaders,
                    controller: panelController,
                    onTransportFailure: { reason in
                        router.failoverFromActiveNode(reason: reason)
                    }
                )

                if let err = panelController.lastErrorMessage {
                    VStack(spacing: 12) {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.largeTitle)
                            .foregroundStyle(.orange)
                        Text("远程面板连接中断")
                            .font(.headline)
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        HStack(spacing: 12) {
                            Button("重试") { panelController.reload() }
                                .buttonStyle(.borderedProminent)
                            Button("测速切通道") {
                                panelController.lastErrorMessage = nil
                                Task { await router.probeAllNodes(reason: "断连切换") }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if isImmersivePanel {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isImmersivePanel = false
                        }
                    } label: {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.caption.bold())
                            .padding(9)
                            .background(.ultraThinMaterial, in: Circle())
                            .shadow(radius: 3)
                    }
                    .padding(.top, 10)
                    .padding(.trailing, 12)
                }
            }

            if !isImmersivePanel {
                HStack {
                    Button { panelController.goBack() } label: {
                        Image(systemName: "chevron.backward")
                    }
                    .disabled(!panelController.canGoBack)

                    Spacer()

                    Button { panelController.goForward() } label: {
                        Image(systemName: "chevron.forward")
                    }
                    .disabled(!panelController.canGoForward)

                    Spacer()

                    Button {
                        panelController.loadIfNeeded(url, customHeaders: node.customHeaders, force: true)
                    } label: {
                        Image(systemName: "house")
                    }

                    Spacer()

                    Button { panelController.reload() } label: {
                        Image(systemName: "arrow.clockwise")
                    }

                    Spacer()

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isImmersivePanel = true
                        }
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                    }
                }
                .font(.system(size: 15, weight: .medium))
                .padding(.horizontal, 24)
                .padding(.vertical, 9)
                .background(Color(.secondarySystemBackground))
            }
        }
    }

    // MARK: - Pure Native SwiftUI Session Workbench (LAN / Relay API)

    private var nativeSessionsList: some View {
        List {
            if let error = apiClient.lastError {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("原生协议同步失败", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orange)
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let node = router.activeNode {
                            Button("切换该节点为「官方远程面板运行时」") {
                                var updated = node
                                updated.engineMode = .officialPanel
                                router.upsertNode(updated)
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.top, 2)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("远程 Agent 会话 (\(filteredSessions.count))") {
                if apiClient.isLoadingSessions && apiClient.sessions.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView("正在同步会话...")
                        Spacer()
                    }
                    .padding(.vertical, 20)
                } else if filteredSessions.isEmpty {
                    ContentUnavailableView(
                        "暂无远程会话",
                        systemImage: "bubble.left.and.bubble.right",
                        description: Text("点击右上角 + 创建新任务，或下拉刷新同步。")
                    )
                } else {
                    ForEach(filteredSessions) { session in
                        NavigationLink(value: session) {
                            sessionRow(session)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                Task { try? await apiClient.deleteSession(sessionId: session.id) }
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $searchText, prompt: "搜索会话标题 / 工作区")
        .refreshable {
            await router.probeAllNodes(reason: "下拉刷新")
            await apiClient.fetchSessions()
        }
        .navigationDestination(for: RemoteSession.self) { session in
            SessionChatView(session: session)
        }
    }

    private func sessionRow(_ session: RemoteSession) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(session.title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Text(session.status.displayText)
                    .font(.caption2.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(statusColor(session.status).opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
                    .foregroundStyle(statusColor(session.status))
            }
            if !session.lastPreview.isEmpty {
                Text(session.lastPreview)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            HStack {
                Label(session.workspace, systemImage: "folder")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text(session.model)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    // MARK: - Onboarding & Sheets

    private var emptyOnboardingView: some View {
        ContentUnavailableView {
            Label("接入你的 Antigravity", systemImage: "antenna.radiowaves.left.and.right")
        } description: {
            Text("支持直接粘贴 Google AccountChooser / antigravity.google.com/r/... 原生远程链接、添加多个中转节点池，或前往 Bonjour 扫描局域网直连。")
        } actions: {
            VStack(spacing: 10) {
                Button {
                    if let clip = UIPasteboard.general.string, !clip.isEmpty {
                        quickLinkInput = clip
                    }
                    showQuickImport = true
                } label: {
                    Label("粘贴 / 扫码导入原生链接", systemImage: "link.badge.plus")
                        .frame(maxWidth: 260)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    showQRScanner = true
                } label: {
                    Label("扫描远程二维码", systemImage: "qrcode.viewfinder")
                        .frame(maxWidth: 260)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var quickImportSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("粘贴 AGY 原生链接 / 中转地址 / 局域网地址", text: $quickLinkInput, axis: .vertical)
                        .lineLimit(3...6)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    HStack {
                        Button {
                            if let clip = UIPasteboard.general.string {
                                quickLinkInput = clip
                            }
                        } label: {
                            Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                        }
                        Spacer()
                        Button {
                            showQRScanner = true
                        } label: {
                            Label("相机扫码", systemImage: "qrcode.viewfinder")
                        }
                    }
                    .font(.subheadline)
                } header: {
                    Text("一键智能识别导入")
                } footer: {
                    Text("自动识别 accounts.google.com/AccountChooser?...&continue=https://antigravity.google.com/r/...、局域网 IP:Port、Cloudflare Tunnel、FRP、Tailscale 及带 ?token= 的链接，Token 自动存入 Keychain。")
                }

                if let importFeedback {
                    Section {
                        Text(importFeedback)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("导入远程链接")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showQuickImport = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("解析并接入") {
                        let imported = router.importLinksBatch(quickLinkInput)
                        if !imported.isEmpty {
                            importFeedback = nil
                            quickLinkInput = ""
                            showQuickImport = false
                        } else {
                            importFeedback = "无法识别该链接，请检查是否包含有效域名或 IP。"
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(quickLinkInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private var createSessionSheet: some View {
        NavigationStack {
            Form {
                Section("新建远程 Agent 会话") {
                    TextField("任务标题（例如：打包发布版本）", text: $newSessionTitle)
                    TextField("远程工作区路径", text: $newSessionWorkspace)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if let createError {
                    Section {
                        Text(createError).font(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("新建会话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showCreateSession = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        Task {
                            createError = nil
                            let t = newSessionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                            do {
                                _ = try await apiClient.createSession(
                                    title: t.isEmpty ? "远程任务" : t,
                                    workspace: newSessionWorkspace
                                )
                                newSessionTitle = ""
                                showCreateSession = false
                            } catch {
                                createError = error.localizedDescription
                            }
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private var activeBadgeColor: Color {
        guard let cat = router.activeNode?.category else { return .red }
        switch cat {
        case .lan: return .green
        case .relay: return .blue
        case .nativeLink: return .purple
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
