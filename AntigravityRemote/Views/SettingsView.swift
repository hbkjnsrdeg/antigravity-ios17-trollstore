import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var connectionManager: ConnectionManager
    @ObservedObject var webController: WebPanelController
    @Environment(\.presentationMode) private var presentationMode

    @State private var draftProfile: ServerProfile = ServerProfile()
    @State private var showingBonjour = false
    @State private var showClearCacheAlert = false

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("主机配置列表")) {
                    ForEach(connectionManager.profiles) { profile in
                        Button {
                            connectionManager.selectProfile(profile.id)
                            draftProfile = connectionManager.currentProfile
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(profile.name)
                                        .foregroundColor(.primary)
                                        .font(.body.weight(.medium))
                                    Text(profile.lanURL.isEmpty ? profile.relayURL : profile.lanURL)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if profile.id == connectionManager.currentProfile.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(.accentColor)
                                }
                            }
                        }
                    }
                    .onDelete(perform: connectionManager.deleteProfiles)

                    Button {
                        let newProfile = ServerProfile(name: "主机 \(connectionManager.profiles.count + 1)")
                        connectionManager.updateProfile(newProfile)
                        connectionManager.selectProfile(newProfile.id)
                        draftProfile = newProfile
                    } label: {
                        Label("添加新主机", systemImage: "plus.circle")
                    }
                }

                Section(header: Text("当前主机双通道配置"), footer: Text("智能双通道模式下，Wi-Fi 环境优先直连局域网，局域网不可达或切换蜂窝网络时自动无感切换至中转/官方 Web 面板。")) {
                    TextField("主机名称", text: $draftProfile.name)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("局域网直连地址 (LAN)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                            Button {
                                showingBonjour = true
                            } label: {
                                Label("Bonjour 扫描", systemImage: "bonjour")
                                    .font(.caption.weight(.semibold))
                            }
                        }
                        TextField("例如: http://192.168.1.100:8080", text: $draftProfile.lanURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("中转 / 官方 Web 面板地址 (Relay)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        TextField("例如: https://antigravity.google", text: $draftProfile.relayURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("健康探测路径")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        TextField("例如: / 或 /health", text: $draftProfile.healthPath)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                    }

                    Toggle("允许局域网自签名 HTTPS 证书", isOn: $draftProfile.allowInsecureTLS)
                    Toggle("使用桌面版 User-Agent", isOn: $draftProfile.useDesktopUserAgent)

                    Button {
                        connectionManager.updateProfile(draftProfile)
                        presentationMode.wrappedValue.dismiss()
                    } label: {
                        HStack {
                            Spacer()
                            Text("保存并重新检测通道")
                                .font(.body.weight(.semibold))
                            Spacer()
                        }
                    }
                }

                Section(header: Text("通道切换策略")) {
                    Picker("通道模式", selection: $connectionManager.channelMode) {
                        ForEach(ChannelMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    Picker("自动探测间隔", selection: $connectionManager.autoSwitchInterval) {
                        Text("每 10 秒").tag(10.0)
                        Text("每 15 秒").tag(15.0)
                        Text("每 30 秒").tag(30.0)
                        Text("每 60 秒").tag(60.0)
                    }

                    HStack {
                        Text("当前网络")
                        Spacer()
                        Text(connectionManager.networkTransport.rawValue)
                            .foregroundColor(.secondary)
                    }

                    HStack {
                        Text("当前状态")
                        Spacer()
                        Text(connectionManager.statusMessage)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                }

                Section(header: Text("Web 面板维护")) {
                    Button(role: .destructive) {
                        showClearCacheAlert = true
                    } label: {
                        Label("清除 Web 缓存与登录 Cookie", systemImage: "trash")
                    }
                }
            }
            .navigationTitle("连接设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") {
                        presentationMode.wrappedValue.dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") {
                        connectionManager.updateProfile(draftProfile)
                        presentationMode.wrappedValue.dismiss()
                    }
                    .font(.body.weight(.semibold))
                }
            }
            .onAppear {
                draftProfile = connectionManager.currentProfile
            }
            .onChange(of: connectionManager.currentProfile) { updated in
                draftProfile = updated
            }
            .sheet(isPresented: $showingBonjour) {
                BonjourScannerView()
                    .environmentObject(connectionManager)
            }
            .alert("确认清除缓存？", isPresented: $showClearCacheAlert) {
                Button("取消", role: .cancel) { }
                Button("清除", role: .destructive) {
                    webController.clearWebsiteData()
                    webController.reload()
                }
            } message: {
                Text("这会清除所有 Web 面板的本地缓存与 Cookie，需要重新登录官方 Web 面板。")
            }
        }
        .navigationViewStyle(.stack)
    }
}
