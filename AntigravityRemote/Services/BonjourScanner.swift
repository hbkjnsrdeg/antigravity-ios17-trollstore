import Foundation
import Darwin

struct DiscoveredService: Identifiable, Equatable {
    let id: String
    let name: String
    let type: String
    let domain: String
    let hostName: String?
    let ipAddress: String?
    let port: Int
    let txtMetadata: [String: String]

    var isAntigravityService: Bool {
        type.lowercased().contains("antigravity") || name.lowercased().contains("antigravity")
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

final class BonjourScanner: NSObject, ObservableObject {
    @Published private(set) var services: [DiscoveredService] = []
    @Published private(set) var isScanning: Bool = false
    @Published private(set) var statusText: String = "点击扫描发现局域网服务"

    private let serviceTypes = [
        "_antigravity._tcp.",
        "_http._tcp.",
        "_https._tcp."
    ]

    private var browsers: [NetServiceBrowser] = []
    private var resolvingServices: [String: NetService] = [:]
    private var discoveredMap: [String: DiscoveredService] = [:]

    func startScan() {
        stopScan()
        discoveredMap.removeAll()
        services = []
        isScanning = true
        statusText = "正在通过 Bonjour (mDNS) 扫描局域网..."

        for type in serviceTypes {
            let browser = NetServiceBrowser()
            browser.delegate = self
            browser.includesPeerToPeer = true
            browser.searchForServices(ofType: type, inDomain: "local.")
            browsers.append(browser)
        }
    }

    func stopScan() {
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

        isScanning = false
        if services.isEmpty {
            statusText = "未发现服务，请确认已授予本地网络权限"
        } else {
            statusText = "已发现 \(services.count) 个局域网服务"
        }
    }

    private func serviceKey(_ service: NetService) -> String {
        "\(service.name)|\(service.type)|\(service.domain)"
    }

    private func publishSortedServices() {
        let sorted = discoveredMap.values.sorted { lhs, rhs in
            if lhs.isAntigravityService != rhs.isAntigravityService {
                return lhs.isAntigravityService && !rhs.isAntigravityService
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        DispatchQueue.main.async {
            self.services = sorted
            self.statusText = sorted.isEmpty
                ? "正在扫描局域网服务..."
                : "已发现 \(sorted.count) 个局域网服务"
        }
    }

    private static func extractIPAddress(from addresses: [Data]?) -> String? {
        guard let addresses = addresses else { return nil }
        var fallbackIPv6: String?

        for data in addresses {
            let ip: (String, Int32)? = data.withUnsafeBytes { rawBuffer -> (String, Int32)? in
                guard let base = rawBuffer.baseAddress else { return nil }
                let sockaddrPtr = base.assumingMemoryBound(to: sockaddr.self)
                let family = Int32(sockaddrPtr.pointee.sa_family)

                if family == AF_INET {
                    var addr = base.assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                    var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    if inet_ntop(AF_INET, &addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil {
                        return (String(cString: buffer), AF_INET)
                    }
                } else if family == AF_INET6 {
                    var addr = base.assumingMemoryBound(to: sockaddr_in6.self).pointee.sin6_addr
                    var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                    if inet_ntop(AF_INET6, &addr, &buffer, socklen_t(INET6_ADDRSTRLEN)) != nil {
                        let str = String(cString: buffer)
                        if !str.hasPrefix("fe80") {
                            return (str, AF_INET6)
                        }
                    }
                }
                return nil
            }

            if let (addrStr, family) = ip {
                if family == AF_INET {
                    return addrStr
                } else if fallbackIPv6 == nil {
                    fallbackIPv6 = addrStr
                }
            }
        }
        return fallbackIPv6
    }

    private static func parseTXTRecord(_ data: Data?) -> [String: String] {
        guard let data = data else { return [:] }
        let dict = NetService.dictionary(fromTXTRecord: data)
        var result: [String: String] = [:]
        for (key, valueData) in dict {
            if let str = String(data: valueData, encoding: .utf8) {
                result[key] = str
            }
        }
        return result
    }
}

extension BonjourScanner: NetServiceBrowserDelegate {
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
        publishSortedServices()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        DispatchQueue.main.async {
            self.statusText = "Bonjour 扫描受限（错误码：\(errorDict)），请检查本地网络权限"
        }
    }
}

extension BonjourScanner: NetServiceDelegate {
    func netServiceDidResolveAddress(_ sender: NetService) {
        let key = serviceKey(sender)
        let ip = Self.extractIPAddress(from: sender.addresses)
        let txt = Self.parseTXTRecord(sender.txtRecordData())

        let item = DiscoveredService(
            id: key,
            name: sender.name,
            type: sender.type,
            domain: sender.domain,
            hostName: sender.hostName,
            ipAddress: ip,
            port: sender.port,
            txtMetadata: txt
        )
        discoveredMap[key] = item
        publishSortedServices()
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        let key = serviceKey(sender)
        resolvingServices.removeValue(forKey: key)
    }
}
