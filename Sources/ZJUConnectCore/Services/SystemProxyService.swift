import Foundation
import SystemConfiguration

public struct ServiceProxyState: Codable, Equatable, Sendable {
    public var serviceName: String
    public var httpEnabled: Bool
    public var httpServer: String
    public var httpPort: Int
    public var httpsEnabled: Bool
    public var httpsServer: String
    public var httpsPort: Int
    public var socksEnabled: Bool
    public var socksServer: String
    public var socksPort: Int
    public var autoProxyEnabled: Bool
    public var autoProxyURL: String
    public var bypassDomains: [String]

    public init(
        serviceName: String,
        httpEnabled: Bool,
        httpServer: String,
        httpPort: Int,
        httpsEnabled: Bool,
        httpsServer: String,
        httpsPort: Int,
        socksEnabled: Bool,
        socksServer: String,
        socksPort: Int,
        autoProxyEnabled: Bool = false,
        autoProxyURL: String = "",
        bypassDomains: [String]
    ) {
        self.serviceName = serviceName
        self.httpEnabled = httpEnabled
        self.httpServer = httpServer
        self.httpPort = httpPort
        self.httpsEnabled = httpsEnabled
        self.httpsServer = httpsServer
        self.httpsPort = httpsPort
        self.socksEnabled = socksEnabled
        self.socksServer = socksServer
        self.socksPort = socksPort
        self.autoProxyEnabled = autoProxyEnabled
        self.autoProxyURL = autoProxyURL
        self.bypassDomains = bypassDomains
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serviceName = try c.decode(String.self, forKey: .serviceName)
        httpEnabled = try c.decodeIfPresent(Bool.self, forKey: .httpEnabled) ?? false
        httpServer = try c.decodeIfPresent(String.self, forKey: .httpServer) ?? ""
        httpPort = try c.decodeIfPresent(Int.self, forKey: .httpPort) ?? 0
        httpsEnabled = try c.decodeIfPresent(Bool.self, forKey: .httpsEnabled) ?? false
        httpsServer = try c.decodeIfPresent(String.self, forKey: .httpsServer) ?? ""
        httpsPort = try c.decodeIfPresent(Int.self, forKey: .httpsPort) ?? 0
        socksEnabled = try c.decodeIfPresent(Bool.self, forKey: .socksEnabled) ?? false
        socksServer = try c.decodeIfPresent(String.self, forKey: .socksServer) ?? ""
        socksPort = try c.decodeIfPresent(Int.self, forKey: .socksPort) ?? 0
        autoProxyEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoProxyEnabled) ?? false
        autoProxyURL = try c.decodeIfPresent(String.self, forKey: .autoProxyURL) ?? ""
        bypassDomains = try c.decodeIfPresent([String].self, forKey: .bypassDomains) ?? []
    }

    public var hasAnyProxyEnabled: Bool {
        httpEnabled || httpsEnabled || socksEnabled || autoProxyEnabled
    }

    public var summaryDescription: String? {
        if httpEnabled && !httpServer.isEmpty && httpPort > 0 {
            return "\(httpServer):\(httpPort)"
        }
        if httpsEnabled && !httpsServer.isEmpty && httpsPort > 0 {
            return "\(httpsServer):\(httpsPort)"
        }
        if socksEnabled && !socksServer.isEmpty && socksPort > 0 {
            return "socks5://\(socksServer):\(socksPort)"
        }
        if autoProxyEnabled && !autoProxyURL.isEmpty {
            return "PAC (\(autoProxyURL))"
        }
        return nil
    }
}

public struct SystemProxySnapshot: Codable, Equatable, Sendable {
    public var services: [ServiceProxyState]

    public var hasAnyEnabledProxy: Bool {
        services.contains(where: \.hasAnyProxyEnabled)
    }

    public var primaryHTTPProxyURL: String? {
        for svc in services {
            if svc.httpEnabled && !svc.httpServer.isEmpty && svc.httpPort > 0 {
                return "http://\(svc.httpServer):\(svc.httpPort)"
            }
            if svc.httpsEnabled && !svc.httpsServer.isEmpty && svc.httpsPort > 0 {
                return "http://\(svc.httpsServer):\(svc.httpsPort)"
            }
        }
        return nil
    }

    public var primarySummary: String? {
        services.compactMap(\.summaryDescription).first
    }
}

public enum SystemProxyService {
    public static let bypassDomains: [String] = [
        "localhost",
        "127.0.0.1",
        "127.*",
        "172.16.0.0/12",
        "*.local",
        "169.254/16"
    ]

    private static var backupFileURL: URL {
        BinaryLocator.appSupportDirectory.appendingPathComponent("proxy_backup.json")
    }

    public static func isSystemProxyEnabled() -> Bool {
        guard let proxies = SCDynamicStoreCopyProxies(nil) as? [String: Any] else {
            return false
        }
        let httpEnabled = (proxies[kSCPropNetProxiesHTTPEnable as String] as? Int ?? 0) == 1
        let httpsEnabled = (proxies[kSCPropNetProxiesHTTPSEnable as String] as? Int ?? 0) == 1
        let socksEnabled = (proxies[kSCPropNetProxiesSOCKSEnable as String] as? Int ?? 0) == 1
        let pacEnabled = (proxies[kSCPropNetProxiesProxyAutoConfigEnable as String] as? Int ?? 0) == 1
        return httpEnabled || httpsEnabled || socksEnabled || pacEnabled
    }

    /// Common local HTTP proxy ports used by third-party local HTTP proxy tools.
    private static let commonLocalProxyPorts: [UInt16] = [7890, 7897, 7891, 1087, 6152, 20171]

    /// Detects an active non-ZJU-Connect HTTP proxy (e.g. 127.0.0.1:7890) from:
    /// 1. the saved pre-ZJUConnect snapshot,
    /// 2. the live macOS system proxy table, or
    /// 3. fast loopback probe on common local proxy ports (covers TUN mode / no system proxy).
    public static func detectExternalHTTPProxyURL(excludingHTTPPort: Int, excludingSocksPort: Int) -> String? {
        if let saved = loadSavedSnapshot(), let url = saved.primaryHTTPProxyURL,
           !isExcludedOwnURL(url, excludingHTTPPort: excludingHTTPPort, excludingSocksPort: excludingSocksPort) {
            return url
        }

        if let live = activeExternalSystemHTTPProxyURL(
            excludingHTTPPort: excludingHTTPPort,
            excludingSocksPort: excludingSocksPort
        ) {
            return live
        }

        for port in commonLocalProxyPorts {
            let pInt = Int(port)
            if pInt == excludingHTTPPort || pInt == excludingSocksPort {
                continue
            }
            if UpstreamProxyRelay.probeTCPSync(host: "127.0.0.1", port: port, timeoutMs: 120) {
                return "http://127.0.0.1:\(port)"
            }
        }

        return nil
    }

    /// Returns the currently active external HTTP/HTTPS proxy URL from macOS system proxy table, if any.
    public static func activeExternalSystemHTTPProxyURL(excludingHTTPPort: Int, excludingSocksPort: Int) -> String? {
        guard let proxies = SCDynamicStoreCopyProxies(nil) as? [String: Any] else {
            return nil
        }

        if (proxies[kSCPropNetProxiesHTTPEnable as String] as? Int ?? 0) == 1,
           let host = proxies[kSCPropNetProxiesHTTPProxy as String] as? String,
           let port = proxies[kSCPropNetProxiesHTTPPort as String] as? Int,
           !host.isEmpty, port > 0,
           !(isLocalhost(host) && (port == excludingHTTPPort || port == excludingSocksPort)) {
            return "http://\(host):\(port)"
        }

        if (proxies[kSCPropNetProxiesHTTPSEnable as String] as? Int ?? 0) == 1,
           let host = proxies[kSCPropNetProxiesHTTPSProxy as String] as? String,
           let port = proxies[kSCPropNetProxiesHTTPSPort as String] as? Int,
           !host.isEmpty, port > 0,
           !(isLocalhost(host) && (port == excludingHTTPPort || port == excludingSocksPort)) {
            return "http://\(host):\(port)"
        }

        return nil
    }

    /// Returns a human-readable summary of any active external macOS system proxy (HTTP/HTTPS/SOCKS5).
    public static func activeExternalSystemProxySummary(excludingHTTPPort: Int, excludingSocksPort: Int) -> String? {
        if let httpURL = activeExternalSystemHTTPProxyURL(
            excludingHTTPPort: excludingHTTPPort,
            excludingSocksPort: excludingSocksPort
        ) {
            return httpURL
        }
        guard let proxies = SCDynamicStoreCopyProxies(nil) as? [String: Any] else {
            return nil
        }
        if (proxies[kSCPropNetProxiesSOCKSEnable as String] as? Int ?? 0) == 1,
           let host = proxies[kSCPropNetProxiesSOCKSProxy as String] as? String,
           let port = proxies[kSCPropNetProxiesSOCKSPort as String] as? Int,
           !host.isEmpty, port > 0,
           !(isLocalhost(host) && (port == excludingHTTPPort || port == excludingSocksPort)) {
            return "socks5://\(host):\(port)"
        }
        return nil
    }

    private static func isExcludedOwnURL(_ urlString: String, excludingHTTPPort: Int, excludingSocksPort: Int) -> Bool {
        guard let url = URL(string: urlString),
              let host = url.host,
              let port = url.port else {
            return false
        }
        return isLocalhost(host) && (port == excludingHTTPPort || port == excludingSocksPort)
    }

    private static func isLocalhost(_ host: String) -> Bool {
        host == "127.0.0.1" || host.lowercased() == "localhost" || host == "::1"
    }

    public static func activeNetworkServices() async -> [String] {
        let output = await ShellRunner.run(
            executablePath: "/usr/sbin/networksetup",
            arguments: ["-listallnetworkservices"]
        )
        return parseNetworkServices(output.stdout)
    }

    public static func parseNetworkServices(_ stdout: String) -> [String] {
        let lines = stdout.components(separatedBy: .newlines)
        var services: [String] = []
        for (index, rawLine) in lines.enumerated() {
            if index == 0 { continue }
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("*") { continue }
            services.append(line)
        }
        return services
    }

    public static func parseProxyBlock(_ stdout: String) -> (enabled: Bool, server: String, port: Int) {
        var enabled = false
        var server = ""
        var port = 0
        for rawLine in stdout.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Enabled:") {
                enabled = line.replacingOccurrences(of: "Enabled:", with: "").trimmingCharacters(in: .whitespaces).lowercased() == "yes"
            } else if line.hasPrefix("Server:") {
                server = line.replacingOccurrences(of: "Server:", with: "").trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("Port:") {
                let p = line.replacingOccurrences(of: "Port:", with: "").trimmingCharacters(in: .whitespaces)
                port = Int(p) ?? 0
            }
        }
        return (enabled, server, port)
    }

    public static func parseAutoProxyBlock(_ stdout: String) -> (enabled: Bool, url: String) {
        var enabled = false
        var url = ""
        for rawLine in stdout.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Enabled:") {
                enabled = line.replacingOccurrences(of: "Enabled:", with: "").trimmingCharacters(in: .whitespaces).lowercased() == "yes"
            } else if line.hasPrefix("URL:") {
                url = line.replacingOccurrences(of: "URL:", with: "").trimmingCharacters(in: .whitespaces)
            }
        }
        return (enabled, url)
    }

    public static func parseBypassDomains(_ stdout: String) -> [String] {
        let trimmed = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.contains("There aren't any bypass domains") {
            return []
        }
        return trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    public static func captureCurrentSnapshot() async -> SystemProxySnapshot {
        let services = await activeNetworkServices()
        var states: [ServiceProxyState] = []

        for service in services {
            let httpOut = await ShellRunner.run(executablePath: "/usr/sbin/networksetup", arguments: ["-getwebproxy", service])
            let httpsOut = await ShellRunner.run(executablePath: "/usr/sbin/networksetup", arguments: ["-getsecurewebproxy", service])
            let socksOut = await ShellRunner.run(executablePath: "/usr/sbin/networksetup", arguments: ["-getsocksfirewallproxy", service])
            let pacOut = await ShellRunner.run(executablePath: "/usr/sbin/networksetup", arguments: ["-getautoproxyurl", service])
            let bypassOut = await ShellRunner.run(executablePath: "/usr/sbin/networksetup", arguments: ["-getproxybypassdomains", service])

            let http = parseProxyBlock(httpOut.stdout)
            let https = parseProxyBlock(httpsOut.stdout)
            let socks = parseProxyBlock(socksOut.stdout)
            let pac = parseAutoProxyBlock(pacOut.stdout)
            let bypass = parseBypassDomains(bypassOut.stdout)

            states.append(ServiceProxyState(
                serviceName: service,
                httpEnabled: http.enabled,
                httpServer: http.server,
                httpPort: http.port,
                httpsEnabled: https.enabled,
                httpsServer: https.server,
                httpsPort: https.port,
                socksEnabled: socks.enabled,
                socksServer: socks.server,
                socksPort: socks.port,
                autoProxyEnabled: pac.enabled,
                autoProxyURL: pac.url,
                bypassDomains: bypass
            ))
        }

        return SystemProxySnapshot(services: states)
    }

    public static func clearProxy(forService service: String) async {
        _ = await ShellRunner.run(
            executablePath: "/usr/sbin/networksetup",
            arguments: ["-setwebproxystate", service, "off"]
        )
        _ = await ShellRunner.run(
            executablePath: "/usr/sbin/networksetup",
            arguments: ["-setsecurewebproxystate", service, "off"]
        )
        _ = await ShellRunner.run(
            executablePath: "/usr/sbin/networksetup",
            arguments: ["-setsocksfirewallproxystate", service, "off"]
        )
        _ = await ShellRunner.run(
            executablePath: "/usr/sbin/networksetup",
            arguments: ["-setautoproxystate", service, "off"]
        )
    }

    public static func loadSavedSnapshot() -> SystemProxySnapshot? {
        guard let data = try? Data(contentsOf: backupFileURL) else { return nil }
        return try? JSONDecoder().decode(SystemProxySnapshot.self, from: data)
    }

    public static func saveSnapshot(_ snapshot: SystemProxySnapshot) {
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: backupFileURL, options: .atomic)
        }
    }

    public static func clearSavedSnapshot() {
        try? FileManager.default.removeItem(at: backupFileURL)
    }

    /// Captures and persists the current system proxy snapshot if one is not already saved
    /// and if the current proxy is NOT already ZJU Connect's own local proxy.
    public static func backupCurrentProxyIfNeeded(ownHTTPPort: Int, ownSocksPort: Int) async -> SystemProxySnapshot? {
        if let existing = loadSavedSnapshot() {
            return existing
        }

        let snapshot = await captureCurrentSnapshot()
        let isAlreadyOwnProxy = snapshot.services.allSatisfy { svc in
            let httpIsOwnOrOff = !svc.httpEnabled || (isLocalhost(svc.httpServer) && svc.httpPort == ownHTTPPort)
            let httpsIsOwnOrOff = !svc.httpsEnabled || (isLocalhost(svc.httpsServer) && svc.httpsPort == ownHTTPPort)
            let socksIsOwnOrOff = !svc.socksEnabled || (isLocalhost(svc.socksServer) && svc.socksPort == ownSocksPort)
            let pacIsOff = !svc.autoProxyEnabled
            return httpIsOwnOrOff && httpsIsOwnOrOff && socksIsOwnOrOff && pacIsOff
        }

        if snapshot.hasAnyEnabledProxy && !isAlreadyOwnProxy {
            saveSnapshot(snapshot)
            return snapshot
        }
        return nil
    }

    public static func setSystemProxy(httpPort: Int, socks5Port: Int?) async -> [String] {
        let services = await activeNetworkServices()
        var configured: [String] = []

        for service in services {
            let webRes = await ShellRunner.run(
                executablePath: "/usr/sbin/networksetup",
                arguments: ["-setwebproxy", service, "127.0.0.1", String(httpPort)]
            )
            _ = await ShellRunner.run(
                executablePath: "/usr/sbin/networksetup",
                arguments: ["-setsecurewebproxy", service, "127.0.0.1", String(httpPort)]
            )
            if let socks5Port, socks5Port > 0 {
                _ = await ShellRunner.run(
                    executablePath: "/usr/sbin/networksetup",
                    arguments: ["-setsocksfirewallproxy", service, "127.0.0.1", String(socks5Port)]
                )
            }
            // Disable PAC auto-proxy while ZJU Connect owns the system proxy so stale PAC rules don't override us
            _ = await ShellRunner.run(
                executablePath: "/usr/sbin/networksetup",
                arguments: ["-setautoproxystate", service, "off"]
            )
            _ = await ShellRunner.run(
                executablePath: "/usr/sbin/networksetup",
                arguments: ["-setproxybypassdomains", service] + bypassDomains
            )
            if webRes.exitCode == 0 {
                configured.append(service)
            }
        }
        return configured
    }

    /// Returns true if macOS system proxy currently matches ZJU Connect's own local proxy ports.
    public static func isPointingToOwnProxy(ownHTTPPort: Int, ownSocksPort: Int) -> Bool {
        guard let proxies = SCDynamicStoreCopyProxies(nil) as? [String: Any] else {
            return false
        }
        let httpOn = (proxies[kSCPropNetProxiesHTTPEnable as String] as? Int ?? 0) == 1
        let httpHost = proxies[kSCPropNetProxiesHTTPProxy as String] as? String ?? ""
        let httpPort = proxies[kSCPropNetProxiesHTTPPort as String] as? Int ?? 0

        let httpsOn = (proxies[kSCPropNetProxiesHTTPSEnable as String] as? Int ?? 0) == 1
        let httpsHost = proxies[kSCPropNetProxiesHTTPSProxy as String] as? String ?? ""
        let httpsPort = proxies[kSCPropNetProxiesHTTPSPort as String] as? Int ?? 0

        let socksOn = (proxies[kSCPropNetProxiesSOCKSEnable as String] as? Int ?? 0) == 1
        let socksHost = proxies[kSCPropNetProxiesSOCKSProxy as String] as? String ?? ""
        let socksPort = proxies[kSCPropNetProxiesSOCKSPort as String] as? Int ?? 0

        let httpMatches = httpOn && isLocalhost(httpHost) && httpPort == ownHTTPPort
        let httpsMatches = httpsOn && isLocalhost(httpsHost) && httpsPort == ownHTTPPort
        let socksMatches = ownSocksPort <= 0 || (socksOn && isLocalhost(socksHost) && socksPort == ownSocksPort)
        return httpMatches && httpsMatches && socksMatches
    }

    /// Checks whether a saved snapshot's primary proxy endpoint is still reachable (so we never
    /// restore a dead proxy like an exited local proxy instance).
    public static func isSnapshotProxyAlive(_ snapshot: SystemProxySnapshot) -> Bool {
        for svc in snapshot.services {
            if svc.httpEnabled && !svc.httpServer.isEmpty,
               let port = UInt16(exactly: svc.httpPort), port > 0 {
                if UpstreamProxyRelay.probeTCPSync(host: svc.httpServer, port: port, timeoutMs: 200) {
                    return true
                }
            }
            if svc.httpsEnabled && !svc.httpsServer.isEmpty,
               let port = UInt16(exactly: svc.httpsPort), port > 0 {
                if UpstreamProxyRelay.probeTCPSync(host: svc.httpsServer, port: port, timeoutMs: 200) {
                    return true
                }
            }
            if svc.socksEnabled && !svc.socksServer.isEmpty,
               let port = UInt16(exactly: svc.socksPort), port > 0 {
                if UpstreamProxyRelay.probeTCPSync(host: svc.socksServer, port: port, timeoutMs: 200) {
                    return true
                }
            }
            if svc.autoProxyEnabled && !svc.autoProxyURL.isEmpty {
                if let pacURL = URL(string: svc.autoProxyURL),
                   let host = pacURL.host, !host.isEmpty {
                    let rawPort = pacURL.port ?? (pacURL.scheme?.lowercased() == "https" ? 443 : 80)
                    guard let port = UInt16(exactly: rawPort), port > 0 else { continue }
                    if !isLocalhost(host) || UpstreamProxyRelay.probeTCPSync(host: host, port: port, timeoutMs: 200) {
                        return true
                    }
                } else {
                    return true
                }
            }
        }
        return false
    }

    /// Restores previously backed-up system proxy settings if available, requested, and still alive;
    /// otherwise disables system proxy cleanly. Returns `(restoredSummary, skippedDeadSummary)`.
    public static func restoreOrClearSystemProxy(restorePrevious: Bool) async -> (restored: String?, skippedDead: String?) {
        if restorePrevious, let snapshot = loadSavedSnapshot(), snapshot.hasAnyEnabledProxy {
            let alive = await Task.detached(priority: .userInitiated) {
                isSnapshotProxyAlive(snapshot)
            }.value

            if !alive {
                let deadSummary = snapshot.primarySummary
                clearSavedSnapshot()
                await clearSystemProxy()
                return (nil, deadSummary)
            }

            for svc in snapshot.services {
                if svc.httpEnabled && !svc.httpServer.isEmpty && svc.httpPort > 0 {
                    _ = await ShellRunner.run(
                        executablePath: "/usr/sbin/networksetup",
                        arguments: ["-setwebproxy", svc.serviceName, svc.httpServer, String(svc.httpPort)]
                    )
                } else {
                    _ = await ShellRunner.run(
                        executablePath: "/usr/sbin/networksetup",
                        arguments: ["-setwebproxystate", svc.serviceName, "off"]
                    )
                }

                if svc.httpsEnabled && !svc.httpsServer.isEmpty && svc.httpsPort > 0 {
                    _ = await ShellRunner.run(
                        executablePath: "/usr/sbin/networksetup",
                        arguments: ["-setsecurewebproxy", svc.serviceName, svc.httpsServer, String(svc.httpsPort)]
                    )
                } else {
                    _ = await ShellRunner.run(
                        executablePath: "/usr/sbin/networksetup",
                        arguments: ["-setsecurewebproxystate", svc.serviceName, "off"]
                    )
                }

                if svc.socksEnabled && !svc.socksServer.isEmpty && svc.socksPort > 0 {
                    _ = await ShellRunner.run(
                        executablePath: "/usr/sbin/networksetup",
                        arguments: ["-setsocksfirewallproxy", svc.serviceName, svc.socksServer, String(svc.socksPort)]
                    )
                } else {
                    _ = await ShellRunner.run(
                        executablePath: "/usr/sbin/networksetup",
                        arguments: ["-setsocksfirewallproxystate", svc.serviceName, "off"]
                    )
                }

                if svc.autoProxyEnabled && !svc.autoProxyURL.isEmpty {
                    _ = await ShellRunner.run(
                        executablePath: "/usr/sbin/networksetup",
                        arguments: ["-setautoproxyurl", svc.serviceName, svc.autoProxyURL]
                    )
                } else {
                    _ = await ShellRunner.run(
                        executablePath: "/usr/sbin/networksetup",
                        arguments: ["-setautoproxystate", svc.serviceName, "off"]
                    )
                }

                let bypassArgs = svc.bypassDomains.isEmpty ? ["Empty"] : svc.bypassDomains
                _ = await ShellRunner.run(
                    executablePath: "/usr/sbin/networksetup",
                    arguments: ["-setproxybypassdomains", svc.serviceName] + bypassArgs
                )
            }
            let restoredNames = Set(snapshot.services.map(\.serviceName))
            let currentActive = await activeNetworkServices()
            for extraService in currentActive where !restoredNames.contains(extraService) {
                await clearProxy(forService: extraService)
            }
            let summary = snapshot.primarySummary
            clearSavedSnapshot()
            return (summary, nil)
        }

        clearSavedSnapshot()
        await clearSystemProxy()
        return (nil, nil)
    }

    /// If a previous run crashed while ZJU Connect owned the system proxy, restore the backed-up
    /// proxy (or clear the stale local proxy) on startup so the user is never stranded offline.
    public static func recoverOrphanedProxyIfNeeded(
        ownHTTPPort: Int,
        ownSocksPort: Int,
        restorePrevious: Bool
    ) async -> String? {
        guard let proxies = SCDynamicStoreCopyProxies(nil) as? [String: Any] else { return nil }
        let httpOn = (proxies[kSCPropNetProxiesHTTPEnable as String] as? Int ?? 0) == 1
        let httpHost = proxies[kSCPropNetProxiesHTTPProxy as String] as? String ?? ""
        let httpPort = proxies[kSCPropNetProxiesHTTPPort as String] as? Int ?? 0

        let httpsOn = (proxies[kSCPropNetProxiesHTTPSEnable as String] as? Int ?? 0) == 1
        let httpsHost = proxies[kSCPropNetProxiesHTTPSProxy as String] as? String ?? ""
        let httpsPort = proxies[kSCPropNetProxiesHTTPSPort as String] as? Int ?? 0

        let socksOn = (proxies[kSCPropNetProxiesSOCKSEnable as String] as? Int ?? 0) == 1
        let socksHost = proxies[kSCPropNetProxiesSOCKSProxy as String] as? String ?? ""
        let socksPort = proxies[kSCPropNetProxiesSOCKSPort as String] as? Int ?? 0

        let pointingToOwnHTTP = httpOn && isLocalhost(httpHost) && httpPort == ownHTTPPort
        let pointingToOwnHTTPS = httpsOn && isLocalhost(httpsHost) && httpsPort == ownHTTPPort
        let pointingToOwnSocks = socksOn && isLocalhost(socksHost) && socksPort == ownSocksPort

        guard pointingToOwnHTTP || pointingToOwnHTTPS || pointingToOwnSocks else { return nil }
        let outcome = await restoreOrClearSystemProxy(restorePrevious: restorePrevious)
        if let restored = outcome.restored {
            return restored
        }
        return "已清除"
    }

    public static func clearSystemProxy() async {
        clearSavedSnapshot()
        let services = await activeNetworkServices()
        for service in services {
            _ = await ShellRunner.run(
                executablePath: "/usr/sbin/networksetup",
                arguments: ["-setwebproxystate", service, "off"]
            )
            _ = await ShellRunner.run(
                executablePath: "/usr/sbin/networksetup",
                arguments: ["-setsecurewebproxystate", service, "off"]
            )
            _ = await ShellRunner.run(
                executablePath: "/usr/sbin/networksetup",
                arguments: ["-setsocksfirewallproxystate", service, "off"]
            )
            _ = await ShellRunner.run(
                executablePath: "/usr/sbin/networksetup",
                arguments: ["-setautoproxystate", service, "off"]
            )
        }
    }

    /// Synchronous best-effort proxy restore/cleanup used when app is terminating.
    public static func restoreOrClearSystemProxySynchronously(restorePrevious: Bool) {
        if restorePrevious,
           let snapshot = loadSavedSnapshot(),
           snapshot.hasAnyEnabledProxy,
           isSnapshotProxyAlive(snapshot) {
            for svc in snapshot.services {
                if svc.httpEnabled && !svc.httpServer.isEmpty && svc.httpPort > 0 {
                    runNetworksetupSync(["-setwebproxy", svc.serviceName, svc.httpServer, String(svc.httpPort)])
                } else {
                    runNetworksetupSync(["-setwebproxystate", svc.serviceName, "off"])
                }

                if svc.httpsEnabled && !svc.httpsServer.isEmpty && svc.httpsPort > 0 {
                    runNetworksetupSync(["-setsecurewebproxy", svc.serviceName, svc.httpsServer, String(svc.httpsPort)])
                } else {
                    runNetworksetupSync(["-setsecurewebproxystate", svc.serviceName, "off"])
                }

                if svc.socksEnabled && !svc.socksServer.isEmpty && svc.socksPort > 0 {
                    runNetworksetupSync(["-setsocksfirewallproxy", svc.serviceName, svc.socksServer, String(svc.socksPort)])
                } else {
                    runNetworksetupSync(["-setsocksfirewallproxystate", svc.serviceName, "off"])
                }

                if svc.autoProxyEnabled && !svc.autoProxyURL.isEmpty {
                    runNetworksetupSync(["-setautoproxyurl", svc.serviceName, svc.autoProxyURL])
                } else {
                    runNetworksetupSync(["-setautoproxystate", svc.serviceName, "off"])
                }

                let bypassArgs = svc.bypassDomains.isEmpty ? ["Empty"] : svc.bypassDomains
                runNetworksetupSync(["-setproxybypassdomains", svc.serviceName] + bypassArgs)
            }
            let restoredNames = Set(snapshot.services.map(\.serviceName))
            let listProc = Process()
            listProc.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
            listProc.arguments = ["-listallnetworkservices"]
            let pipe = Pipe()
            listProc.standardOutput = pipe
            listProc.standardError = FileHandle.nullDevice
            if (try? listProc.run()) != nil {
                let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
                listProc.waitUntilExit()
                for extraService in parseNetworkServices(String(data: data, encoding: .utf8) ?? "") where !restoredNames.contains(extraService) {
                    for flag in ["-setwebproxystate", "-setsecurewebproxystate", "-setsocksfirewallproxystate", "-setautoproxystate"] {
                        runNetworksetupSync([flag, extraService, "off"])
                    }
                }
            }
            clearSavedSnapshot()
            return
        }

        clearSavedSnapshot()
        clearSystemProxySynchronously()
    }

    public static func clearSystemProxySynchronously() {
        let listProc = Process()
        listProc.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
        listProc.arguments = ["-listallnetworkservices"]
        let pipe = Pipe()
        listProc.standardOutput = pipe
        listProc.standardError = FileHandle.nullDevice
        guard (try? listProc.run()) != nil else { return }
        let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        listProc.waitUntilExit()

        let services = parseNetworkServices(String(data: data, encoding: .utf8) ?? "")
        for service in services {
            for flag in ["-setwebproxystate", "-setsecurewebproxystate", "-setsocksfirewallproxystate", "-setautoproxystate"] {
                runNetworksetupSync([flag, service, "off"])
            }
        }
    }

    private static func runNetworksetupSync(_ arguments: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }
}
