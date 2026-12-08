import SwiftUI
import UIKit

struct RoutesTabView: View {
    @Environment(TransportRouter.self) private var router

    @State private var editingNode: EndpointNode?
    @State private var showImportSheet = false
    @State private var showQRScanner = false
    @State private var pasteInput = ""
    @State private var importError: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(router.statusMessage)
                                .font(.subheadline.weight(.medium))
                            Text("当前网络：\(router.networkTransport.rawValue) · 策略：\(router.routingStrategy.displayName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            Task { await router.probeAllNodes(reason: "节点页测速") }
                        } label: {
                            if router.isProbing {
                                ProgressView()
                            } else {
                                Label("全测速", systemImage: "speedometer")
                                    .font(.caption.weight(.semibold))
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }

                categorySection(.lan, emptyHint: "暂无局域网直连节点，可到「Bonjour」一键扫描或点击右上角添加。")
                categorySection(.relay, emptyHint: "可添加任意多个中转节点（Cloudflare Tunnel / FRP / Tailscale / 自建反代），自动并发测速择优与故障转移。")
                categorySection(.nativeLink, emptyHint: "支持粘贴或扫码导入 Google AccountChooser / antigravity.google.com/r/... 原生远程链接。")
            }
            .listStyle(.insetGrouped)
            .navigationTitle("节点与中转池")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showQRScanner = true } label: {
                        Image(systemName: "qrcode.viewfinder")
                    }
                    .accessibilityLabel("扫码导入")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            if let clip = UIPasteboard.general.string, !clip.isEmpty {
                                pasteInput = clip
                            }
                            showImportSheet = true
                        } label: {
                            Label("粘贴原生链接 / 智能识别", systemImage: "link.badge.plus")
                        }
                        Divider()
                        Button {
                            editingNode = EndpointNode(name: "新局域网节点", category: .lan, baseURL: "http://192.168.1.100:8080", priority: 1)
                        } label: {
                            Label("手动添加局域网节点", systemImage: "wifi")
                        }
                        Button {
                            editingNode = EndpointNode(name: "中转节点 \(router.nodes(in: .relay).count + 1)", category: .relay, baseURL: "https://", priority: 20)
                        } label: {
                            Label("添加中转节点到中转池", systemImage: "arrow.triangle.branch")
                        }
                        Button {
                            editingNode = EndpointNode(name: "AGY 原生链接", category: .nativeLink, baseURL: "https://antigravity.google.com/r/", priority: 50, engineMode: .officialPanel, healthPath: "/", allowInsecureTLS: false)
                        } label: {
                            Label("手动添加原生远程链接", systemImage: "link.circle")
                        }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                    }
                }
            }
            .sheet(item: $editingNode) { node in
                NodeEditorSheet(initialNode: node)
            }
            .sheet(isPresented: $showImportSheet) {
                importLinkSheet
            }
            .sheet(isPresented: $showQRScanner) {
                QRScannerSheet { code in
                    router.importLink(code, activateImmediately: true)
                }
            }
        }
    }

    @ViewBuilder
    private func categorySection(_ category: RouteCategory, emptyHint: String) -> some View {
        let items = router.nodes(in: category)
        Section {
            if items.isEmpty {
                Text(emptyHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                ForEach(items) { node in
                    nodeRow(node)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                router.deleteNode(node.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                            Button {
                                editingNode = node
                            } label: {
                                Label("编辑", systemImage: "pencil")
                            }
                            .tint(.blue)
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                router.pinAndActivate(node)
                            } label: {
                                Label("立即使用", systemImage: "bolt.fill")
                            }
                            .tint(.green)
                        }
                }
            }
        } header: {
            HStack {
                Label(category.displayName, systemImage: category.iconName)
                Spacer()
                Text("\(items.count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func nodeRow(_ node: EndpointNode) -> some View {
        let isActive = router.activeNode?.id == node.id
        let latency = router.nodeLatencies[node.id]
        let reachable = router.nodeReachable[node.id]

        return Button {
            router.pinAndActivate(node)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(node.name)
                            .font(.body.weight(isActive ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if isActive {
                            Text("当前")
                                .font(.caption2.bold())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.18), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                        }
                    }

                    Text(node.directRemoteURL.isEmpty ? node.baseURL : node.directRemoteURL)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        Text("优先级 \(node.priority)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(node.effectiveEngine == .officialPanel ? "官方运行时" : "原生协议")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if !node.accountEmail.isEmpty {
                            Text(node.accountEmail)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    if let latency {
                        Text("\(latency)ms")
                            .font(.caption.monospacedDigit().bold())
                            .foregroundStyle(latency < 80 ? .green : (latency < 220 ? .orange : .red))
                    } else if reachable == false {
                        Text("超时")
                            .font(.caption2.bold())
                            .foregroundStyle(.red)
                    } else {
                        Text("待测")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        editingNode = node
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var importLinkSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("每行一条：原生链接 / 一堆中转地址 / 局域网地址", text: $pasteInput, axis: .vertical)
                        .lineLimit(4...10)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        if let clip = UIPasteboard.general.string { pasteInput = clip }
                    } label: {
                        Label("读取剪贴板", systemImage: "doc.on.clipboard")
                    }
                } header: {
                    Text("批量导入节点（每行一条）")
                } footer: {
                    Text("可一次性粘贴多条链接（如 1 条 Google AccountChooser 原生链接 + 多条中转节点 + 局域网 IP），自动分类入池并立即并发测速。")
                }
                if let importError {
                    Section {
                        Text(importError).font(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("智能批量导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showImportSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入并测速") {
                        let imported = router.importLinksBatch(pasteInput)
                        if !imported.isEmpty {
                            importError = nil
                            pasteInput = ""
                            showImportSheet = false
                        } else {
                            importError = "链接格式无效，请检查后重试。"
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

struct NodeEditorSheet: View {
    @Environment(TransportRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var draft: EndpointNode
    @State private var token: String
    @State private var customHeaderKey = ""
    @State private var customHeaderValue = ""

    init(initialNode: EndpointNode) {
        _draft = State(initialValue: initialNode)
        _token = State(initialValue: KeychainStore.loadToken(for: initialNode.id))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("基础信息") {
                    TextField("节点名称", text: $draft.name)
                    Picker("通道类型", selection: $draft.category) {
                        ForEach(RouteCategory.allCases) { cat in
                            Text(cat.displayName).tag(cat)
                        }
                    }
                    TextField("连接地址 (URL)", text: $draft.baseURL, axis: .vertical)
                        .lineLimit(1...4)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Stepper("优先级权重：\(draft.priority)（越小越优先）", value: $draft.priority, in: 1...99)
                    Toggle("启用此节点", isOn: $draft.isEnabled)
                }

                Section("认证与安全 (Keychain)") {
                    SecureField("Bearer Token / Pairing Secret（可选）", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Toggle("允许局域网/反代自签名 HTTPS 证书", isOn: $draft.allowInsecureTLS)
                }

                Section("渲染引擎与协议路径") {
                    Picker("引擎模式", selection: $draft.engineMode) {
                        ForEach(EngineMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    HStack {
                        Text("REST 前缀")
                        Spacer()
                        TextField("/api", text: $draft.apiPrefix)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                    }
                    HStack {
                        Text("WebSocket 路径")
                        Spacer()
                        TextField("/ws", text: $draft.wsPath)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                    }
                    HStack {
                        Text("SSE 路径")
                        Spacer()
                        TextField("/sse", text: $draft.ssePath)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                    }
                    HStack {
                        Text("健康探测路径")
                        Spacer()
                        TextField("/api/health", text: $draft.healthPath)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                    }
                }

                Section("自定义 HTTP 请求头（适配 CF Access / 反代鉴权）") {
                    ForEach(draft.customHeaders.keys.sorted(), id: \.self) { key in
                        HStack {
                            Text(key).font(.caption.monospaced())
                            Spacer()
                            Text(draft.customHeaders[key] ?? "")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                draft.customHeaders.removeValue(forKey: key)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }

                    HStack {
                        TextField("Header 名称", text: $customHeaderKey)
                            .textInputAutocapitalization(.never)
                        TextField("值", text: $customHeaderValue)
                            .textInputAutocapitalization(.never)
                        Button("添加") {
                            let k = customHeaderKey.trimmingCharacters(in: .whitespacesAndNewlines)
                            let v = customHeaderValue.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !k.isEmpty && !v.isEmpty {
                                draft.customHeaders[k] = v
                                customHeaderKey = ""
                                customHeaderValue = ""
                            }
                        }
                        .disabled(customHeaderKey.isEmpty || customHeaderValue.isEmpty)
                    }
                }
            }
            .navigationTitle("配置节点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        router.upsertNode(draft, token: token)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(draft.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
