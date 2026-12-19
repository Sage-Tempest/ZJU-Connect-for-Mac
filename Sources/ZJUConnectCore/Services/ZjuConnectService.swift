import Foundation

public struct ZjuConnectLaunchOptions: Equatable, Sendable {
    public var protocolName: String
    public var username: String
    public var password: String
    public var server: String
    public var port: Int
    public var disableMultiLine: Bool
    public var proxyAll: Bool
    public var socksBind: String
    public var httpBind: String
    public var tunMode: Bool
    public var addRoute: Bool
    public var hijackDns: Bool
    public var debugDump: Bool
    public var tcpPortForwarding: String
    public var udpPortForwarding: String
    public var dialDirectProxy: String
    public var bindInterface: String
    public var localDnsServer: String
    public var secondaryDnsServer: String
    public var clientDataFile: String
    public var graphCodeFile: String
    public var loginDomain: String

    public init(
        protocolName: String,
        username: String,
        password: String,
        server: String = "rvpn.zju.edu.cn",
        port: Int = 443,
        disableMultiLine: Bool = false,
        proxyAll: Bool = false,
        socksBind: String = "127.0.0.1:11080",
        httpBind: String = "127.0.0.1:11081",
        tunMode: Bool = false,
        addRoute: Bool = true,
        hijackDns: Bool = true,
        debugDump: Bool = false,
        tcpPortForwarding: String = "",
        udpPortForwarding: String = "",
        dialDirectProxy: String = "",
        bindInterface: String = "",
        localDnsServer: String = "",
        secondaryDnsServer: String = "",
        clientDataFile: String = "",
        graphCodeFile: String = "",
        loginDomain: String = "Radius"
    ) {
        self.protocolName = protocolName
        self.username = username
        self.password = password
        self.server = server
        self.port = port
        self.disableMultiLine = disableMultiLine
        self.proxyAll = proxyAll
        self.socksBind = socksBind
        self.httpBind = httpBind
        self.tunMode = tunMode
        self.addRoute = addRoute
        self.hijackDns = hijackDns
        self.debugDump = debugDump
        self.tcpPortForwarding = tcpPortForwarding
        self.udpPortForwarding = udpPortForwarding
        self.dialDirectProxy = dialDirectProxy
        self.bindInterface = bindInterface
        self.localDnsServer = localDnsServer
        self.secondaryDnsServer = secondaryDnsServer
        self.clientDataFile = clientDataFile
        self.graphCodeFile = graphCodeFile
        self.loginDomain = loginDomain
    }

    public func buildArguments() -> [String] {
        var args: [String] = [
            "--protocol", protocolName,
            "--username", username,
            "--password", password
        ]

        if !server.isEmpty {
            args += ["--server", server]
        }
        if port > 0 {
            args += ["--port", String(port)]
        }
        if disableMultiLine {
            args.append("--disable-multi-line")
        }
        if proxyAll {
            args.append("--proxy-all")
        }
        if tunMode {
            args.append("--tun-mode")
            if hijackDns {
                args.append("--dns-hijack")
                args.append("--fake-ip")
            }
            if addRoute {
                args.append("--add-route")
            }
        }
        if debugDump {
            args.append("--debug-dump")
        }
        if !socksBind.isEmpty {
            args += ["--socks-bind", socksBind]
        }
        if !httpBind.isEmpty {
            args += ["--http-bind", httpBind]
        }
        if !tcpPortForwarding.isEmpty {
            args += ["--tcp-port-forwarding", tcpPortForwarding]
        }
        if !udpPortForwarding.isEmpty {
            args += ["--udp-port-forwarding", udpPortForwarding]
        }
        if !dialDirectProxy.isEmpty {
            args += ["--dial-direct-proxy", dialDirectProxy]
        }
        if !bindInterface.isEmpty {
            args += ["--bind-interface", bindInterface]
        }
        if !localDnsServer.isEmpty {
            args += ["--local-dns-server", localDnsServer]
        }
        if !secondaryDnsServer.isEmpty {
            args += ["--secondary-dns-server", secondaryDnsServer]
        }
        if !clientDataFile.isEmpty {
            args += ["--client-data-file", clientDataFile]
        }
        if !graphCodeFile.isEmpty {
            args += ["--graph-code-file", graphCodeFile]
        }
        if !loginDomain.isEmpty {
            args += ["--login-domain", loginDomain]
        }

        return args
    }
}

public struct CaptchaClickPoint: Equatable, Sendable {
    public let x: Int
    public let y: Int

    public init(x: Int, y: Int) {
        self.x = x
        self.y = y
    }
}

public enum CaptchaPayloadBuilder {
    public static func buildJSON(points: [CaptchaClickPoint], originalWidth: Int, originalHeight: Int) -> String {
        let coords = points.map { [$0.x, $0.y] }
        let dict: [String: Any] = [
            "coordinates": coords,
            "width": originalWidth,
            "height": originalHeight
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: []),
              let json = String(data: data, encoding: .utf8) else {
            return "{\"coordinates\":[],\"width\":\(originalWidth),\"height\":\(originalHeight)}"
        }
        return json
    }
}

public enum ZjuConnectEvent: Equatable, Sendable {
    case output(String)
    case virtualIPUpdated(String)
    case ready
    case loginFailed
    case accessDenied
    case smsCodeRequired
    case graphCheckCodeRequired
    case randCodeRequired
    case finished(Int32)
}

/// Decodes arbitrary streaming byte chunks into valid UTF-8 strings without corrupting
/// multi-byte characters split across pipe read boundaries, and preserves a short tail
/// buffer so interactive prompts split across reads are never missed.
public final class StreamEventParser: @unchecked Sendable {
    private var pendingBytes = Data()
    private var recentTail = ""
    private var lineBuffer = ""
    private let tunMode: Bool

    public init(tunMode: Bool) {
        self.tunMode = tunMode
    }

    public func feed(_ data: Data) -> [ZjuConnectEvent] {
        guard !data.isEmpty else { return [] }
        pendingBytes.append(data)

        // Decode longest valid UTF-8 prefix, leaving any trailing incomplete multibyte sequence (1-3 bytes)
        let decoded = decodeValidUTF8Prefix()
        guard !decoded.isEmpty else { return [] }

        let searchWindow = recentTail + decoded
        // Keep last 120 chars for split prompt matching
        if searchWindow.count > 120 {
            recentTail = String(searchWindow.suffix(120))
        } else {
            recentTail = searchWindow
        }

        var events: [ZjuConnectEvent] = [.output(decoded)]

        // Parse complete newline-terminated lines for virtual IP assignment/reassignment
        // so an IP split across chunk boundaries is never truncated.
        lineBuffer.append(decoded)
        while let nlIdx = lineBuffer.firstIndex(of: "\n") {
            let completeLine = String(lineBuffer[..<nlIdx])
            lineBuffer.removeSubrange(...nlIdx)
            if let ip = Self.extractVirtualIP(fromLine: completeLine) {
                events.append(.virtualIPUpdated(ip))
            }
        }
        if lineBuffer.count > 4096 {
            lineBuffer = String(lineBuffer.suffix(1024))
        }

        let detected = Self.detectSignals(in: decoded, combinedWindow: searchWindow, tunMode: tunMode)
        events.append(contentsOf: detected)

        // Clear recentTail after matching interactive prompts or terminal/ready signals
        // so stale words inside the 120-char tail can never double-fire on subsequent chunks.
        if detected.contains(where: {
            switch $0 {
            case .smsCodeRequired, .graphCheckCodeRequired, .randCodeRequired,
                 .ready, .loginFailed, .accessDenied:
                return true
            default:
                return false
            }
        }) {
            recentTail = ""
        }

        return events
    }

    /// Extracts an IPv4 address from `zju-connect` virtual IP log lines:
    /// - `Received IP: 10.190.133.161`
    /// - `Updated l3-tunnel virtual IP: 10.190.161.223`
    public static func extractVirtualIP(fromLine line: String) -> String? {
        for marker in ["Updated l3-tunnel virtual IP: ", "Received IP: "] {
            if let range = line.range(of: marker) {
                let tail = line[range.upperBound...]
                let ip = String(tail.prefix(while: { !$0.isWhitespace && !$0.isNewline }))
                if AppSettings.isValidIPv4(ip) {
                    return ip
                }
            }
        }
        return nil
    }

    private func decodeValidUTF8Prefix() -> String {
        if let full = String(data: pendingBytes, encoding: .utf8) {
            pendingBytes.removeAll(keepingCapacity: true)
            return full
        }

        // Trim 1..3 trailing bytes in case a multi-byte UTF-8 char was cut at chunk boundary
        let maxTrim = min(3, pendingBytes.count)
        for trim in 1...maxTrim {
            let prefixLen = pendingBytes.count - trim
            if prefixLen == 0 {
                return ""
            }
            let prefix = pendingBytes.prefix(prefixLen)
            if let str = String(data: prefix, encoding: .utf8) {
                pendingBytes.removeFirst(prefixLen)
                return str
            }
        }

        // Truly invalid UTF-8 bytes: lossy decode so buffer never stalls
        let lossy = String(decoding: pendingBytes, as: UTF8.self)
        pendingBytes.removeAll(keepingCapacity: true)
        return lossy
    }

    public static func detectSignals(in currentChunk: String, combinedWindow: String, tunMode: Bool) -> [ZjuConnectEvent] {
        var events: [ZjuConnectEvent] = []

        let isReady = combinedWindow.contains("VPN client started")
            || combinedWindow.contains("HTTP server listening on")
            || combinedWindow.contains("SOCKS5 server listening on")
        if isReady {
            events.append(.ready)
        }

        // If `.ready` appeared in this chunk, ignore any older pre-ready login/permission warning
        // still sitting inside the rolling tail window.
        if !isReady {
            if combinedWindow.contains("Login FAILED")
                || combinedWindow.contains("too many login failures") {
                events.append(.loginFailed)
            }

            if combinedWindow.contains("Access is denied.")
                || (tunMode && (combinedWindow.localizedCaseInsensitiveContains("operation not permitted")
                                || combinedWindow.localizedCaseInsensitiveContains("permission denied"))) {
                events.append(.accessDenied)
            }
        }

        if combinedWindow.contains("Please enter the SMS verification code:") {
            events.append(.smsCodeRequired)
        }
        if combinedWindow.contains("Please enter the graph check code JSON:") {
            events.append(.graphCheckCodeRequired)
        }
        if combinedWindow.contains("Please enter rand code:") {
            events.append(.randCodeRequired)
        }

        return events
    }
}

public final class ZjuConnectController: @unchecked Sendable {
    public let sessionID = UUID()

    private let lock = NSLock()
    private let ioQueue = DispatchQueue(label: "com.zjuconnect.mac.zju-connect-io", qos: .userInitiated)
    private var standardProcess: Process?
    private var stdinPipe: Pipe?
    private var privilegedSession: PrivilegedStreamingSession?
    private var stdoutParser = StreamEventParser(tunMode: false)
    private var stderrParser = StreamEventParser(tunMode: false)

    public var onEvent: (@Sendable (UUID, ZjuConnectEvent) -> Void)?

    public init() {}

    public func start(binaryURL: URL, options: ZjuConnectLaunchOptions, privilegedForTun: Bool = true) async throws {
        stop()

        lock.withLock {
            stdoutParser = StreamEventParser(tunMode: options.tunMode)
            stderrParser = StreamEventParser(tunMode: options.tunMode)
        }

        let args = options.buildArguments()
        let sid = self.sessionID

        if options.tunMode {
            let session = try PrivilegedStreamingSession()
            session.onOutputData = { [weak self] data in
                self?.handleStreamData(data, isStdErr: false)
            }
            session.onTerminated = { [weak self] code in
                self?.lock.withLock {
                    if self?.privilegedSession === session {
                        self?.privilegedSession = nil
                    }
                }
                self?.onEvent?(sid, .finished(code))
            }

            lock.withLock {
                self.privilegedSession = session
            }

            do {
                try await session.start(executablePath: binaryURL.path, arguments: args, privileged: privilegedForTun)
            } catch {
                lock.withLock {
                    if self.privilegedSession === session {
                        self.privilegedSession = nil
                    }
                }
                throw error
            }
        } else {
            let process = Process()
            process.executableURL = binaryURL
            process.arguments = args

            // Strip inherited proxy environment variables so Go's HTTP transport
            // never routes RVPN underlay authentication through an external proxy.
            var env = ProcessInfo.processInfo.environment
            for key in [
                "http_proxy", "https_proxy", "all_proxy", "ftp_proxy",
                "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "FTP_PROXY"
            ] {
                env.removeValue(forKey: key)
            }
            process.environment = env

            let inPipe = Pipe()
            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardInput = inPipe
            process.standardOutput = outPipe
            process.standardError = errPipe

            final class PipeGuard: @unchecked Sendable {
                private let lock = NSLock()
                private var closed = false

                func withOpenPipe(_ body: () -> Void) {
                    lock.withLock {
                        guard !closed else { return }
                        body()
                    }
                }

                func closeAndDrain<T>(_ body: () -> T) -> T {
                    lock.withLock {
                        closed = true
                        return body()
                    }
                }
            }
            let pipeGuard = PipeGuard()

            outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                pipeGuard.withOpenPipe {
                    let data = handle.availableData
                    guard !data.isEmpty else {
                        handle.readabilityHandler = nil
                        return
                    }
                    guard let controller = self else { return }
                    controller.ioQueue.async {
                        controller.handleStreamData(data, isStdErr: false)
                    }
                }
            }

            errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                pipeGuard.withOpenPipe {
                    let data = handle.availableData
                    guard !data.isEmpty else {
                        handle.readabilityHandler = nil
                        return
                    }
                    guard let controller = self else { return }
                    controller.ioQueue.async {
                        controller.handleStreamData(data, isStdErr: true)
                    }
                }
            }

            process.terminationHandler = { [weak self] proc in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                let status = proc.terminationStatus
                guard let controller = self else {
                    pipeGuard.closeAndDrain {
                        try? outPipe.fileHandleForReading.close()
                        try? errPipe.fileHandleForReading.close()
                        try? inPipe.fileHandleForWriting.close()
                    }
                    return
                }
                controller.ioQueue.async {
                    // Drain any final buffered pipe bytes (e.g. "Login FAILED" printed right before exit)
                    // strictly AFTER any queued readabilityHandler chunks, then close FDs cleanly.
                    let (tailOut, tailErr) = pipeGuard.closeAndDrain { () -> (Data, Data) in
                        let o = (try? outPipe.fileHandleForReading.readToEnd()) ?? Data()
                        let e = (try? errPipe.fileHandleForReading.readToEnd()) ?? Data()
                        try? outPipe.fileHandleForReading.close()
                        try? errPipe.fileHandleForReading.close()
                        try? inPipe.fileHandleForWriting.close()
                        return (o, e)
                    }
                    if !tailOut.isEmpty {
                        controller.handleStreamData(tailOut, isStdErr: false)
                    }
                    if !tailErr.isEmpty {
                        controller.handleStreamData(tailErr, isStdErr: true)
                    }
                    controller.lock.withLock {
                        if controller.standardProcess === proc {
                            controller.standardProcess = nil
                            controller.stdinPipe = nil
                        }
                    }
                    controller.onEvent?(sid, .finished(status))
                }
            }

            lock.withLock {
                self.standardProcess = process
                self.stdinPipe = inPipe
            }

            do {
                try process.run()
            } catch {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                try? outPipe.fileHandleForReading.close()
                try? errPipe.fileHandleForReading.close()
                try? inPipe.fileHandleForWriting.close()
                lock.withLock {
                    if self.standardProcess === process {
                        self.standardProcess = nil
                        self.stdinPipe = nil
                    }
                }
                throw error
            }
        }
    }

    public func sendInput(_ input: String) {
        let payload = input.hasSuffix("\n") ? input : input + "\n"
        let (pipe, priv) = lock.withLock { (stdinPipe, privilegedSession) }

        if let priv {
            priv.writeInput(payload)
            return
        }

        if let pipe, let data = payload.data(using: .utf8) {
            try? pipe.fileHandleForWriting.write(contentsOf: data)
        }
    }

    /// Hot-syncs macOS system DNS servers in an active privileged TUN session when `zju-connect`
    /// reassigns its l3-tunnel virtual IP mid-session (e.g. after sleep/wake), preventing DNS timeouts.
    public func syncTunDNS(from oldIP: String, to newIP: String) {
        guard AppSettings.isValidIPv4(oldIP), AppSettings.isValidIPv4(newIP), oldIP != newIP else { return }
        let priv = lock.withLock { privilegedSession }
        priv?.sendControlCommand("SYNC_DNS \(oldIP) \(newIP)")
    }

    public func stop(waitForExit: Bool = false) {
        // Keep `privilegedSession` retained on `self` until `onTerminated` clears it
        // (unless waiting synchronously on quit) so `terminationHandler` is NEVER lost to early deinit!
        let (proc, priv) = lock.withLock { () -> (Process?, PrivilegedStreamingSession?) in
            let p = standardProcess
            let s = privilegedSession
            if waitForExit {
                standardProcess = nil
                stdinPipe = nil
                privilegedSession = nil
            }
            return (p, s)
        }

        if let priv {
            priv.stop(waitForExit: waitForExit)
        }

        if let proc, proc.isRunning {
            proc.terminate()
            if waitForExit {
                let deadline = Date().addingTimeInterval(1.5)
                while proc.isRunning && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.05)
                }
                if proc.isRunning {
                    kill(proc.processIdentifier, SIGKILL)
                }
            } else {
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
                    if proc.isRunning {
                        kill(proc.processIdentifier, SIGKILL)
                    }
                }
            }
        }
    }

    public static func detectEvents(in output: String, tunMode: Bool = false) -> [ZjuConnectEvent] {
        var events: [ZjuConnectEvent] = [.output(output)]
        events.append(contentsOf: StreamEventParser.detectSignals(in: output, combinedWindow: output, tunMode: tunMode))
        return events
    }

    private func handleStreamData(_ data: Data, isStdErr: Bool) {
        let events = lock.withLock { () -> [ZjuConnectEvent] in
            if isStdErr {
                return stderrParser.feed(data)
            } else {
                return stdoutParser.feed(data)
            }
        }
        let sid = self.sessionID
        for event in events {
            onEvent?(sid, event)
        }
    }

    deinit {
        stop(waitForExit: false)
    }
}
