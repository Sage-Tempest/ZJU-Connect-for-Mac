import Foundation

public enum WorkMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case rvpn = "RVPN"
    case webLogin = "网页认证登录"
    case l2tp = "有线网 L2TP"

    public var id: String { rawValue }
}

public enum RVPNProtocol: String, CaseIterable, Codable, Identifiable, Sendable {
    case aTrust = "aTrust"
    case easyConnect = "EasyConnect"

    public var id: String { rawValue }

    public var cliValue: String {
        rawValue.lowercased()
    }
}

public enum AppearanceMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case system = "跟随系统"
    case light = "浅色"
    case dark = "深色"

    public var id: String { rawValue }
}

public enum AccentColorMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case followSystem = "跟随系统"
    case defaultBlue = "默认蓝色"

    public var id: String { rawValue }
}

public enum AuthAccountType: String, CaseIterable, Codable, Identifiable, Sendable {
    case campus = "上网账号"
    case idc = "IDC 运维账号"
    case intl = "INTL ID"

    public var id: String { rawValue }

    public var loginDomain: String {
        switch self {
        case .campus: return "Radius"
        case .idc: return "local"
        case .intl: return "radius93482"
        }
    }
}

public struct PortForwardingParser: Sendable {
    /// Converts user multi-line text (`TCP,127.0.0.1:9850,10.10.98.98:13389`) into
    /// `(tcpArg, udpArg)` suitable for `zju-connect --tcp-port-forwarding` / `--udp-port-forwarding`.
    public static func parse(text: String) -> (tcp: String, udp: String) {
        var tcpItems: [String] = []
        var udpItems: [String] = []

        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            let parts = trimmed.split(separator: ",", omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard parts.count == 3 else { continue }
            let proto = parts[0].uppercased()
            let local = parts[1]
            let remote = parts[2]
            guard !local.isEmpty, !remote.isEmpty else { continue }
            if proto == "TCP" {
                tcpItems.append("\(local)-\(remote)")
            } else if proto == "UDP" {
                udpItems.append("\(local)-\(remote)")
            }
        }

        return (tcpItems.joined(separator: ","), udpItems.joined(separator: ","))
    }

    /// Converts `(tcpArg, udpArg)` back into user-editable multi-line text.
    public static func format(tcp: String, udp: String) -> String {
        var lines: [String] = []

        for item in tcp.split(separator: ",") {
            let parts = item.split(separator: "-", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty {
                lines.append("TCP,\(parts[0]),\(parts[1])")
            }
        }

        for item in udp.split(separator: ",") {
            let parts = item.split(separator: "-", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty {
                lines.append("UDP,\(parts[0]),\(parts[1])")
            }
        }

        return lines.joined(separator: "\n")
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    // Common
    public var username: String = ""
    public var autoStart: Bool = false
    public var connectAfterStart: Bool = false
    public var lastMode: WorkMode = .rvpn
    public var appearanceMode: AppearanceMode = .system
    public var accentColorMode: AccentColorMode = .followSystem
    public var autoCheckUpdates: Bool = true

    // RVPN (zju-connect)
    public var rvpnProtocol: RVPNProtocol = .aTrust
    public var authAccountType: AuthAccountType = .campus
    public var serverAddress: String = "rvpn.zju.edu.cn"
    public var serverPort: Int = 443
    public var socks5Port: Int = 11080
    public var httpPort: Int = 11081
    public var multiLine: Bool = true
    public var proxyAll: Bool = false
    public var hijackDns: Bool = true
    public var debugMode: Bool = false
    public var tcpPortForwarding: String = ""
    public var udpPortForwarding: String = ""
    public var rvpnAutoReconnect: Bool = false
    public var rvpnReconnectTime: Int = 1
    public var autoSetProxy: Bool = true
    public var restorePreviousProxy: Bool = true
    public var enableDialDirectProxy: Bool = false
    public var dialDirectProxy: String = ""
    public var autoAddRoute: Bool = true
    public var tunMode: Bool = false

    // Web Login
    public var lastInterface: String = "默认"
    public var intlUrl: Bool = false
    public var enableCustomUrl: Bool = false
    public var customUrl: String = "https://net.zju.edu.cn"

    // L2TP
    public var l2tpName: String = "ZJUVPN"
    public var l2tpAutoReconnect: Bool = false
    public var l2tpCheckIp: String = "223.5.5.5"
    public var l2tpCheckTime: Int = 600

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        autoStart = try c.decodeIfPresent(Bool.self, forKey: .autoStart) ?? false
        connectAfterStart = try c.decodeIfPresent(Bool.self, forKey: .connectAfterStart) ?? false
        lastMode = try c.decodeIfPresent(WorkMode.self, forKey: .lastMode) ?? .rvpn
        appearanceMode = try c.decodeIfPresent(AppearanceMode.self, forKey: .appearanceMode) ?? .system
        accentColorMode = try c.decodeIfPresent(AccentColorMode.self, forKey: .accentColorMode) ?? .followSystem
        autoCheckUpdates = try c.decodeIfPresent(Bool.self, forKey: .autoCheckUpdates) ?? true

        rvpnProtocol = try c.decodeIfPresent(RVPNProtocol.self, forKey: .rvpnProtocol) ?? .aTrust
        authAccountType = try c.decodeIfPresent(AuthAccountType.self, forKey: .authAccountType) ?? .campus
        serverAddress = try c.decodeIfPresent(String.self, forKey: .serverAddress) ?? "rvpn.zju.edu.cn"
        serverPort = try c.decodeIfPresent(Int.self, forKey: .serverPort) ?? 443
        socks5Port = try c.decodeIfPresent(Int.self, forKey: .socks5Port) ?? 11080
        httpPort = try c.decodeIfPresent(Int.self, forKey: .httpPort) ?? 11081
        multiLine = try c.decodeIfPresent(Bool.self, forKey: .multiLine) ?? true
        proxyAll = try c.decodeIfPresent(Bool.self, forKey: .proxyAll) ?? false
        hijackDns = try c.decodeIfPresent(Bool.self, forKey: .hijackDns) ?? true
        debugMode = try c.decodeIfPresent(Bool.self, forKey: .debugMode) ?? false
        tcpPortForwarding = try c.decodeIfPresent(String.self, forKey: .tcpPortForwarding) ?? ""
        udpPortForwarding = try c.decodeIfPresent(String.self, forKey: .udpPortForwarding) ?? ""
        rvpnAutoReconnect = try c.decodeIfPresent(Bool.self, forKey: .rvpnAutoReconnect) ?? false
        rvpnReconnectTime = try c.decodeIfPresent(Int.self, forKey: .rvpnReconnectTime) ?? 1
        autoSetProxy = try c.decodeIfPresent(Bool.self, forKey: .autoSetProxy) ?? true
        restorePreviousProxy = try c.decodeIfPresent(Bool.self, forKey: .restorePreviousProxy) ?? true
        enableDialDirectProxy = try c.decodeIfPresent(Bool.self, forKey: .enableDialDirectProxy) ?? false
        dialDirectProxy = try c.decodeIfPresent(String.self, forKey: .dialDirectProxy) ?? ""
        autoAddRoute = try c.decodeIfPresent(Bool.self, forKey: .autoAddRoute) ?? true
        tunMode = try c.decodeIfPresent(Bool.self, forKey: .tunMode) ?? false

        lastInterface = try c.decodeIfPresent(String.self, forKey: .lastInterface) ?? "默认"
        intlUrl = try c.decodeIfPresent(Bool.self, forKey: .intlUrl) ?? false
        enableCustomUrl = try c.decodeIfPresent(Bool.self, forKey: .enableCustomUrl) ?? false
        customUrl = try c.decodeIfPresent(String.self, forKey: .customUrl) ?? "https://net.zju.edu.cn"

        l2tpName = try c.decodeIfPresent(String.self, forKey: .l2tpName) ?? "ZJUVPN"
        l2tpAutoReconnect = try c.decodeIfPresent(Bool.self, forKey: .l2tpAutoReconnect) ?? false
        l2tpCheckIp = try c.decodeIfPresent(String.self, forKey: .l2tpCheckIp) ?? "223.5.5.5"
        l2tpCheckTime = try c.decodeIfPresent(Int.self, forKey: .l2tpCheckTime) ?? 600
    }

    public var resolvedDialDirectProxy: String {
        guard enableDialDirectProxy else { return "" }
        return Self.normalizeHTTPProxyURL(dialDirectProxy)
    }

    public static func normalizeHTTPProxyURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            return trimmed
        }
        return "http://\(trimmed)"
    }

    public static func isValidHTTPProxyURL(_ raw: String) -> Bool {
        let normalized = normalizeHTTPProxyURL(raw)
        guard let url = URL(string: normalized),
              let scheme = url.scheme?.lowercased(),
              scheme == "http",
              let host = url.host, !host.isEmpty,
              let port = url.port, (1...65535).contains(port) else {
            return false
        }
        return true
    }

    public var resolvedWebLoginURL: String {
        if enableCustomUrl, !customUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return customUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if intlUrl {
            return "https://zjuwlan.intl.zju.edu.cn"
        }
        return "https://net.zju.edu.cn"
    }

    public static func isValidIPv4(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let num = Int(part), num >= 0, num <= 255 else {
                return false
            }
            if part.count > 1 && part.hasPrefix("0") {
                return false
            }
        }
        return true
    }
}

public final class SettingsStore: Sendable {
    private static let settingsKey = "ZJUConnectMac.Settings.v1"

    public init() {}

    public func load() -> AppSettings {
        guard let data = UserDefaults.standard.data(forKey: Self.settingsKey),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return decoded
    }

    public func save(_ settings: AppSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.settingsKey)
        }
    }
}
