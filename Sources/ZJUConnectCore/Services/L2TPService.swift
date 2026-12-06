import Foundation

public struct StaticRouteEntry: Equatable, Sendable {
    public let network: String
    public let netmask: String
    public let cidr: String

    public init(network: String, netmask: String, cidr: String) {
        self.network = network
        self.netmask = netmask
        self.cidr = cidr
    }
}

public enum L2TPConnectionState: String, Sendable {
    case connected = "Connected"
    case connecting = "Connecting"
    case disconnected = "Disconnected"
    case disconnecting = "Disconnecting"
    case unknown = "Unknown"
}

public enum L2TPService {
    /// Exact 11 ZJU campus static routes matching ZJU-Connect-for-Windows.
    public static let zjuStaticRoutes: [StaticRouteEntry] = [
        StaticRouteEntry(network: "10.0.0.0", netmask: "255.0.0.0", cidr: "10.0.0.0/8"),
        StaticRouteEntry(network: "210.32.0.0", netmask: "255.255.240.0", cidr: "210.32.0.0/20"),
        StaticRouteEntry(network: "222.205.0.0", netmask: "255.255.128.0", cidr: "222.205.0.0/17"),
        StaticRouteEntry(network: "210.32.128.0", netmask: "255.255.224.0", cidr: "210.32.128.0/19"),
        StaticRouteEntry(network: "210.32.160.0", netmask: "255.255.248.0", cidr: "210.32.160.0/21"),
        StaticRouteEntry(network: "210.32.168.0", netmask: "255.255.252.0", cidr: "210.32.168.0/22"),
        StaticRouteEntry(network: "210.32.172.0", netmask: "255.255.254.0", cidr: "210.32.172.0/23"),
        StaticRouteEntry(network: "210.32.174.0", netmask: "255.255.255.0", cidr: "210.32.174.0/24"),
        StaticRouteEntry(network: "210.32.176.0", netmask: "255.255.240.0", cidr: "210.32.176.0/20"),
        StaticRouteEntry(network: "58.196.192.0", netmask: "255.255.224.0", cidr: "58.196.192.0/19"),
        StaticRouteEntry(network: "58.196.224.0", netmask: "255.255.240.0", cidr: "58.196.224.0/20")
    ]

    public static func listConfiguredVPNServices() async -> [String] {
        let output = await ShellRunner.run(executablePath: "/usr/sbin/scutil", arguments: ["--nc", "list"])
        return parseServiceNames(from: output.stdout)
    }

    public static func parseServiceNames(from scutilListOutput: String) -> [String] {
        var names: [String] = []
        // Format: * (Disconnected)      UUID VPN (PPP:L2TP) "ZJUVPN"        [PPP:L2TP]
        for line in scutilListOutput.components(separatedBy: .newlines) {
            guard let firstQuote = line.firstIndex(of: "\"") else { continue }
            let rest = line[line.index(after: firstQuote)...]
            guard let secondQuote = rest.firstIndex(of: "\"") else { continue }
            let name = String(rest[..<secondQuote])
            if !name.isEmpty {
                names.append(name)
            }
        }
        return names
    }

    public static func hasPPPNoIPSecOptions() -> Bool {
        guard let content = try? String(contentsOfFile: "/etc/ppp/options", encoding: .utf8) else {
            return false
        }
        return parsePPPNoIPSecOptions(content)
    }

    public static func parsePPPNoIPSecOptions(_ content: String) -> Bool {
        var hasPlugin = false
        var hasNoIPSec = false
        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line == "plugin L2TP.ppp" { hasPlugin = true }
            if line == "l2tpnoipsec" { hasNoIPSec = true }
        }
        return hasPlugin && hasNoIPSec
    }

    /// Configures `/etc/ppp/options` with `plugin L2TP.ppp` and `l2tpnoipsec`
    /// required by ZJU's unencrypted wired L2TP server (`lns.zju.edu.cn`).
    public static func configurePPPNoIPSecOptions() async -> CommandOutput {
        let script = """
        mkdir -p /etc/ppp
        touch /etc/ppp/options
        grep -qxF 'plugin L2TP.ppp' /etc/ppp/options || echo 'plugin L2TP.ppp' >> /etc/ppp/options
        grep -qxF 'l2tpnoipsec' /etc/ppp/options || echo 'l2tpnoipsec' >> /etc/ppp/options
        chmod 644 /etc/ppp/options
        """
        return await ShellRunner.runPrivilegedShellScript(
            script,
            prompt: "ZJU Connect for Mac 需要管理员权限以写入 /etc/ppp/options（启用无 IPsec 的浙大有线网 L2TP 拨号）。"
        )
    }

    /// Generates an Apple Configuration Profile (`.mobileconfig`) that creates the macOS L2TP VPN service.
    public static func generateL2TPMobileConfig(vpnName: String, username: String) throws -> URL {
        let payloadUUID = UUID().uuidString.uppercased()
        let vpnUUID = UUID().uuidString.uppercased()
        let escapedName = xmlEscape(vpnName)
        let escapedUser = xmlEscape(username)
        let idSuffix = vpnName.lowercased().map { ($0.isASCII && ($0.isLetter || $0.isNumber)) ? String($0) : "-" }.joined()
        let stableSuffix = idSuffix.isEmpty ? "zjuvpn" : idSuffix

        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>PayloadContent</key>
            <array>
                <dict>
                    <key>IPv4</key>
                    <dict>
                        <key>OverridePrimary</key>
                        <integer>1</integer>
                    </dict>
                    <key>PPP</key>
                    <dict>
                        <key>AuthName</key>
                        <string>\(escapedUser)</string>
                        <key>CommRemoteAddress</key>
                        <string>lns.zju.edu.cn</string>
                        <key>CCPMPPE40Enabled</key>
                        <integer>0</integer>
                        <key>CCPMPPE128Enabled</key>
                        <integer>0</integer>
                    </dict>
                    <key>IPSec</key>
                    <dict>
                        <key>AuthenticationMethod</key>
                        <string>SharedSecret</string>
                        <key>SharedSecret</key>
                        <data></data>
                    </dict>
                    <key>PayloadDescription</key>
                    <string>浙江大学有线网 L2TP VPN 配置 (lns.zju.edu.cn)</string>
                    <key>PayloadDisplayName</key>
                    <string>\(escapedName)</string>
                    <key>PayloadIdentifier</key>
                    <string>com.zjuconnect.mac.vpn.\(stableSuffix)</string>
                    <key>PayloadType</key>
                    <string>com.apple.vpn.managed</string>
                    <key>PayloadUUID</key>
                    <string>\(vpnUUID)</string>
                    <key>PayloadVersion</key>
                    <integer>1</integer>
                    <key>UserDefinedName</key>
                    <string>\(escapedName)</string>
                    <key>VPNType</key>
                    <string>L2TP</string>
                </dict>
            </array>
            <key>PayloadDescription</key>
            <string>自动为 macOS 创建浙大有线网 L2TP VPN 服务</string>
            <key>PayloadDisplayName</key>
            <string>ZJU L2TP VPN (\(escapedName))</string>
            <key>PayloadIdentifier</key>
            <string>com.zjuconnect.mac.profile.\(stableSuffix)</string>
            <key>PayloadRemovalDisallowed</key>
            <false/>
            <key>PayloadType</key>
            <string>Configuration</string>
            <key>PayloadUUID</key>
            <string>\(payloadUUID)</string>
            <key>PayloadVersion</key>
            <integer>1</integer>
        </dict>
        </plist>
        """

        let safeFileName = vpnName.replacingOccurrences(of: "/", with: "_")
        let profileURL = BinaryLocator.appSupportDirectory.appendingPathComponent("\(safeFileName).mobileconfig")
        try xml.write(to: profileURL, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: profileURL.path)
        return profileURL
    }

    public static func connectionState(vpnName: String) async -> L2TPConnectionState {
        let out = await ShellRunner.run(executablePath: "/usr/sbin/scutil", arguments: ["--nc", "status", vpnName])
        let firstLine = out.stdout.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch firstLine {
        case "Connected": return .connected
        case "Connecting": return .connecting
        case "Disconnected": return .disconnected
        case "Disconnecting": return .disconnecting
        default: return .unknown
        }
    }

    public static func connect(vpnName: String, username: String, password: String) async -> (Bool, String) {
        let existing = await listConfiguredVPNServices()
        if !existing.contains(vpnName) {
            return (
                false,
                "未在系统中找到名称为「\(vpnName)」的 L2TP VPN 配置。\n请先点击主界面的「创建 VPN」（或顶部菜单「高级 → 创建 L2TP VPN」）导入描述文件，或在「系统设置 → VPN」中创建对应名称的 L2TP VPN。"
            )
        }

        let startOut = await ShellRunner.run(
            executablePath: "/usr/sbin/scutil",
            arguments: ["--nc", "start", vpnName, "--user", username, "--password", password],
            timeoutSeconds: 10
        )

        if startOut.exitCode != 0 && !startOut.stderr.isEmpty {
            return (false, startOut.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        // Poll connection state up to 15 seconds.
        // Note: `scutil --nc start` is asynchronous on macOS; `status` may briefly stay
        // `Disconnected` for 1-2s before transitioning to `Connecting`, so wait for either
        // `Connecting` or a 3s grace period before treating `Disconnected` as a dial failure.
        var sawConnecting = false
        for attempt in 0..<30 {
            try? await Task.sleep(for: .milliseconds(500))
            let state = await connectionState(vpnName: vpnName)
            if state == .connected {
                return (true, "连接成功！")
            }
            if state == .connecting {
                sawConnecting = true
                continue
            }
            if state == .disconnected && (sawConnecting || attempt >= 6) {
                let hint = hasPPPNoIPSecOptions()
                    ? "L2TP 连接未能建立，请检查网络账号密码是否正确，以及当前是否处于浙大校园有线网环境。"
                    : "L2TP 连接未能建立，且未检测到 /etc/ppp/options 中的 l2tpnoipsec 配置。\n请点击主界面的「创建 VPN」（或顶部菜单「高级 → 创建 L2TP VPN」）自动写入配置后重试。"
                return (false, hint)
            }
        }

        return (false, "连接 L2TP 超时，请检查有线网连接、DNS 设置以及 /etc/ppp/options 配置。")
    }

    public static func disconnect(vpnName: String) async -> (Bool, String) {
        let out = await ShellRunner.run(
            executablePath: "/usr/sbin/scutil",
            arguments: ["--nc", "stop", vpnName],
            timeoutSeconds: 10
        )
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(300))
            if await connectionState(vpnName: vpnName) == .disconnected {
                return (true, "断开成功！")
            }
        }
        let err = out.combined.trimmingCharacters(in: .whitespacesAndNewlines)
        return (out.exitCode == 0, err.isEmpty ? "已发送断开指令" : err)
    }

    /// Sets the 11 ZJU campus static routes both immediately in the kernel routing table
    /// and persistently on the detected Ethernet service via `networksetup -setadditionalroutes`.
    public static func setStaticRoutes(gateway: String, ethernetServiceName: String?) async -> CommandOutput {
        guard AppSettings.isValidIPv4(gateway) else {
            return CommandOutput(exitCode: -1, stdout: "", stderr: "无效的网关地址：\(gateway)")
        }

        var commands: [String] = []
        for entry in zjuStaticRoutes {
            commands.append("{ /sbin/route -n delete -net \(entry.cidr) >/dev/null 2>&1 || true; }")
            commands.append("/sbin/route -n add -net \(entry.cidr) \(gateway)")
        }

        if let service = ethernetServiceName, !service.isEmpty {
            let routeTriples = zjuStaticRoutes.map { "\($0.network) \($0.netmask) \(gateway)" }.joined(separator: " ")
            commands.append("/usr/sbin/networksetup -setadditionalroutes \(ShellRunner.shellQuote(service)) \(routeTriples)")
        }

        let script = commands.joined(separator: " && ")
        return await ShellRunner.runPrivilegedShellScript(
            script,
            prompt: "ZJU Connect for Mac 需要管理员权限以添加浙大校园网静态路由（网关：\(gateway)）。"
        )
    }

    public static func deleteStaticRoutes(ethernetServiceName: String?) async -> CommandOutput {
        var commands: [String] = []
        for entry in zjuStaticRoutes {
            commands.append("/sbin/route -n delete -net \(entry.cidr) >/dev/null 2>&1 || true")
        }

        if let service = ethernetServiceName, !service.isEmpty {
            commands.append("/usr/sbin/networksetup -setadditionalroutes \(ShellRunner.shellQuote(service)) || true")
        } else {
            // Inspect every active network service (regardless of dock/adapter brand name) and only clear
            // additional routes on services that actually contain ZJU campus routes, preserving unrelated routes.
            let services = await SystemProxyService.activeNetworkServices()
            for svc in services {
                let existing = await ShellRunner.run(
                    executablePath: "/usr/sbin/networksetup",
                    arguments: ["-getadditionalroutes", svc],
                    timeoutSeconds: 3
                )
                if existing.stdout.contains("210.32.0.0") || existing.stdout.contains("222.205.0.0") {
                    commands.append("/usr/sbin/networksetup -setadditionalroutes \(ShellRunner.shellQuote(svc)) || true")
                }
            }
        }

        let script = commands.joined(separator: "; ")
        return await ShellRunner.runPrivilegedShellScript(
            script,
            prompt: "ZJU Connect for Mac 需要管理员权限以删除浙大校园网静态路由。"
        )
    }

    /// Reads `net.link.generic.system.hwcksum_rx` without elevated privileges.
    public static func isRxHardwareChecksumEnabled() async -> Bool {
        let out = await ShellRunner.run(
            executablePath: "/usr/sbin/sysctl",
            arguments: ["-n", "net.link.generic.system.hwcksum_rx"],
            timeoutSeconds: 2
        )
        return out.exitCode == 0 && out.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
    }

    /// Detects the macOS USB-C Ethernet + L2TP RX hardware checksum offload bug without modifying any system setting:
    /// returns `true` ONLY when `hwcksum_rx == 1`, ICMP over `ppp0` succeeds, and direct TCP handshakes fail.
    public static func detectRxChecksumBugAfterConnect() async -> Bool {
        guard await isRxHardwareChecksumEnabled() else { return false }
        let icmpOK = await ShellRunner.sendIcmpEcho(targetIP: "223.5.5.5", timeoutMs: 1200)
        guard icmpOK else { return false }

        let tcpOK: Bool = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                if UpstreamProxyRelay.probeTCPSync(host: "223.5.5.5", port: 80, timeoutMs: 1800) {
                    continuation.resume(returning: true)
                    return
                }
                let fallback = UpstreamProxyRelay.probeTCPSync(host: "223.5.5.5", port: 443, timeoutMs: 1800)
                continuation.resume(returning: fallback)
            }
        }
        return !tcpOK
    }

    /// Temporarily disables RX hardware checksum offloading (`hwcksum_rx=0`; automatically resets on reboot).
    public static func disableRxHardwareChecksum() async -> CommandOutput {
        await ShellRunner.runPrivilegedShellScript(
            "/usr/sbin/sysctl -w net.link.generic.system.hwcksum_rx=0",
            prompt: "ZJU Connect for Mac 需要管理员权限以临时关闭 RX 硬件校验和卸载，修复当前有线网卡在 L2TP 下网页无法打开的问题（重启后自动恢复）。"
        )
    }

    private static func xmlEscape(_ str: String) -> String {
        str
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
