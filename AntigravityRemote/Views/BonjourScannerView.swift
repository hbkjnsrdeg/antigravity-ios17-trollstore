import SwiftUI

struct BonjourScannerView: View {
    var showCloseButton: Bool = false

    @EnvironmentObject private var connectionManager: ConnectionManager
    @Environment(\.presentationMode) private var presentationMode
    @StateObject private var scanner = BonjourScanner()

    @State private var filterText: String = ""
    @State private var onlyAntigravity: Bool = false

    private var filteredServices: [DiscoveredService] {
        scanner.services.filter { service in
            if onlyAntigravity && !service.isAntigravityService {
                return false
            }
            let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if query.isEmpty { return true }
            return service.name.lowercased().contains(query)
                || (service.ipAddress?.lowercased().contains(query) ?? false)
                || service.type.lowercased().contains(query)
        }
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    HStack {
                        if scanner.isScanning {
                            ProgressView()
                                .padding(.trailing, 6)
                        } else {
                            Image(systemName: "bonjour")
                                .foregroundColor(.accentColor)
                        }
                        Text(scanner.statusText)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        Spacer()
                        Button(scanner.isScanning ? "停止" : "重新扫描") {
                            if scanner.isScanning {
                                scanner.stopScan()
                            } else {
                                scanner.startScan()
                            }
                        }
                        .font(.subheadline.weight(.medium))
                    }

                    TextField("搜索主机名 / IP / 服务类型...", text: $filterText)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)

                    Toggle("仅显示 Antigravity 服务", isOn: $onlyAntigravity)
                }

                Section(header: Text("已发现的局域网服务 (\(filteredServices.count))")) {
                    if filteredServices.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("暂未发现匹配服务")
                                .font(.headline)
                            Text("支持自动发现 _antigravity._tcp、_http._tcp 与 _https._tcp 服务。请确保手机与主机处于同一 Wi-Fi 局域网，并在 iOS 系统弹窗中允许「本地网络」访问。")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 8)
                    } else {
                        ForEach(filteredServices) { service in
                            serviceRow(service)
                        }
                    }
                }
            }
            .listStyle(InsetGroupedListStyle())
            .navigationTitle("Bonjour 局域网扫描")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if showCloseButton {
                        Button("关闭") {
                            presentationMode.wrappedValue.dismiss()
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        scanner.startScan()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .onAppear {
                scanner.startScan()
            }
            .onDisappear {
                scanner.stopScan()
            }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder
    private func serviceRow(_ service: DiscoveredService) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(service.name)
                    .font(.headline)
                Spacer()
                Text(service.isAntigravityService ? "ANTIGRAVITY" : service.scheme.uppercased())
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(service.isAntigravityService ? Color.green.opacity(0.18) : Color.blue.opacity(0.14))
                    .foregroundColor(service.isAntigravityService ? .green : .blue)
                    .cornerRadius(4)
            }

            if let urlStr = service.resolvedURLString {
                Text(urlStr)
                    .font(.system(.subheadline, design: .monospaced))
                    .foregroundColor(.primary)

                HStack(spacing: 12) {
                    Button {
                        connectionManager.applyBonjourService(
                            name: service.name,
                            urlString: urlStr,
                            createNewProfile: false
                        )
                        presentationMode.wrappedValue.dismiss()
                    } label: {
                        Label("设为当前局域网", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        connectionManager.applyBonjourService(
                            name: service.name,
                            urlString: urlStr,
                            createNewProfile: true
                        )
                        presentationMode.wrappedValue.dismiss()
                    } label: {
                        Label("新建主机", systemImage: "plus.circle")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.top, 2)
            } else {
                Text("正在解析地址...")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}
