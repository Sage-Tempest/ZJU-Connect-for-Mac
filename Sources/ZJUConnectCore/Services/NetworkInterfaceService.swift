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

public enum NetworkInterfaceService {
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
