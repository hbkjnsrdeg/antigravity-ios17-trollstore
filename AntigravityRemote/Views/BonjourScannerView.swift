import SwiftUI

struct BonjourScannerView: View {
    @Environment(TransportRouter.self) private var router
    @State private var scanner = BonjourScanner()
    @State private var filterText = ""
    @State private var onlyAntigravity = false
    @State private var addedToast: String?

    private var filteredServices: [DiscoveredService] {
        scanner.services.filter { svc in
            if onlyAntigravity && !svc.isAntigravityService { return false }
            let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if q.isEmpty { return true }
            return svc.name.lowercased().contains(q)
                || (svc.ipAddress?.lowercased().contains(q) ?? false)
                || svc.type.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        if scanner.isScanning {
                            ProgressView().padding(.trailing, 4)
                        } else {
                            Image(systemName: "bonjour").foregroundStyle(Color.accentColor)
                        }
                        Text(scanner.statusText)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(scanner.isScanning ? "停止" : "扫描") {
                            if scanner.isScanning { scanner.stopScan() } else { scanner.startScan() }
                        }
                        .font(.subheadline.weight(.semibold))
                    }

                    Toggle("仅显示 Antigravity 服务", isOn: $onlyAntigravity)
                }

                if let addedToast {
                    Section {
                        Label(addedToast, systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.green)
                    }
                }

                Section("局域网发现结果 (\(filteredServices.count))") {
                    if filteredServices.isEmpty {
                        ContentUnavailableView(
                            "暂未发现匹配服务",
                            systemImage: "wifi.exclamationmark",
                            description: Text("支持发现 _antigravity._tcp、_http._tcp 与 _https._tcp。请确认手机与主机在同一 Wi-Fi 并允许本地网络权限。")
                        )
                    } else {
                        ForEach(filteredServices) { service in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(service.name)
                                        .font(.headline)
                                    Spacer()
                                    Text(service.isAntigravityService ? "ANTIGRAVITY" : service.scheme.uppercased())
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(
                                            (service.isAntigravityService ? Color.green : Color.blue).opacity(0.16),
                                            in: RoundedRectangle(cornerRadius: 4)
                                        )
                                        .foregroundStyle(service.isAntigravityService ? .green : .blue)
                                }

                                if let urlStr = service.resolvedURLString {
                                    Text(urlStr)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.primary)

                                    HStack(spacing: 10) {
                                        Button {
                                            let node = router.addBonjourNode(name: service.name, urlString: urlStr)
                                            router.pinAndActivate(node)
                                            addedToast = "已加入局域网并切换至「\(node.name)」"
                                        } label: {
                                            Label("添加并直连", systemImage: "bolt.fill")
                                                .font(.caption.weight(.semibold))
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)

                                        Button {
                                            let node = router.addBonjourNode(name: service.name, urlString: urlStr)
                                            addedToast = "已加入局域网节点池：「\(node.name)」"
                                        } label: {
                                            Label("加入节点池", systemImage: "plus.circle")
                                                .font(.caption.weight(.semibold))
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                    .padding(.top, 2)
                                } else {
                                    Text("正在解析 IP 与端口...")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $filterText, prompt: "过滤主机名 / IP / 服务类型")
            .navigationTitle("Bonjour 扫描")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { scanner.startScan() } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .onAppear { scanner.startScan() }
            .onDisappear { scanner.stopScan() }
        }
    }
}
