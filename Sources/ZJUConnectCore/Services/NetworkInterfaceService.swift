import Foundation
import Darwin

public struct HardwarePortInfo: Sendable {
    public let hardwarePort: String
    public let device: String
    public let ethernetAddress: String

    public var isWiFi: Bool {
        let lower = hardwarePort.lowercased()
        return lower.contains("wi-fi")
            || lower.contains("airport")
            || lower.contains("wifi")
            || lower.contains("无线局域网")
    }

    public var isExcludedVirtualOrWireless: Bool {
        let lower = hardwarePort.lowercased()
        return isWiFi
            || lower.contains("bluetooth")
            || lower.contains("蓝牙")
            || lower.contains("thunderbolt bridge")
            || lower.contains("雷雳网桥")
            || lower.contains("iphone")
            || lower.contains("ipad")
    }

    public var isEthernet: Bool {
        if isExcludedVirtualOrWireless { return false }
        let lower = hardwarePort.lowercased()
        return lower.contains("ethernet")
            || lower.contains("lan")
            || lower.contains("usb")
            || lower.contains("dock")
            || lower.contains("hub")
            || lower.contains("gbe")
            || lower.contains("realtek")
            || lower.contains("belkin")
            || lower.contains("caldigit")
            || lower.contains("以太网")
            || lower.contains("ax88")
            || lower.contains("rtl")
    }
}

public struct UnderlayBypassConfig: Equatable, Sendable {
    public let detectedTunInterface: String
    public let detectedTunUsesFakeIPRange: Bool
    public let bindInterface: String
    public let localDNSServer: String

    public init(
        detectedTunInterface: String,
        detectedTunUsesFakeIPRange: Bool,
        bindInterface: String,
        localDNSServer: String
    ) {
        self.detectedTunInterface = detectedTunInterface
        self.detectedTunUsesFakeIPRange = detectedTunUsesFakeIPRange
        self.bindInterface = bindInterface
        self.localDNSServer = localDNSServer
    }
}

public enum NetworkInterfaceService {
    public static let fallbackPublicDNSServer = "223.5.5.5"

    public static func isVirtualOrTunnelInterface(_ name: String) -> Bool {
        let prefixes = [
            "utun", "tun", "tap", "lo", "ppp", "ipsec",
            "gif", "stf", "awdl", "llw", "anpi", "bridge",
            "ap", "nan", "feth", "vmenet"
        ]
        return prefixes.contains { name.hasPrefix($0) }
    }

    public static func isFakeIPv4(_ ip: String) -> Bool {
        ip.hasPrefix("198.18.") || ip.hasPrefix("198.19.")
    }

    /// Detects whether a third-party TUN virtual interface (e.g. Clash/Mihomo/Surge/Sing-box TUN)
    /// is actively hijacking system IPv4 routes or holding a Fake-IP (198.18.0.0/15) address.
    public static func detectActiveThirdPartyTun(
        netstatOutput: String,
        ipv4Map: [String: String]
    ) -> (interface: String, usesFakeIPRange: Bool)? {
        let hijackDestinations: Set<String> = [
            "default", "0/1", "0.0.0.0/1",
            "1", "1/8", "2/7", "4/6", "8/5",
            "16/4", "32/3", "64/2",
            "128/1", "128.0/1", "128.0.0.0/1",
            "198.18", "198.18/15", "198.18/16", "198.18.0/16"
        ]

        // Prefer routes actively hijacking traffic through a utun*/tun* interface.
        for line in netstatOutput.components(separatedBy: .newlines) {
            let cols = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard cols.count >= 4 else { continue }
            let destination = cols[0]
            let gateway = cols[1]
            let netif = cols[3]
            guard netif.hasPrefix("utun") || netif.hasPrefix("tun") else { continue }
            guard hijackDestinations.contains(destination) else { continue }
            let usesFakeIP = isFakeIPv4(gateway)
                || destination.hasPrefix("198.18")
                || (ipv4Map[netif].map(isFakeIPv4) ?? false)
            return (netif, usesFakeIP)
        }

        // Fallback: any active utun*/tun* holding a 198.18.0.0/15 Fake-IP address.
        for (iface, ip) in ipv4Map.sorted(by: { $0.key < $1.key }) {
            if (iface.hasPrefix("utun") || iface.hasPrefix("tun")) && isFakeIPv4(ip) {
                return (iface, true)
            }
        }

        return nil
    }

    /// Resolves the active physical default-route interface (e.g. `en0`) from `netstat -rn -f inet`,
    /// ignoring TUN / loopback / virtual interfaces.
    public static func detectPhysicalDefaultInterface(
        netstatOutput: String,
        ipv4Map: [String: String]
    ) -> String? {
        var fallbackDefault: String?
        for line in netstatOutput.components(separatedBy: .newlines) {
            let cols = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard cols.count >= 4, cols[0] == "default" else { continue }
            let gateway = cols[1]
            let netif = cols[3]
            guard !isVirtualOrTunnelInterface(netif) else { continue }
            if ipv4Map[netif] != nil {
                return netif
            }
            if fallbackDefault == nil && AppSettings.isValidIPv4(gateway) {
                fallbackDefault = netif
            }
        }
        if let fallbackDefault {
            return fallbackDefault
        }
        return ipv4Map.keys.sorted().first(where: { $0.hasPrefix("en") })
    }

    /// Parses the first routable, non-loopback, non-Fake-IP IPv4 DNS server from `ipconfig` output.
    public static func parseFirstUsableDNS(from output: String) -> String? {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",{}();"))
        for token in output.components(separatedBy: separators) {
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard AppSettings.isValidIPv4(trimmed) else { continue }
            if trimmed == "0.0.0.0"
                || trimmed.hasPrefix("127.")
                || trimmed.hasPrefix("169.254.")
                || isFakeIPv4(trimmed) {
                continue
            }
            return trimmed
        }
        return nil
    }

    public static func detectPhysicalDNSServer(for device: String) async -> String {
        let dnsOpt = await ShellRunner.run(
            executablePath: "/usr/sbin/ipconfig",
            arguments: ["getoption", device, "domain_name_server"],
            timeoutSeconds: 2
        )
        if let dns = parseFirstUsableDNS(from: dnsOpt.stdout) {
            return dns
        }

        let packetOut = await ShellRunner.run(
            executablePath: "/usr/sbin/ipconfig",
            arguments: ["getpacket", device],
            timeoutSeconds: 2
        )
        for line in packetOut.stdout.components(separatedBy: .newlines) {
            if line.contains("domain_name_server"), let dns = parseFirstUsableDNS(from: line) {
                return dns
            }
        }

        return fallbackPublicDNSServer
    }

    /// If a third-party TUN interface is currently hijacking routes/DNS (e.g. Clash TUN mode),
    /// returns the physical underlay interface and its real DHCP DNS so `zju-connect` can bind
    /// directly via `IP_BOUND_IF` and resolve the VPN gateway without hitting Fake-IP / TUN loops.
    public static func detectUnderlayBypassIfNeeded() async -> UnderlayBypassConfig? {
        let netstat = await ShellRunner.run(
            executablePath: "/usr/sbin/netstat",
            arguments: ["-rn", "-f", "inet"],
            timeoutSeconds: 2
        )
        let ipMap = activeIPv4Map()
        guard let tun = detectActiveThirdPartyTun(netstatOutput: netstat.stdout, ipv4Map: ipMap) else {
            return nil
        }

        var physicalInterface = detectPhysicalDefaultInterface(netstatOutput: netstat.stdout, ipv4Map: ipMap)
        if physicalInterface == nil {
            physicalInterface = await listSelectableInterfaces().first?.bsdName
        }
        guard let bindIf = physicalInterface, !bindIf.isEmpty else {
            return nil
        }

        let dns = await detectPhysicalDNSServer(for: bindIf)
        return UnderlayBypassConfig(
            detectedTunInterface: tun.interface,
            detectedTunUsesFakeIPRange: tun.usesFakeIPRange,
            bindInterface: bindIf,
            localDNSServer: dns
        )
    }

    public static func listHardwarePorts() async -> [HardwarePortInfo] {
        let result = await ShellRunner.run(
            executablePath: "/usr/sbin/networksetup",
            arguments: ["-listallhardwareports"]
        )
        var ports: [HardwarePortInfo] = []
        var currentPort = ""
        var currentDevice = ""
        var currentMac = ""

        for rawLine in result.stdout.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Hardware Port:") {
                if !currentPort.isEmpty && !currentDevice.isEmpty {
                    ports.append(HardwarePortInfo(hardwarePort: currentPort, device: currentDevice, ethernetAddress: currentMac))
                }
                currentPort = line.replacingOccurrences(of: "Hardware Port:", with: "").trimmingCharacters(in: .whitespaces)
                currentDevice = ""
                currentMac = ""
            } else if line.hasPrefix("Device:") {
                currentDevice = line.replacingOccurrences(of: "Device:", with: "").trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("Ethernet Address:") {
                currentMac = line.replacingOccurrences(of: "Ethernet Address:", with: "").trimmingCharacters(in: .whitespaces)
            }
        }

        if !currentPort.isEmpty && !currentDevice.isEmpty {
            ports.append(HardwarePortInfo(hardwarePort: currentPort, device: currentDevice, ethernetAddress: currentMac))
        }

        return ports
    }

    public static func activeIPv4Map() -> [String: String] {
        var map: [String: String] = [:]
        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let firstAddr = ifaddrPointer else {
            return map
        }
        defer { freeifaddrs(ifaddrPointer) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUpAndRunning = (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING)
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if isUpAndRunning && !isLoopback,
               let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: current.pointee.ifa_name)
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(
                    addr,
                    socklen_t(addr.pointee.sa_len),
                    &hostname,
                    socklen_t(hostname.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                ) == 0 {
                    let ip = String(decoding: hostname.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                    if !ip.hasPrefix("169.254.") {
                        map[name] = ip
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return map
    }

    public static func listSelectableInterfaces() async -> [NetworkInterfaceItem] {
        let ports = await listHardwarePorts()
        let ipMap = activeIPv4Map()
        var items: [NetworkInterfaceItem] = []

        for port in ports {
            guard port.isWiFi || port.isEthernet else { continue }
            guard let ip = ipMap[port.device], !ip.isEmpty else { continue }
            items.append(NetworkInterfaceItem(displayName: port.hardwarePort, bsdName: port.device, ipv4Address: ip))
        }

        // Also include any active en* interface that wasn't matched by hardware port keyword heuristics
        let seenDevices = Set(items.map(\.bsdName))
        for (device, ip) in ipMap.sorted(by: { $0.key < $1.key }) {
            guard device.hasPrefix("en"), !seenDevices.contains(device) else { continue }
            let portName = ports.first(where: { $0.device == device })?.hardwarePort ?? device
            items.append(NetworkInterfaceItem(displayName: portName, bsdName: device, ipv4Address: ip))
        }

        return items
    }
}
