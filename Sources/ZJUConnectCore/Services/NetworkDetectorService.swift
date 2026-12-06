import Foundation
import CoreWLAN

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

        if !defaultTimedOut && defaultOutText.contains("Address:") {
            result.isDefaultDnsAvailable = true
            // Check answer section (after "Name:") for 10.x.x.x
            if nslookupAnswerContainsCampusIP(defaultOutText) {
                result.isZjuNet = true
                result.isZjuDnsCorrect = true
            }
        } else {
            // Check macOS mDNSResponder directly (covers scoped VPN / per-domain resolvers
            // that /usr/bin/nslookup's /etc/resolv.conf reader misses).
            let scopedZjuDns = await ShellRunner.run(
                executablePath: "/usr/bin/dscacheutil",
                arguments: ["-q", "host", "-a", "name", "dns1.zju.edu.cn"],
                timeoutSeconds: 3
            )
            if scopedZjuDns.exitCode == 0 && scopedZjuDns.stdout.contains("ip_address: 10.") {
                result.isDefaultDnsAvailable = true
                result.isZjuNet = true
                result.isZjuDnsCorrect = true
            } else {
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
        }

        // 2. Fallback check against ZJU campus DNS 10.10.0.21 (and physical interface DHCP DNS if TUN is active).
        // Require a genuine 10.x.x.x answer so third-party TUN Fake-IP (198.18.x.x) hijacks never cause false positives.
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
            if !timedOut && nslookupAnswerContainsCampusIP(zjuText) {
                result.isZjuNet = true
            }
        }

        if !result.isZjuNet, let bypass = await NetworkInterfaceService.detectUnderlayBypassIfNeeded(),
           bypass.localDNSServer != NetworkInterfaceService.fallbackPublicDNSServer {
            let physicalDnsOut = await ShellRunner.run(
                executablePath: "/usr/bin/nslookup",
                arguments: ["-timeout=2", "-retry=1", "dns1.zju.edu.cn", bypass.localDNSServer],
                timeoutSeconds: 4
            )
            let physText = physicalDnsOut.combined
            let timedOut = physText.localizedCaseInsensitiveContains("timed out")
                || physText.localizedCaseInsensitiveContains("no servers could be reached")
                || physicalDnsOut.exitCode == -2
            if !timedOut && nslookupAnswerContainsCampusIP(physText) {
                result.isZjuNet = true
            }
        }

        // 3. Detect Wi-Fi SSID (ZJUWLAN / ZJUWLAN-Secure)
        // 3. Detect Wi-Fi SSID (ZJUWLAN / ZJUWLAN-Secure) & fetch hardware ports once
        let ports = await NetworkInterfaceService.listHardwarePorts()
        let ssid = await detectCurrentWiFiSSID(ports: ports)
        if let ssid, ssid.contains("ZJUWLAN") {
            if ssid.contains("ZJUWLAN-Secure") {
                result.isZjuWlanSecure = true
            } else {
                result.isZjuWlan = true
            }
            result.isZjuNet = true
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

    /// Verifies that an `nslookup` answer section (after `Name:`) resolves to a genuine
    /// ZJU campus `10.x.x.x` address rather than a third-party TUN Fake-IP (`198.18.x.x`).
    public static func nslookupAnswerContainsCampusIP(_ output: String) -> Bool {
        let answerSection = output.components(separatedBy: "Name:").dropFirst().joined(separator: "Name:")
        guard !answerSection.isEmpty else { return false }
        return answerSection.contains("Address: 10.")
            || answerSection.contains("Address:  10.")
            || answerSection.contains("10.10.")
    }

    private static func detectCurrentWiFiSSID(ports: [HardwarePortInfo]) async -> String? {
        if let ssid = CWWiFiClient.shared().interface()?.ssid(), !ssid.isEmpty {
            return ssid
        }

        // Fallback via ipconfig getsummary on Wi-Fi device
        if let wifiPort = ports.first(where: { $0.isWiFi }) {
            let summary = await ShellRunner.run(
                executablePath: "/usr/sbin/ipconfig",
                arguments: ["getsummary", wifiPort.device],
                timeoutSeconds: 2
            )
            for line in summary.stdout.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("SSID :") {
                    let value = trimmed.replacingOccurrences(of: "SSID :", with: "").trimmingCharacters(in: .whitespaces)
                    if !value.isEmpty && value != "<redacted>" {
                        return value
                    }
                }
            }
        }
        return nil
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
        var mapping: [String: String] = [:]
        var lastServiceName: String?

        for line in out.stdout.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("("), let closeIdx = trimmed.firstIndex(of: ")") {
                let afterParen = trimmed[trimmed.index(after: closeIdx)...].trimmingCharacters(in: .whitespaces)
                if !afterParen.hasPrefix("Hardware Port:") && !afterParen.isEmpty {
                    lastServiceName = afterParen
                } else if let deviceRange = trimmed.range(of: "Device: ") {
                    let rest = trimmed[deviceRange.upperBound...]
                    let device = rest.prefix(while: { $0 != ")" && $0 != "," }).trimmingCharacters(in: .whitespaces)
                    if let svc = lastServiceName, !device.isEmpty {
                        mapping[device] = svc
                    }
                }
            }
        }
        return mapping
    }
}
