import Foundation
import Observation
import Darwin

struct DiscoveredService: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let type: String
    let domain: String
    let hostName: String?
    let ipAddress: String?
    let port: Int
    let txtMetadata: [String: String]

    var isAntigravityService: Bool {
        let lowerType = type.lowercased()
        let lowerName = name.lowercased()
        return lowerType.contains("antigravity")
            || lowerType.contains("multigravity")
            || lowerType.contains("_mgy.")
            || lowerName.contains("antigravity")
            || lowerName.contains("multigravity")
            || lowerName.contains("agy")
    }

    var scheme: String {
        if type.lowercased().contains("_https.") || port == 443 || port == 8443 {
            return "https"
        }
        if let txtScheme = txtMetadata["scheme"], !txtScheme.isEmpty {
            return txtScheme
        }
        return "http"
    }

    var resolvedURLString: String? {
        guard port > 0 else { return nil }
        let host = ipAddress ?? hostName?.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard let targetHost = host, !targetHost.isEmpty else { return nil }

        let formattedHost = targetHost.contains(":") ? "[\(targetHost)]" : targetHost
        let path = txtMetadata["path"] ?? ""
        if (scheme == "http" && port == 80) || (scheme == "https" && port == 443) {
            return "\(scheme)://\(formattedHost)\(path)"
        }
        return "\(scheme)://\(formattedHost):\(port)\(path)"
    }
}

@MainActor
@Observable
final class BonjourScanner {
    private(set) var services: [DiscoveredService] = []
    private(set) var isScanning: Bool = false
    private(set) var statusText: String = "点击扫描发现局域网 Antigravity 节点"

    private let bridge = BonjourDelegateBridge()

    init() {
        bridge.onUpdate = { [weak self] list in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.services = list
                self.statusText = list.isEmpty
                    ? "正在通过 Bonjour (mDNS) 扫描局域网..."
                    : "已发现 \(list.count) 个局域网服务"
            }
        }
        bridge.onError = { [weak self] message in
            Task { @MainActor [weak self] in
                self?.statusText = message
            }
        }
    }

    func startScan() {
        services = []
        isScanning = true
        statusText = "正在通过 Bonjour (mDNS) 扫描局域网..."
        bridge.start()
    }

    func stopScan() {
        bridge.stop()
        isScanning = false
        if services.isEmpty {
            statusText = "未发现服务，请确认已开启本地网络权限"
        } else {
            statusText = "已发现 \(services.count) 个局域网服务"
        }
    }
}

private final class BonjourDelegateBridge: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private let serviceTypes = [
        "_antigravity._tcp.",
        "_multigravity._tcp.",
        "_mgy._tcp.",
        "_http._tcp.",
        "_https._tcp."
    ]

    private var browsers: [NetServiceBrowser] = []
    private var resolvingServices: [String: NetService] = [:]
    private var discoveredMap: [String: DiscoveredService] = [:]

    var onUpdate: (([DiscoveredService]) -> Void)?
    var onError: ((String) -> Void)?

    func start() {
        stop()
        discoveredMap.removeAll()
        for type in serviceTypes {
            let browser = NetServiceBrowser()
            browser.delegate = self
            browser.includesPeerToPeer = true
            browser.searchForServices(ofType: type, inDomain: "local.")
            browsers.append(browser)
        }
    }

    func stop() {
        for browser in browsers {
            browser.stop()
            browser.delegate = nil
        }
        browsers.removeAll()

        for service in resolvingServices.values {
            service.stop()
            service.delegate = nil
        }
        resolvingServices.removeAll()
    }

    private func serviceKey(_ service: NetService) -> String {
        "\(service.name)|\(service.type)|\(service.domain)"
    }

    private func publish() {
        let sorted = discoveredMap.values.sorted { lhs, rhs in
            if lhs.isAntigravityService != rhs.isAntigravityService {
                return lhs.isAntigravityService && !rhs.isAntigravityService
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        onUpdate?(sorted)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        let key = serviceKey(service)
        resolvingServices[key] = service
        service.delegate = self
        service.resolve(withTimeout: 5.0)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        let key = serviceKey(service)
        resolvingServices.removeValue(forKey: key)
        discoveredMap.removeValue(forKey: key)
        publish()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        onError?("Bonjour 扫描受限（错误：\(errorDict)），请检查 iOS「本地网络」权限")
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        let key = serviceKey(sender)
        let item = DiscoveredService(
            id: key,
            name: sender.name,
            type: sender.type,
            domain: sender.domain,
            hostName: sender.hostName,
            ipAddress: Self.extractIPAddress(from: sender.addresses),
            port: sender.port,
            txtMetadata: Self.parseTXTRecord(sender.txtRecordData())
        )
        discoveredMap[key] = item
        publish()
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        resolvingServices.removeValue(forKey: serviceKey(sender))
    }

    private static func extractIPAddress(from addresses: [Data]?) -> String? {
        guard let addresses else { return nil }
        var fallbackIPv6: String?

        for data in addresses {
            let resolved: (String, Int32)? = data.withUnsafeBytes { rawBuffer -> (String, Int32)? in
                guard let base = rawBuffer.baseAddress else { return nil }
                let family = Int32(base.assumingMemoryBound(to: sockaddr.self).pointee.sa_family)
                if family == AF_INET {
                    var addr = base.assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                    var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    if inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                        return (String(cString: buf), AF_INET)
                    }
                } else if family == AF_INET6 {
                    var addr = base.assumingMemoryBound(to: sockaddr_in6.self).pointee.sin6_addr
                    var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                    if inet_ntop(AF_INET6, &addr, &buf, socklen_t(INET6_ADDRSTRLEN)) != nil {
                        let str = String(cString: buf)
                        if !str.hasPrefix("fe80") {
                            return (str, AF_INET6)
                        }
                    }
                }
                return nil
            }

            if let (ip, family) = resolved {
                if family == AF_INET {
                    return ip
                } else if fallbackIPv6 == nil {
                    fallbackIPv6 = ip
                }
            }
        }
        return fallbackIPv6
    }

    private static func parseTXTRecord(_ data: Data?) -> [String: String] {
        guard let data else { return [:] }
        let dict = NetService.dictionary(fromTXTRecord: data)
        var out: [String: String] = [:]
        for (k, v) in dict {
            if let s = String(data: v, encoding: .utf8) {
                out[k] = s
            }
        }
        return out
    }
}
