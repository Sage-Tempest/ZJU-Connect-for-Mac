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
            let answerSection = defaultOutText.components(separatedBy: "Name:").dropFirst().joined(separator: "Name:")
            if answerSection.contains("Address: 10.") || answerSection.contains("Address:  10.") || answerSection.contains("10.10.") {
                result.isZjuNet = true
                result.isZjuDnsCorrect = true
            }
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

        // 2. Fallback check against ZJU campus DNS 10.10.0.21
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
            if !timedOut && zjuText.contains("Name:") {
                result.isZjuNet = true
            }
        }

        // 3. Detect Wi-Fi SSID (ZJUWLAN / ZJUWLAN-Secure)
        let ssid = await detectCurrentWiFiSSID()
        if let ssid, ssid.contains("ZJUWLAN") {
            if ssid.contains("ZJUWLAN-Secure") {
                result.isZjuWlanSecure = true
            } else {
                result.isZjuWlan = true
            }
            result.isZjuNet = true
        }

        // 4. Detect ZJU Wired LAN (Ethernet interface with 10.* IP and 10.* router)
        let ports = await NetworkInterfaceService.listHardwarePorts()
        let ipMap = NetworkInterfaceService.activeIPv4Map()
        let serviceMap = await mapDevicesToNetworkServices()

        for port in ports where port.isEthernet {
            guard let ip = ipMap[port.device], ip.hasPrefix("10.") else { continue }
            if let router = await getRouterForDevice(port.device), router.hasPrefix("10.") {
                result.isZjuLan = true
                result.zjuLanGateway = router
                result.zjuLanServiceName = serviceMap[port.device] ?? port.hardwarePort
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

    private static func detectCurrentWiFiSSID() async -> String? {
        if let ssid = CWWiFiClient.shared().interface()?.ssid(), !ssid.isEmpty {
            return ssid
        }

        // Fallback via ipconfig getsummary on Wi-Fi device
        let ports = await NetworkInterfaceService.listHardwarePorts()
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
        for line in netstat.stdout.components(separatedBy: .newlines) {
            let cols = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            if cols.count >= 4, cols[0] == "default", cols.last == bsdDevice, AppSettings.isValidIPv4(cols[1]) {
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
