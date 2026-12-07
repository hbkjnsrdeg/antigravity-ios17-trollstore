import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var connectionManager: ConnectionManager
    @StateObject private var webController = WebPanelController()

    @State private var showBonjourSheet = false
    @State private var showSettingsSheet = false
    @State private var isImmersiveMode = false

    var body: some View {
        VStack(spacing: 0) {
            if !isImmersiveMode {
                topStatusBar
            }

            if webController.isLoading && webController.estimatedProgress < 1.0 {
                ProgressView(value: webController.estimatedProgress)
                    .progressViewStyle(LinearProgressViewStyle(tint: .accentColor))
                    .frame(height: 2)
            }

            ZStack {
                if let targetURL = connectionManager.activeURL {
                    WebPanelView(
                        url: targetURL,
                        allowInsecureTLS: connectionManager.currentProfile.allowInsecureTLS,
                        useDesktopUserAgent: connectionManager.currentProfile.useDesktopUserAgent,
                        controller: webController,
                        onNetworkFailure: {
                            connectionManager.reportWebViewLoadFailure()
                        }
                    )
                } else {
                    emptyStateView
                }

                if let errorMsg = webController.lastErrorMessage {
                    errorOverlay(message: errorMsg)
                }

                if isImmersiveMode {
                    VStack {
                        HStack {
                            Spacer()
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    isImmersiveMode = false
                                }
                            } label: {
                                Image(systemName: "arrow.down.right.and.arrow.up.left")
                                    .font(.caption.weight(.bold))
                                    .padding(8)
                                    .background(Color(.systemBackground).opacity(0.85))
                                    .clipShape(Circle())
                                    .shadow(radius: 3)
                            }
                            .padding(.trailing, 12)
                            .padding(.top, 8)
                        }
                        Spacer()
                    }
                }
            }

            if !isImmersiveMode {
                bottomToolbar
            }
        }
        .sheet(isPresented: $showBonjourSheet) {
            BonjourScannerView()
                .environmentObject(connectionManager)
        }
        .sheet(isPresented: $showSettingsSheet) {
            SettingsView(webController: webController)
                .environmentObject(connectionManager)
        }
    }

    private var topStatusBar: some View {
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
                    Task { await connectionManager.evaluateChannels(forceReload: true) }
                } label: {
                    Label("立即重新探测双通道", systemImage: "arrow.triangle.2.circlepath")
                }
            } label: {
                HStack(spacing: 6) {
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

            Button {
                showBonjourSheet = true
            } label: {
                Image(systemName: "bonjour")
                    .font(.body)
            }
            .accessibilityLabel("Bonjour 扫描")

            Button {
                showSettingsSheet = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.body)
            }
            .accessibilityLabel("设置")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground))
    }

    private var bottomToolbar: some View {
        HStack {
            Button {
                webController.goBack()
            } label: {
                Image(systemName: "chevron.backward")
            }
            .disabled(!webController.canGoBack)

            Spacer()

            Button {
                webController.goForward()
            } label: {
                Image(systemName: "chevron.forward")
            }
            .disabled(!webController.canGoForward)

            Spacer()

            Button {
                if let url = connectionManager.activeURL {
                    webController.loadIfNeeded(url, force: true)
                } else {
                    Task { await connectionManager.evaluateChannels(forceReload: true) }
                }
            } label: {
                Image(systemName: "house")
            }

            Spacer()

            Button {
                webController.reload()
            } label: {
                Image(systemName: "arrow.clockwise")
            }

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isImmersiveMode = true
                }
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }
        }
        .font(.system(size: 16, weight: .medium))
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground))
    }

    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 44))
                .foregroundColor(.accentColor)

            Text("Antigravity 远程客户端")
                .font(.title3.weight(.semibold))

            Text(connectionManager.statusMessage)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            HStack(spacing: 12) {
                Button {
                    showBonjourSheet = true
                } label: {
                    Label("Bonjour 扫描", systemImage: "bonjour")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    showSettingsSheet = true
                } label: {
                    Label("配置地址", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }

    private func errorOverlay(message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 36))
                .foregroundColor(.orange)

            Text("页面加载失败")
                .font(.headline)

            Text(message)
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            HStack(spacing: 12) {
                Button("重试加载") {
                    webController.reload()
                }
                .buttonStyle(.borderedProminent)

                Button("重测双通道") {
                    webController.lastErrorMessage = nil
                    Task { await connectionManager.evaluateChannels(forceReload: true) }
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(24)
        .background(Color(.systemBackground).opacity(0.96))
        .cornerRadius(16)
        .shadow(color: Color.black.opacity(0.15), radius: 12)
        .padding(24)
    }

    private var channelColor: Color {
        switch connectionManager.activeChannel {
        case .lan: return .green
        case .relay: return .blue
        case .checking: return .orange
        case .offline: return .red
        }
    }
}
