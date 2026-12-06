import Foundation
import CoreWLAN
import Network

public enum ZjuWiFiKind: Equatable, Sendable {
    case none
    case zjuWlan
    case zjuWlanSecure
}

public enum NetworkDetectorService {
    public static func detect() async -> NetworkDetectResult {
        var result = NetworkDetectResult()

        // 1. Check default DNS against dns1.zju.edu.cn (also checks ZJU internal DNS)
        let defaultDnsOut = await ShellRunner.run(
            executablePath: "/usr/bin/nslookup",
            arguments: ["-timeout=2", "-retry=1", "dns1.zju.edu.cn"],
            timeoutSeconds: 4
        )
        let defaultOutText = defaultDnsOut.combined
        let defaultTimedOut = defaultOutText.localizedCaseInsensitiveContains("timed out")
            || defaultOutText.localizedCaseInsensitiveContains("no servers could be reached")
            || defaultDnsOut.exitCode == -2

        let defaultDnsServerFailed = defaultOutText.localizedCaseInsensitiveContains("SERVFAIL")
            || defaultOutText.localizedCaseInsensitiveContains("REFUSED")
        if !defaultTimedOut && !defaultDnsServerFailed && defaultOutText.contains("Address:") {
            // Verify answer section (after "Name:") actually resolves dns1.zju.edu.cn to ZJU internal 10.10.x.x
            // (rejects Fake-IP 198.18.x.x returned by local TUN DNS hijack).
            if nslookupHasZjuInternalAnswer(defaultOutText) {
                result.isDefaultDnsAvailable = true
                result.isZjuNet = true
                result.isZjuDnsCorrect = true
            } else if defaultOutText.contains("Name:") || defaultOutText.localizedCaseInsensitiveContains("NXDOMAIN") {
                result.isDefaultDnsAvailable = true
            }
        }

        // Check macOS mDNSResponder directly whenever default nslookup didn't confirm ZJU DNS
        // (covers scoped VPN / per-domain resolvers that /usr/bin/nslookup's /etc/resolv.conf reader misses).
        if !result.isZjuDnsCorrect {
            let scopedZjuDns = await ShellRunner.run(
                executablePath: "/usr/bin/dscacheutil",
                arguments: ["-q", "host", "-a", "name", "dns1.zju.edu.cn"],
                timeoutSeconds: 3
            )
            if scopedZjuDns.exitCode == 0 && scopedZjuDns.stdout.contains("ip_address: 10.10.") {
                result.isDefaultDnsAvailable = true
                result.isZjuNet = true
                result.isZjuDnsCorrect = true
            }
        }

        if !result.isDefaultDnsAvailable {
            // Off-campus DNS servers often drop/time out internal-only dns1.zju.edu.cn;
            // verify default DNS health against a public campus domain using macOS resolver.
            let publicDnsOut = await ShellRunner.run(
                executablePath: "/usr/bin/dscacheutil",
                arguments: ["-q", "host", "-a", "name", "www.zju.edu.cn"],
                timeoutSeconds: 3
            )
            if publicDnsOut.exitCode == 0 && publicDnsOut.stdout.contains("ip_address:") {
                result.isDefaultDnsAvailable = true
            }
        }

        // 2. Fallback check against ZJU campus DNS 10.10.0.21 (and physical interface DHCP DNS if TUN is active).
        // Require a genuine 10.10.x.x answer so third-party TUN Fake-IP (198.18.x.x) hijacks never cause false positives.
        if !result.isZjuNet {
            let zjuDnsOut = await ShellRunner.run(
                executablePath: "/usr/bin/nslookup",
                arguments: ["-timeout=2", "-retry=1", "dns1.zju.edu.cn", "10.10.0.21"],
                timeoutSeconds: 4
            )
            let zjuText = zjuDnsOut.combined
            let timedOut = zjuText.localizedCaseInsensitiveContains("timed out")
                || zjuText.localizedCaseInsensitiveContains("no servers could be reached")
                || zjuDnsOut.exitCode == -2
            if !timedOut && nslookupHasZjuInternalAnswer(zjuText) {
                result.isZjuNet = true
            }
        }

        if !result.isZjuNet, let bypass = await NetworkInterfaceService.detectUnderlayBypassIfNeeded(),
           bypass.localDNSServer != NetworkInterfaceService.fallbackPublicDNSServer,
           bypass.localDNSServer != "10.10.0.21" {
            let physicalDnsOut = await ShellRunner.run(
                executablePath: "/usr/bin/nslookup",
                arguments: ["-timeout=2", "-retry=1", "dns1.zju.edu.cn", bypass.localDNSServer],
                timeoutSeconds: 4
            )
            let physText = physicalDnsOut.combined
            let timedOut = physText.localizedCaseInsensitiveContains("timed out")
                || physText.localizedCaseInsensitiveContains("no servers could be reached")
                || physicalDnsOut.exitCode == -2
            if !timedOut && nslookupHasZjuInternalAnswer(physText) {
                result.isZjuNet = true
            }
        }

        // 3. Detect Wi-Fi (ZJUWLAN / ZJUWLAN-Secure) & fetch hardware ports once
        let ports = await NetworkInterfaceService.listHardwarePorts()
        let wifiKind = await detectZjuWiFiKind(ports: ports, isZjuNetDetected: result.isZjuNet)
        switch wifiKind {
        case .zjuWlan:
            result.isZjuWlan = true
            result.isZjuNet = true
        case .zjuWlanSecure:
            result.isZjuWlanSecure = true
            result.isZjuNet = true
        case .none:
            break
        }

        // 4. Detect ZJU Wired LAN (any active wired Ethernet / USB-C dock en* interface with 10.* IP and 10.* router).
        // On Apple Silicon macOS, USB-C hubs (e.g. Lenovo/Belkin/CalDigit) may appear in `-listnetworkserviceorder`
        // and `getifaddrs` even when omitted or branded generically in `-listallhardwareports`.
        let ipMap = NetworkInterfaceService.activeIPv4Map()
        let serviceMap = await mapDevicesToNetworkServices()

        var excludedDevices = Set<String>()
        for port in ports where port.isExcludedVirtualOrWireless {
            excludedDevices.insert(port.device)
        }
        for (device, svcName) in serviceMap {
            let lower = svcName.lowercased()
            if lower.contains("wi-fi") || lower.contains("wifi") || lower.contains("airport")
                || lower.contains("无线局域网") || lower.contains("bluetooth") || lower.contains("蓝牙")
                || lower.contains("thunderbolt bridge") || lower.contains("雷雳网桥")
                || lower.contains("iphone") || lower.contains("ipad") {
                excludedDevices.insert(device)
            }
        }

        // Prioritize known Ethernet ports first, then fall back to any other active non-excluded en* interface.
        var candidateDevices: [String] = []
        for port in ports where port.isEthernet {
            if !excludedDevices.contains(port.device) && !candidateDevices.contains(port.device) {
                candidateDevices.append(port.device)
            }
        }
        for device in ipMap.keys.sorted() where device.hasPrefix("en") {
            if !excludedDevices.contains(device) && !candidateDevices.contains(device) {
                candidateDevices.append(device)
            }
        }

        for device in candidateDevices {
            guard let ip = ipMap[device], ip.hasPrefix("10.") else { continue }
            if let router = await getRouterForDevice(device), router.hasPrefix("10.") {
                result.isZjuLan = true
                result.zjuLanGateway = router
                let fallbackPortName = ports.first(where: { $0.device == device })?.hardwarePort ?? device
                result.zjuLanServiceName = serviceMap[device] ?? fallbackPortName
                result.isZjuNet = true
                break
            }
        }

        // 5. Check internet reachability (ICMP to 223.5.5.5)
        result.isInternetAvailable = await ShellRunner.sendIcmpEcho(targetIP: "223.5.5.5", timeoutMs: 1200)

        // 6. Check system proxy status
        result.isProxyEnabled = SystemProxyService.isSystemProxyEnabled()

        return result
    }

    private static func detectZjuWiFiKind(ports: [HardwarePortInfo], isZjuNetDetected: Bool) async -> ZjuWiFiKind {
        let cwIface = CWWiFiClient.shared().interface()
        if let ssid = cwIface?.ssid(), !ssid.isEmpty {
            if ssid.contains("ZJUWLAN-Secure") { return .zjuWlanSecure }
            if ssid.contains("ZJUWLAN") { return .zjuWlan }
            return .none
        }

        // On macOS 14+, CoreWLAN and ipconfig redact SSID without Location Services permission.
        // Fall back to public, non-redacted Wi-Fi DHCP + CoreWLAN security classification:
        // - ZJUWLAN: 10.x IP & router + ZJU campus DNS (10.10.x.x) + Open Wi-Fi (CWSecurity.none)
        // - ZJUWLAN-Secure: 10.x IP & router + ZJU campus DNS (10.10.x.x) + 802.1X Enterprise
        // - Private dorm/lab routers (WPA2/WPA3 Personal or 192.168.x.x) remain `.none`.
        let wifiDevice = cwIface?.interfaceName ?? ports.first(where: { $0.isWiFi })?.device
        guard let wifiDevice, !wifiDevice.isEmpty else { return .none }
        if let cwIface, (!cwIface.powerOn() || !cwIface.serviceActive()) {
            return .none
        }

        let summary = await ShellRunner.run(
            executablePath: "/usr/sbin/ipconfig",
            arguments: ["getsummary", wifiDevice],
            timeoutSeconds: 2
        )
        let security = cwIface?.security() ?? .unknown
        return classifyZjuWiFiFromSummary(
            summary.stdout,
            security: security,
            isZjuNetDetected: isZjuNetDetected
        )
    }

    public static func classifyZjuWiFiFromSummary(
        _ summary: String,
        security: CWSecurity,
        isZjuNetDetected: Bool
    ) -> ZjuWiFiKind {
        var has10IPv4 = false
        var has10Router = false
        var hasZjuDns = false

        for rawLine in summary.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("SSID :") {
                let value = trimmed.replacingOccurrences(of: "SSID :", with: "").trimmingCharacters(in: .whitespaces)
                if !value.isEmpty && value != "<redacted>" {
                    if value.contains("ZJUWLAN-Secure") { return .zjuWlanSecure }
                    if value.contains("ZJUWLAN") { return .zjuWlan }
                    return .none
                }
            } else if trimmed.hasPrefix("yiaddr 10.") || trimmed.hasPrefix("yiaddr = 10.") || trimmed.hasPrefix("0 : 10.") {
                has10IPv4 = true
            } else if trimmed.hasPrefix("Router : 10.") || trimmed.hasPrefix("router (ip_mult): {10.") {
                has10Router = true
            } else if trimmed.hasPrefix("domain_name_server") && trimmed.contains("10.10.") {
                hasZjuDns = true
            }
        }

        guard has10IPv4 && has10Router && (hasZjuDns || isZjuNetDetected) else {
            return .none
        }

        if security == .none {
            return .zjuWlan
        }
        let enterpriseSecurities: [CWSecurity] = [
            .enterprise,
            .wpaEnterprise,
            .wpaEnterpriseMixed,
            .wpa2Enterprise,
            .wpa3Enterprise
        ]
        if enterpriseSecurities.contains(security) {
            return .zjuWlanSecure
        }
        return .none
    }

    private static func getRouterForDevice(_ bsdDevice: String) async -> String? {
        let dhcpRouter = await ShellRunner.run(
            executablePath: "/usr/sbin/ipconfig",
            arguments: ["getoption", bsdDevice, "router"],
            timeoutSeconds: 2
        )
        let trimmed = dhcpRouter.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if AppSettings.isValidIPv4(trimmed) {
            return trimmed
        }

        // Fallback: parse `netstat -rn -f inet` default route bound to this device
        let netstat = await ShellRunner.run(
            executablePath: "/usr/sbin/netstat",
            arguments: ["-rn", "-f", "inet"],
            timeoutSeconds: 2
        )
        return parseDefaultRouterFromNetstat(netstat.stdout, device: bsdDevice)
    }

    /// Checks whether an `nslookup` answer section (strictly after `Name:`) contains a real ZJU internal
    /// DNS IP (`10.10.x.x`, e.g., `10.10.0.21` for `dns1.zju.edu.cn`).
    /// This prevents TUN DNS hijacking / Fake-IP responses (`198.18.x.x`) from falsely triggering ZJU campus detection.
    public static func nslookupHasZjuInternalAnswer(_ output: String) -> Bool {
        let parts = output.components(separatedBy: "Name:")
        guard parts.count > 1 else { return false }
        let answerSection = parts.dropFirst().joined(separator: "Name:")

        for rawLine in answerSection.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("Address:") || trimmed.hasPrefix("Addresses:") else { continue }
            let valuePart = trimmed.drop(while: { $0 != ":" }).dropFirst()
            for token in valuePart.split(whereSeparator: { $0.isWhitespace || $0 == "," }) {
                let ip = token.split(separator: "#").first.map(String.init) ?? String(token)
                if AppSettings.isValidIPv4(ip), ip.hasPrefix("10.10.") {
                    return true
                }
            }
        }
        return false
    }

    /// Parses macOS `netstat -rn -f inet` output (`Destination Gateway Flags Netif [Expire]`).
    /// Uses `cols[3]` (Netif) rather than `cols.last` so rows with an optional `Expire` column still match.
    public static func parseDefaultRouterFromNetstat(_ output: String, device: String) -> String? {
        for line in output.components(separatedBy: .newlines) {
            let cols = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            if cols.count >= 4, cols[0] == "default", cols[3] == device, AppSettings.isValidIPv4(cols[1]) {
                return cols[1]
            }
        }
        return nil
    }

    public static func mapDevicesToNetworkServices() async -> [String: String] {
        let out = await ShellRunner.run(
            executablePath: "/usr/sbin/networksetup",
            arguments: ["-listnetworkserviceorder"]
        )
        return parseNetworkServiceOrder(out.stdout)
    }

    public static func parseNetworkServiceOrder(_ output: String) -> [String: String] {
        var mapping: [String: String] = [:]
        var lastServiceName: String?

        for line in output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("(Hardware Port:"), let deviceRange = trimmed.range(of: "Device: ") {
                let rest = trimmed[deviceRange.upperBound...]
                let device = rest.prefix(while: { $0 != ")" && $0 != "," }).trimmingCharacters(in: .whitespaces)
                if let svc = lastServiceName, !device.isEmpty {
                    mapping[device] = svc
                }
            } else if trimmed.hasPrefix("("), let closeIdx = trimmed.firstIndex(of: ")") {
                let afterParen = trimmed[trimmed.index(after: closeIdx)...].trimmingCharacters(in: .whitespaces)
                if !afterParen.isEmpty {
                    lastServiceName = afterParen
                }
            }
        }
        return mapping
    }
}

/// Lightweight event-driven macOS `NWPathMonitor` wrapper (zero polling, zero idle CPU).
/// Emits `onChange` only when the active network path fingerprint actually changes (cable plug/unplug,
/// Wi-Fi switch, VPN/TUN route transition, or gateway update).
public final class NetworkPathWatcher: @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "com.zjuconnect.mac.network-path-watcher", qos: .utility)
    private var monitor: NWPathMonitor?
    private var lastFingerprint: String?

    public init() {}

    public func start(onChange: @escaping @Sendable () -> Void) {
        stop()
        let newMonitor = NWPathMonitor()
        newMonitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let ifaces = path.availableInterfaces
                .map { "\($0.name):\($0.type)" }
                .sorted()
                .joined(separator: ",")
            let gateways = path.gateways
                .map { "\($0)" }
                .sorted()
                .joined(separator: ",")
            let fingerprint = "\(path.status)|\(ifaces)|\(gateways)|dns=\(path.supportsDNS)"

            let shouldNotify: Bool = self.lock.withLock {
                if self.lastFingerprint == nil {
                    // Record initial snapshot without firing redundant startup trigger
                    self.lastFingerprint = fingerprint
                    return false
                }
                guard self.lastFingerprint != fingerprint else { return false }
                self.lastFingerprint = fingerprint
                return true
            }
            if shouldNotify {
                onChange()
            }
        }
        lock.withLock {
            self.monitor = newMonitor
            self.lastFingerprint = nil
        }
        newMonitor.start(queue: queue)
    }

    public func stop() {
        let old: NWPathMonitor? = lock.withLock {
            let m = self.monitor
            self.monitor = nil
            self.lastFingerprint = nil
            return m
        }
        old?.cancel()
    }

    deinit {
        stop()
    }
}
