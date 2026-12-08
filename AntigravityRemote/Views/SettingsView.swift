import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(TransportRouter.self) private var router
    @Environment(DiagnosticLogStore.self) private var logger
    @Environment(OfficialPanelController.self) private var panelController

    @State private var showExportAlert = false
    @State private var showImportJSONSheet = false
    @State private var importJSONText = ""
    @State private var importResultMsg: String?
    @State private var showClearCookiesAlert = false

    var body: some View {
        @Bindable var bindableRouter = router

        NavigationStack {
            Form {
                Section("路由与流式传输策略") {
                    Picker("多通道切换策略", selection: $bindableRouter.routingStrategy) {
                        ForEach(RoutingStrategy.allCases) { strat in
                            Text(strat.displayName).tag(strat)
                        }
                    }

                    Picker("流式数据面传输", selection: $bindableRouter.streamTransportMode) {
                        ForEach(StreamTransportMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    Picker("后台巡检测速间隔", selection: $bindableRouter.autoProbeInterval) {
                        Text("每 10 秒").tag(10.0)
                        Text("每 20 秒").tag(20.0)
                        Text("每 30 秒").tag(30.0)
                        Text("每 60 秒").tag(60.0)
                    }
                }

                Section("配置备份与迁移") {
                    Button {
                        UIPasteboard.general.string = router.exportNodesJSON()
                        showExportAlert = true
                    } label: {
                        Label("复制全部节点配置 JSON 到剪贴板", systemImage: "square.and.arrow.up")
                    }

                    Button {
                        if let clip = UIPasteboard.general.string {
                            importJSONText = clip
                        }
                        showImportJSONSheet = true
                    } label: {
                        Label("从 JSON 恢复节点与中转池", systemImage: "square.and.arrow.down")
                    }
                }

                Section("诊断与维护") {
                    NavigationLink {
                        DiagnosticLogView()
                    } label: {
                        HStack {
                            Label("实时网络与协议诊断日志", systemImage: "doc.plaintext")
                            Spacer()
                            Text("\(logger.entries.count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    Button(role: .destructive) {
                        showClearCookiesAlert = true
                    } label: {
                        Label("清除官方远程面板 Cookie 与登录态", systemImage: "trash")
                    }
                }

                Section("关于") {
                    LabeledContent("客户端版本", value: "1.0.0 (iOS 17.0+ TrollStore)")
                    LabeledContent("当前网络", value: router.networkTransport.rawValue)
                    LabeledContent("已配置节点数", value: "\(router.nodes.count)")
                }
            }
            .navigationTitle("设置与诊断")
            .navigationBarTitleDisplayMode(.inline)
            .alert("已复制配置 JSON", isPresented: $showExportAlert) {
                Button("好的", role: .cancel) {}
            } message: {
                Text("节点结构已复制到剪贴板（为保护隐私，Keychain 中的认证 Token 不会明文导出）。")
            }
            .alert("确认清除登录态？", isPresented: $showClearCookiesAlert) {
                Button("取消", role: .cancel) {}
                Button("清除", role: .destructive) {
                    panelController.clearWebSession()
                    logger.log(.warning, category: "Auth", "已清除官方远程面板 Cookie 与本地缓存")
                }
            } message: {
                Text("清除后下次打开 Google AccountChooser / antigravity.google.com 节点时需要重新登录。")
            }
            .sheet(isPresented: $showImportJSONSheet) {
                NavigationStack {
                    Form {
                        Section("粘贴节点配置 JSON") {
                            TextEditor(text: $importJSONText)
                                .font(.caption.monospaced())
                                .frame(minHeight: 220)
                        }
                        if let importResultMsg {
                            Section {
                                Text(importResultMsg).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .navigationTitle("导入节点备份")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { showImportJSONSheet = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("导入") {
                                do {
                                    let count = try router.importNodesJSON(importJSONText)
                                    importResultMsg = "成功导入 \(count) 个节点"
                                    showImportJSONSheet = false
                                } catch {
                                    importResultMsg = "导入失败：\(error.localizedDescription)"
                                }
                            }
                            .fontWeight(.semibold)
                        }
                    }
                }
            }
        }
    }
}

private struct DiagnosticLogView: View {
    @Environment(DiagnosticLogStore.self) private var logger

    var body: some View {
        List(logger.entries) { entry in
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(entry.level.rawValue)
                        .font(.caption2.bold().monospaced())
                        .foregroundStyle(color(for: entry.level))
                    Text("[\(entry.category)]")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(entry.timestamp, style: .time)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(entry.message)
                    .font(.caption)
                    .textSelection(.enabled)
            }
            .padding(.vertical, 2)
        }
        .listStyle(.plain)
        .navigationTitle("实时诊断日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("清空") { logger.clear() }
            }
        }
    }

    private func color(for level: DiagnosticLogEntry.Level) -> Color {
        switch level {
        case .info: return .blue
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }
}
