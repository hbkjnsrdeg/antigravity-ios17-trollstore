import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var connectionManager: ConnectionManager

    @State private var draftProfile: ServerProfile = ServerProfile()
    @State private var draftToken: String = ""
    @State private var showingBonjour = false
    @State private var savedBanner = false

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("节点列表")) {
                    ForEach(connectionManager.profiles) { profile in
                        Button {
                            connectionManager.selectProfile(profile.id)
                            loadDraft()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(profile.name)
                                        .foregroundColor(.primary)
                                        .font(.body.weight(.medium))
                                    Text(profile.lanURL.isEmpty ? (profile.relayURL.isEmpty ? "未配置地址" : profile.relayURL) : profile.lanURL)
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
                        let newProfile = ServerProfile(name: "节点 \(connectionManager.profiles.count + 1)")
                        connectionManager.updateProfile(newProfile)
                        connectionManager.selectProfile(newProfile.id)
                        loadDraft()
                    } label: {
                        Label("新增 Antigravity 节点", systemImage: "plus.circle")
                    }
                }

                Section(
                    header: Text("双通道与认证配置"),
                    footer: Text("Token 使用 iOS Keychain 加密保存。智能双通道模式下，Wi-Fi 优先局域网直连，切蜂窝或局域网离线时自动切换至中转通道。")
                ) {
                    TextField("节点名称", text: $draftProfile.name)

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
                        Text("中转通道地址 (Relay)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        TextField("例如: https://relay.example.com", text: $draftProfile.relayURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("认证 Token / Pairing Secret (Keychain)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        SecureField("输入 Bearer Token（可选）", text: $draftToken)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                    }

                    Toggle("允许局域网自签名 HTTPS 证书", isOn: $draftProfile.allowInsecureTLS)
                }

                Section(header: Text("原生协议路径映射")) {
                    HStack {
                        Text("REST API 前缀")
                        Spacer()
                        TextField("/api", text: $draftProfile.apiPrefix)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                    }
                    HStack {
                        Text("WebSocket 路径")
                        Spacer()
                        TextField("/ws", text: $draftProfile.wsPath)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                    }
                    HStack {
                        Text("健康检查路径")
                        Spacer()
                        TextField("/api/health", text: $draftProfile.healthPath)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                    }
                }

                Section(header: Text("双通道切换策略")) {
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
                        Text("通道状态")
                        Spacer()
                        Text(connectionManager.statusMessage)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.trailing)
                    }

                    Button {
                        connectionManager.updateProfile(draftProfile, token: draftToken)
                        savedBanner = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            savedBanner = false
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Text(savedBanner ? "已保存并重测通道 ✓" : "保存并重新探测双通道")
                                .font(.body.weight(.semibold))
                            Spacer()
                        }
                    }
                }
            }
            .navigationTitle("节点与通道")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { loadDraft() }
            .onChange(of: connectionManager.currentProfile) { _ in loadDraft() }
            .sheet(isPresented: $showingBonjour) {
                BonjourScannerView(showCloseButton: true)
                    .environmentObject(connectionManager)
            }
        }
        .navigationViewStyle(.stack)
    }

    private func loadDraft() {
        draftProfile = connectionManager.currentProfile
        draftToken = KeychainStore.loadToken(for: draftProfile.id)
    }
}
