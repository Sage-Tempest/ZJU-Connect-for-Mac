import Foundation
import CoreWLAN
import Network
import Testing
@testable import ZJUConnectCore

@Suite("ZJUConnectCore Tests")
struct CoreTests {
    @Test("Port forwarding parser round-trip")
    func portForwardingRoundTrip() {
        let input = """
        TCP,127.0.0.1:9850,10.10.98.98:13389
        TCP, 0.0.0.0:9852 , 10.10.98.98:2222
        UDP,127.0.0.1:5353,10.10.0.21:53
        invalid line
        """
        let parsed = PortForwardingParser.parse(text: input)
        #expect(parsed.tcp == "127.0.0.1:9850-10.10.98.98:13389,0.0.0.0:9852-10.10.98.98:2222")
        #expect(parsed.udp == "127.0.0.1:5353-10.10.0.21:53")

        let formatted = PortForwardingParser.format(tcp: parsed.tcp, udp: parsed.udp)
        #expect(
            formatted == "TCP,127.0.0.1:9850,10.10.98.98:13389\nTCP,0.0.0.0:9852,10.10.98.98:2222\nUDP,127.0.0.1:5353,10.10.0.21:53"
        )
    }

    @Test("zju-connect CLI arguments in TUN mode")
    func zjuConnectArgumentsStandardAndTun() {
        let opts = ZjuConnectLaunchOptions(
            protocolName: "atrust",
            username: "3200100000",
            password: "secret",
            server: "rvpn.zju.edu.cn",
            port: 443,
            disableMultiLine: true,
            proxyAll: true,
            socksBind: "127.0.0.1:11080",
            httpBind: "127.0.0.1:11081",
            tunMode: true,
            addRoute: true,
            hijackDns: true,
            debugDump: true,
            tcpPortForwarding: "127.0.0.1:9850-10.10.98.98:13389",
            udpPortForwarding: "",
            clientDataFile: "/tmp/client_data.json",
            graphCodeFile: "/tmp/graph_code.jpg",
            loginDomain: "radius93482"
        )
        let args = opts.buildArguments()
        #expect(args.contains("--tun-mode"))
        #expect(args.contains("--dns-hijack"))
        #expect(args.contains("--fake-ip"))
        #expect(args.contains("--add-route"))
        #expect(args.contains("--disable-multi-line"))
        #expect(args.contains("--proxy-all"))
        #expect(args.contains("--debug-dump"))
        #expect(args.contains("radius93482"))
        #expect(!args.contains("--udp-port-forwarding"))
    }

    @Test("zju-connect stdout event detection")
    func zjuConnectEventDetection() {
        let events = ZjuConnectController.detectEvents(
            in: "Please enter the graph check code JSON: \nLogin FAILED"
        )
        #expect(events.contains(where: { if case .graphCheckCodeRequired = $0 { return true }; return false }))
        #expect(events.contains(where: { if case .loginFailed = $0 { return true }; return false }))

        let smsEvents = ZjuConnectController.detectEvents(in: "Please enter the SMS verification code: ")
        #expect(smsEvents.contains(where: { if case .smsCodeRequired = $0 { return true }; return false }))

        let randEvents = ZjuConnectController.detectEvents(in: "Please enter rand code: ")
        #expect(randEvents.contains(where: { if case .randCodeRequired = $0 { return true }; return false }))

        let permEventsNonTun = ZjuConnectController.detectEvents(in: "utun open failed: operation not permitted", tunMode: false)
        #expect(!permEventsNonTun.contains(where: { if case .accessDenied = $0 { return true }; return false }))

        let permEventsTun = ZjuConnectController.detectEvents(in: "utun open failed: operation not permitted", tunMode: true)
        #expect(permEventsTun.contains(where: { if case .accessDenied = $0 { return true }; return false }))

        let readyEvents = ZjuConnectController.detectEvents(in: "HTTP server listening on 127.0.0.1:11081")
        #expect(readyEvents.contains(.ready))
    }

    @Test("Graphic captcha coordinate JSON payload")
    func captchaPayloadJSON() throws {
        let json = CaptchaPayloadBuilder.buildJSON(
            points: [CaptchaClickPoint(x: 120, y: 240), CaptchaClickPoint(x: 310, y: 90)],
            originalWidth: 600,
            originalHeight: 400
        )
        let data = try #require(json.data(using: .utf8))
        let obj = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(obj["width"] as? Int == 600)
        #expect(obj["height"] as? Int == 400)
        let coords = try #require(obj["coordinates"] as? [[Int]])
        #expect(coords == [[120, 240], [310, 90]])
    }

    @Test("Network detect result diagnosis URL and log formatting")
    func networkDetectResultDiagnosisURL() {
        var res = NetworkDetectResult()
        res.isDefaultDnsAvailable = true
        res.isZjuNet = true
        res.isZjuLan = true
        res.zjuLanGateway = "10.180.0.1"
        res.isInternetAvailable = true
        #expect(res.diagnosisURLString.hasPrefix("https://diagnosis.myth.cx/query?"))
        #expect(res.diagnosisURLString.contains("zjulan=true&zjulangateway=10.180.0.1"))
        #expect(res.formattedLogLine.contains("ZJU 有线网网关：10.180.0.1"))
    }

    @Test("L2TP scutil parsing, static routes, and mobileconfig generation")
    func l2tpParsingAndStaticRoutes() throws {
        #expect(L2TPService.zjuStaticRoutes.count == 11)
        let sample = """
        Available network connection services in the current set (*=enabled):
        * (Disconnected)      12345678-AAAA-BBBB-CCCC-1234567890AB VPN (PPP:L2TP) "ZJUVPN"        [PPP:L2TP]
        * (Connected)         87654321-AAAA-BBBB-CCCC-1234567890AB VPN (IPSec)    "WorkVPN"       [IPSec]
        """
        #expect(L2TPService.parseServiceNames(from: sample) == ["ZJUVPN", "WorkVPN"])

        let profileURL = try L2TPService.generateL2TPMobileConfig(vpnName: "ZJUVPN_Test", username: "testuser")
        defer { try? FileManager.default.removeItem(at: profileURL) }
        let content = try String(contentsOf: profileURL, encoding: .utf8)
        #expect(content.contains("lns.zju.edu.cn"))
        #expect(content.contains("<string>ZJUVPN_Test</string>"))
        #expect(content.contains("<string>L2TP</string>"))
        #expect(!content.contains("<string>223.5.5.5</string>"))
    }

    @Test("IPv4 validation and WebLogin URL resolution")
    func ipv4AndWebLoginURLValidation() {
        #expect(AppSettings.isValidIPv4("223.5.5.5"))
        #expect(AppSettings.isValidIPv4("10.0.0.1"))
        #expect(!AppSettings.isValidIPv4("256.1.1.1"))
        #expect(!AppSettings.isValidIPv4("1.2.3"))
        #expect(!AppSettings.isValidIPv4("01.2.3.4"))

        var s = AppSettings()
        #expect(s.resolvedWebLoginURL == "https://net.zju.edu.cn")
        s.intlUrl = true
        #expect(s.resolvedWebLoginURL == "https://zjuwlan.intl.zju.edu.cn")
        s.enableCustomUrl = true
        s.customUrl = "https://custom.zju.edu.cn"
        #expect(s.resolvedWebLoginURL == "https://custom.zju.edu.cn")
    }

    @Test("Shell quoting safety")
    func shellQuoting() {
        #expect(ShellRunner.shellQuote("simple") == "'simple'")
        #expect(ShellRunner.shellQuote("a'b") == "'a'\"'\"'b'")
    }

    @Test("Upstream dial-direct-proxy normalization, validation, and CLI args")
    func dialDirectProxyFeature() {
        #expect(AppSettings.normalizeHTTPProxyURL("127.0.0.1:7890") == "http://127.0.0.1:7890")
        #expect(AppSettings.normalizeHTTPProxyURL("http://127.0.0.1:7890") == "http://127.0.0.1:7890")
        #expect(AppSettings.isValidHTTPProxyURL("127.0.0.1:7890"))
        #expect(AppSettings.isValidHTTPProxyURL("http://127.0.0.1:7890"))
        #expect(!AppSettings.isValidHTTPProxyURL("socks5://127.0.0.1:7890"))
        #expect(!AppSettings.isValidHTTPProxyURL("not-a-proxy"))

        let opts = ZjuConnectLaunchOptions(
            protocolName: "atrust",
            username: "u",
            password: "p",
            dialDirectProxy: "http://127.0.0.1:7890"
        )
        let args = opts.buildArguments()
        #expect(args.contains("--dial-direct-proxy"))
        #expect(args.contains("http://127.0.0.1:7890"))
    }

    @Test("System proxy output parsing and backward-compatible settings decode")
    func proxyParsingAndLegacySettingsDecode() throws {
        let block = """
        Enabled: Yes
        Server: 127.0.0.1
        Port: 7890
        Authenticated Proxy Enabled: 0
        """
        let parsed = SystemProxyService.parseProxyBlock(block)
        #expect(parsed.enabled == true)
        #expect(parsed.server == "127.0.0.1")
        #expect(parsed.port == 7890)

        let bypass = SystemProxyService.parseBypassDomains("localhost\n127.0.0.1\n*.local\n")
        #expect(bypass == ["localhost", "127.0.0.1", "*.local"])
        #expect(SystemProxyService.parseBypassDomains("There aren't any bypass domains set on Wi-Fi.").isEmpty)

        // Simulate v1.0.0 JSON missing new v1.1.0 keys
        let legacyJSON = #"{"username":"3200100000","httpPort":11081}"#
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.username == "3200100000")
        #expect(decoded.restorePreviousProxy == true)
        #expect(decoded.enableDialDirectProxy == false)
        #expect(decoded.dialDirectProxy == "")
    }

    @Test("StreamEventParser handles split multi-byte UTF-8 and split prompts")
    func streamParserSplitChunks() {
        let parser = StreamEventParser(tunMode: false)
        // Split Chinese UTF-8 character across chunk boundary
        let chineseBytes = Array("验证码已发送\nPlease enter the ".utf8)
        let part1 = Data(chineseBytes.prefix(4)) // cuts inside 2nd 3-byte Chinese char
        let part2 = Data(chineseBytes.dropFirst(4))
        let part3 = Data("SMS verification code: ".utf8)

        let e1 = parser.feed(part1)
        let e2 = parser.feed(part2)
        let e3 = parser.feed(part3)

        let combinedText = (e1 + e2 + e3).compactMap { ev -> String? in
            if case .output(let s) = ev { return s }
            return nil
        }.joined()
        #expect(combinedText == "验证码已发送\nPlease enter the SMS verification code: ")
        #expect(e3.contains(.smsCodeRequired))
    }

    @Test("LogManager keeps monotonic IDs beyond max cap")
    @MainActor
    func logManagerMonotonicIDs() {
        let log = LogManager()
        defer { try? FileManager.default.removeItem(at: log.logFileURL) }
        for i in 1...2005 {
            log.append("line \(i)", showTimestamp: false)
        }
        #expect(log.entries.count == 2000)
        #expect(log.lastEntryID == 2005)
        let prevID = log.lastEntryID
        log.append("line 2006", showTimestamp: false)
        #expect(log.entries.count == 2000)
        #expect(log.lastEntryID == prevID + 1)
    }

    @Test("UpstreamProxyRelay HTTP CONNECT and plain HTTP request parsing")
    func relayRequestParsing() throws {
        let connectRaw = Data("CONNECT www.bilibili.com:443 HTTP/1.1\r\nHost: www.bilibili.com:443\r\n\r\n".utf8)
        let connectParsed = try #require(UpstreamProxyRelay.parseHTTPProxyRequest(connectRaw))
        #expect(connectParsed.isConnect == true)
        #expect(connectParsed.targetHost == "www.bilibili.com")
        #expect(connectParsed.targetPort == 443)
        #expect(connectParsed.directForwardData.isEmpty)

        let ipv6Raw = Data("CONNECT [::1]:8443 HTTP/1.1\r\nHost: [::1]:8443\r\n\r\n".utf8)
        let ipv6Parsed = try #require(UpstreamProxyRelay.parseHTTPProxyRequest(ipv6Raw))
        #expect(ipv6Parsed.targetHost == "::1")
        #expect(ipv6Parsed.targetPort == 8443)

        let plainRaw = Data("GET http://example.com:8080/hello?x=1 HTTP/1.1\r\nHost: example.com:8080\r\nProxy-Connection: keep-alive\r\n\r\n".utf8)
        let plainParsed = try #require(UpstreamProxyRelay.parseHTTPProxyRequest(plainRaw))
        #expect(plainParsed.isConnect == false)
        #expect(plainParsed.targetHost == "example.com")
        #expect(plainParsed.targetPort == 8080)
        let rewritten = try #require(String(data: plainParsed.directForwardData, encoding: .utf8))
        #expect(rewritten.hasPrefix("GET /hello?x=1 HTTP/1.1\r\n"))
        #expect(rewritten.contains("Connection: keep-alive"))
    }

    @Test("UpstreamProxyRelay end-to-end upstream forwarding and live direct fallback")
    func relayEndToEndFallback() async throws {
        let queue = DispatchQueue(label: "test.relay.e2e")

        // 1. Mock direct target server: replies "DIRECT:<payload>"
        let targetParams = NWParameters.tcp
        targetParams.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let targetListener = try NWListener(using: targetParams)
        let targetPort = try await startListener(targetListener, queue: queue) { conn in
            conn.start(queue: queue)
            conn.receive(minimumIncompleteLength: 1, maximumLength: 1024) { data, _, _, _ in
                let msg = String(data: data ?? Data(), encoding: .utf8) ?? ""
                conn.send(content: Data("DIRECT:\(msg)".utf8), completion: .contentProcessed { _ in
                    conn.cancel()
                })
            }
        }
        defer { targetListener.cancel() }

        // 2. Mock upstream HTTP proxy: accepts CONNECT, replies 200, then "UPSTREAM:<payload>"
        let upstreamParams = NWParameters.tcp
        upstreamParams.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let upstreamListener = try NWListener(using: upstreamParams)
        let upstreamPort = try await startListener(upstreamListener, queue: queue) { conn in
            conn.start(queue: queue)
            conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _, _, _, _ in
                conn.send(content: Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8), completion: .contentProcessed { _ in
                    conn.receive(minimumIncompleteLength: 1, maximumLength: 1024) { data, _, _, _ in
                        let msg = String(data: data ?? Data(), encoding: .utf8) ?? ""
                        conn.send(content: Data("UPSTREAM:\(msg)".utf8), completion: .contentProcessed { _ in
                            conn.cancel()
                        })
                    }
                })
            }
        }

        // 3. Start UpstreamProxyRelay pointing to mock upstream
        let relay = try #require(UpstreamProxyRelay(upstreamURLString: "http://127.0.0.1:\(upstreamPort)"))
        final class StateRecorder: @unchecked Sendable {
            private let lock = NSLock()
            private var _states: [UpstreamRelayState] = []
            func append(_ s: UpstreamRelayState) { lock.withLock { _states.append(s) } }
            var states: [UpstreamRelayState] { lock.withLock { _states } }
        }
        let recorder = StateRecorder()
        relay.onStateChanged = { recorder.append($0) }

        let initialState = try await relay.start()
        defer { relay.stop() }
        #expect(initialState == .upstreamActive)

        // 4. Send request while upstream is alive -> must go through upstream
        let resp1 = try await sendConnectRoundTrip(relayPort: relay.listenPort, targetPort: targetPort, payload: "PING1")
        #expect(resp1.contains("HTTP/1.1 200 Connection Established"))
        #expect(resp1.contains("UPSTREAM:PING1"))

        // 5. Kill mock upstream (simulate closing upstream proxy mid-session)
        upstreamListener.cancel()
        try await Task.sleep(nanoseconds: 150_000_000)

        // 6. Send request while upstream is down -> must seamlessly fall back to direct target
        let resp2 = try await sendConnectRoundTrip(relayPort: relay.listenPort, targetPort: targetPort, payload: "PING2")
        #expect(resp2.contains("HTTP/1.1 200 Connection Established"))
        #expect(resp2.contains("DIRECT:PING2"))
        #expect(relay.currentState == .directFallback)
        #expect(recorder.states.contains(.directFallback))
    }

    private func startListener(
        _ listener: NWListener,
        queue: DispatchQueue,
        onConnection: @escaping @Sendable (NWConnection) -> Void
    ) async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            final class ResumeOnce: @unchecked Sendable {
                private let lock = NSLock()
                private var done = false
                func tryClaim() -> Bool {
                    lock.withLock {
                        if done { return false }
                        done = true
                        return true
                    }
                }
            }
            let once = ResumeOnce()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.tryClaim() {
                        continuation.resume(returning: listener.port?.rawValue ?? 0)
                    }
                case .failed(let err):
                    if once.tryClaim() {
                        continuation.resume(throwing: err)
                    }
                default:
                    break
                }
            }
            listener.newConnectionHandler = onConnection
            listener.start(queue: queue)
        }
    }

    private func sendConnectRoundTrip(relayPort: UInt16, targetPort: UInt16, payload: String) async throws -> String {
        let queue = DispatchQueue(label: "test.relay.client")
        let conn = NWConnection(
            to: .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: relayPort)!),
            using: .tcp
        )
        defer { conn.cancel() }

        return try await withCheckedThrowingContinuation { continuation in
            final class Collector: @unchecked Sendable {
                private let lock = NSLock()
                private var data = Data()
                private var done = false
                func append(_ chunk: Data) -> Data {
                    lock.withLock {
                        data.append(chunk)
                        return data
                    }
                }
                func finishOnce(_ block: () -> Void) {
                    let shouldRun = lock.withLock { () -> Bool in
                        if done { return false }
                        done = true
                        return true
                    }
                    if shouldRun { block() }
                }
            }
            let collector = Collector()

            @Sendable func readLoop() {
                conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { chunk, _, isComplete, error in
                    if let chunk, !chunk.isEmpty {
                        let all = collector.append(chunk)
                        let text = String(data: all, encoding: .utf8) ?? ""
                        if text.contains("UPSTREAM:") || text.contains("DIRECT:") {
                            collector.finishOnce { continuation.resume(returning: text) }
                            return
                        }
                        if text.contains("200 Connection Established\r\n\r\n") && !text.contains(payload) {
                            conn.send(content: Data(payload.utf8), completion: .contentProcessed { _ in
                                readLoop()
                            })
                            return
                        }
                    }
                    if isComplete || error != nil {
                        let text = String(data: collector.append(Data()), encoding: .utf8) ?? ""
                        collector.finishOnce { continuation.resume(returning: text) }
                    } else {
                        readLoop()
                    }
                }
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let req = "CONNECT 127.0.0.1:\(targetPort) HTTP/1.1\r\nHost: 127.0.0.1:\(targetPort)\r\n\r\n"
                    conn.send(content: Data(req.utf8), completion: .contentProcessed { err in
                        if let err {
                            collector.finishOnce { continuation.resume(throwing: err) }
                        } else {
                            readLoop()
                        }
                    })
                case .failed(let err):
                    collector.finishOnce { continuation.resume(throwing: err) }
                default:
                    break
                }
            }
            conn.start(queue: queue)
        }
    }

    @Test("PrivilegedStreamingSession streams stdout, accepts interactive stdin, and stops cleanly via cmd.fifo")
    func streamingSessionLifecycle() async throws {
        let session = try PrivilegedStreamingSession()

        final class SessionRecorder: @unchecked Sendable {
            private let lock = NSLock()
            private var output = ""
            private var exitCode: Int32?
            func append(_ data: Data) {
                if let s = String(data: data, encoding: .utf8) {
                    lock.withLock { output += s }
                }
            }
            func setExit(_ code: Int32) { lock.withLock { exitCode = code } }
            func snapshot() -> (String, Int32?) { lock.withLock { (output, exitCode) } }
        }
        let rec = SessionRecorder()
        session.onOutputData = { rec.append($0) }
        session.onTerminated = { rec.setExit($0) }

        // Child prints prompt, reads one line from stdin, prints echo, then waits for STOP
        try await session.start(
            executablePath: "/bin/zsh",
            arguments: ["-c", "echo 'READY_PROMPT'; read line; echo \"GOT:$line\"; sleep 30"],
            privileged: false
        )

        // Wait for READY_PROMPT
        for _ in 0..<30 {
            if rec.snapshot().0.contains("READY_PROMPT") { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(rec.snapshot().0.contains("READY_PROMPT"))

        // Send interactive input via in.fifo
        session.writeInput("654321\n")
        for _ in 0..<30 {
            if rec.snapshot().0.contains("GOT:654321") { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(rec.snapshot().0.contains("GOT:654321"))

        // Stop cleanly via cmd.fifo
        session.stop(waitForExit: false)
        for _ in 0..<40 {
            if rec.snapshot().1 != nil { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(rec.snapshot().1 != nil)
    }

    @Test("LogManager enforces disk rotation, old file pruning, and line truncation")
    @MainActor
    func logManagerDiskRotationAndPruning() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zjuconnect-logtest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let log = LogManager(
            logsDirectory: tempDir,
            maxEntries: 50,
            maxFileBytes: 1024,      // 1 KB per file
            maxRetainedFiles: 3,     // keep at most 3 files
            maxTotalDiskBytes: 4096,
            maxLineLength: 100
        )

        // Verify overly long line gets truncated
        let longLine = String(repeating: "A", count: 300)
        log.append(longLine, showTimestamp: false)
        #expect(log.entries.last?.text.hasSuffix("... [truncated]") == true)
        #expect((log.entries.last?.text.count ?? 0) < 130)

        // Write ~10 KB to trigger multiple rotations and pruning
        let chunk = String(repeating: "X", count: 80)
        for _ in 0..<120 {
            log.append(chunk, showTimestamp: false)
        }

        #expect(log.entries.count == 50)
        let files = try FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: [.fileSizeKey])
            .filter { $0.pathExtension == "log" }
        #expect(files.count <= 3)
        let totalSize = files.reduce(UInt64(0)) { sum, url in
            let sz = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sum + UInt64(max(0, sz))
        }
        #expect(totalSize <= 4096 + 1024)
    }

    @Test("ZjuConnectController TUN stop(waitForExit: false) retains session until .finished fires")
    func tunControllerAsyncStopFiresFinished() async throws {
        // Create a temporary mock zju-connect script that simulates TUN startup + SIGTERM DNS cleanup.
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zjuconnect-tun-ctrl-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockBin = tempDir.appendingPathComponent("mock-zju-connect.sh")
        let script = """
        #!/bin/zsh
        trap 'echo "CleanDnsServer_WiFi"; echo "Shutdown ZJU-Connect success, Bye~"; exit 0' TERM INT
        echo "VPN client started"
        while true; do sleep 0.2; done
        """
        try script.write(to: mockBin, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockBin.path)

        let controller = ZjuConnectController()
        final class EventBox: @unchecked Sendable {
            private let lock = NSLock()
            private var _ready = false
            private var _finished = false
            private var _output = ""
            func record(_ event: ZjuConnectEvent) {
                lock.withLock {
                    switch event {
                    case .ready: _ready = true
                    case .finished: _finished = true
                    case .output(let s): _output += s
                    default: break
                    }
                }
            }
            func snapshot() -> (ready: Bool, finished: Bool, output: String) {
                lock.withLock { (_ready, _finished, _output) }
            }
        }
        let box = EventBox()
        controller.onEvent = { _, ev in box.record(ev) }

        let opts = ZjuConnectLaunchOptions(
            protocolName: "atrust",
            username: "testuser",
            password: "secret",
            tunMode: true
        )
        try await controller.start(binaryURL: mockBin, options: opts, privilegedForTun: false)

        for _ in 0..<40 {
            if box.snapshot().ready { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(box.snapshot().ready == true)

        // Regression test: previously, stop(waitForExit: false) dropped privilegedSession immediately,
        // deallocating the session before terminationHandler could fire .finished (causing UI hang).
        controller.stop(waitForExit: false)

        for _ in 0..<80 {
            if box.snapshot().finished { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let snap = box.snapshot()
        #expect(snap.finished == true)
        #expect(snap.output.contains("Shutdown ZJU-Connect success"))
    }

    @Test("UpstreamProxyRelay preserves TCP half-close (client FIN before server response)")
    func relayPreservesTCPHalfClose() async throws {
        let queue = DispatchQueue(label: "test.relay.halfclose")

        // Target waits until it receives EOF (FIN) from client, THEN sends its response.
        let targetParams = NWParameters.tcp
        targetParams.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let targetListener = try NWListener(using: targetParams)
        let targetPort = try await startListener(targetListener, queue: queue) { conn in
            conn.start(queue: queue)
            final class BodyBox: @unchecked Sendable {
                private let lock = NSLock()
                private var data = Data()
                func append(_ d: Data) { lock.withLock { data.append(d) } }
                func string() -> String { lock.withLock { String(data: data, encoding: .utf8) ?? "" } }
            }
            let body = BodyBox()
            @Sendable func readUntilEOF() {
                conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { chunk, _, isComplete, _ in
                    if let chunk, !chunk.isEmpty {
                        body.append(chunk)
                    }
                    if isComplete {
                        let reply = "AFTER_HALF_CLOSE:\(body.string())"
                        conn.send(
                            content: Data(reply.utf8),
                            contentContext: .finalMessage,
                            isComplete: true,
                            completion: .contentProcessed { _ in }
                        )
                    } else {
                        readUntilEOF()
                    }
                }
            }
            readUntilEOF()
        }
        defer { targetListener.cancel() }

        // Start relay pointing to an unused port so it immediately runs in direct-fallback mode.
        let relay = try #require(UpstreamProxyRelay(upstreamURLString: "http://127.0.0.1:1"))
        let state = try await relay.start()
        defer { relay.stop() }
        #expect(state == .directFallback)

        let conn = NWConnection(
            to: .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: relay.listenPort)!),
            using: .tcp
        )
        defer { conn.cancel() }

        let response: String = try await withCheckedThrowingContinuation { continuation in
            final class Collector: @unchecked Sendable {
                private let lock = NSLock()
                private var data = Data()
                private var sentPayload = false
                private var done = false
                func append(_ chunk: Data) -> (String, Bool) {
                    lock.withLock {
                        data.append(chunk)
                        return (String(data: data, encoding: .utf8) ?? "", sentPayload)
                    }
                }
                func markSentPayload() -> Bool {
                    lock.withLock {
                        if sentPayload { return false }
                        sentPayload = true
                        return true
                    }
                }
                func currentText() -> String {
                    lock.withLock { String(data: data, encoding: .utf8) ?? "" }
                }
                func finishOnce(_ block: () -> Void) {
                    let run = lock.withLock { () -> Bool in
                        if done { return false }
                        done = true
                        return true
                    }
                    if run { block() }
                }
            }
            let collector = Collector()

            @Sendable func readLoop() {
                conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { chunk, _, isComplete, error in
                    if let chunk, !chunk.isEmpty {
                        let (text, alreadySent) = collector.append(chunk)
                        if text.contains("AFTER_HALF_CLOSE:") {
                            collector.finishOnce { continuation.resume(returning: text) }
                            return
                        }
                        if !alreadySent && text.contains("200 Connection Established\r\n\r\n") && collector.markSentPayload() {
                            // Send payload followed immediately by TCP half-close FIN (.finalMessage)
                            conn.send(
                                content: Data("HALF_CLOSE_BODY".utf8),
                                contentContext: .finalMessage,
                                isComplete: true,
                                completion: .contentProcessed { _ in
                                    readLoop()
                                }
                            )
                            return
                        }
                    }
                    if isComplete || error != nil {
                        collector.finishOnce { continuation.resume(returning: collector.currentText()) }
                    } else {
                        readLoop()
                    }
                }
            }

            conn.stateUpdateHandler = { st in
                switch st {
                case .ready:
                    let req = "CONNECT 127.0.0.1:\(targetPort) HTTP/1.1\r\nHost: 127.0.0.1:\(targetPort)\r\n\r\n"
                    conn.send(content: Data(req.utf8), completion: .contentProcessed { err in
                        if let err {
                            collector.finishOnce { continuation.resume(throwing: err) }
                        } else {
                            readLoop()
                        }
                    })
                case .failed(let err):
                    collector.finishOnce { continuation.resume(throwing: err) }
                default:
                    break
                }
            }
            conn.start(queue: queue)
        }

        #expect(response.contains("AFTER_HALF_CLOSE:HALF_CLOSE_BODY"))
    }

    @Test("macOS netstat default router parser handles optional Expire column and scoped routes")
    func macOSNetstatRouterParsing() {
        let sample = """
        Routing tables

        Internet:
        Destination        Gateway            Flags               Netif Expire
        default            192.168.31.1       UGScg                 en0
        default            10.180.0.1         UGScIg                en5   1163
        default            10.200.0.1         UGScIg                en6      !
        10.180.0/24        link#15            UCS                   en5      !
        """
        #expect(NetworkDetectorService.parseDefaultRouterFromNetstat(sample, device: "en0") == "192.168.31.1")
        #expect(NetworkDetectorService.parseDefaultRouterFromNetstat(sample, device: "en5") == "10.180.0.1")
        #expect(NetworkDetectorService.parseDefaultRouterFromNetstat(sample, device: "en6") == "10.200.0.1")
        #expect(NetworkDetectorService.parseDefaultRouterFromNetstat(sample, device: "en9") == nil)
    }

    @Test("SystemProxyService parses PAC block and decodes legacy ServiceProxyState without PAC fields")
    func pacParsingAndLegacyProxySnapshotDecode() throws {
        let pacOut = """
        URL: http://127.0.0.1:7890/proxy.pac
        Enabled: Yes
        """
        let pac = SystemProxyService.parseAutoProxyBlock(pacOut)
        #expect(pac.enabled == true)
        #expect(pac.url == "http://127.0.0.1:7890/proxy.pac")

        let offOut = "URL: (null)\nEnabled: No\n"
        #expect(SystemProxyService.parseAutoProxyBlock(offOut).enabled == false)

        // Legacy snapshot JSON without autoProxyEnabled / autoProxyURL
        let legacyJSON = """
        {"serviceName":"Wi-Fi","httpEnabled":true,"httpServer":"127.0.0.1","httpPort":7890,"httpsEnabled":true,"httpsServer":"127.0.0.1","httpsPort":7890,"socksEnabled":false,"socksServer":"","socksPort":0,"bypassDomains":["localhost"]}
        """
        let decoded = try JSONDecoder().decode(ServiceProxyState.self, from: Data(legacyJSON.utf8))
        #expect(decoded.httpPort == 7890)
        #expect(decoded.autoProxyEnabled == false)
        #expect(decoded.autoProxyURL == "")
    }

    @Test("Non-TUN ZjuConnectController drains tail pipe output before emitting .finished")
    func nonTunDrainsTailOutputBeforeFinished() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zjuconnect-tail-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockBin = tempDir.appendingPathComponent("fast-fail.sh")
        let script = """
        #!/bin/zsh
        echo "Login FAILED: invalid credentials"
        exit 1
        """
        try script.write(to: mockBin, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockBin.path)

        let controller = ZjuConnectController()
        final class Recorder: @unchecked Sendable {
            private let lock = NSLock()
            private var events: [ZjuConnectEvent] = []
            func append(_ e: ZjuConnectEvent) { lock.withLock { events.append(e) } }
            func all() -> [ZjuConnectEvent] { lock.withLock { events } }
        }
        let rec = Recorder()
        controller.onEvent = { _, ev in rec.append(ev) }

        let opts = ZjuConnectLaunchOptions(protocolName: "atrust", username: "u", password: "p", tunMode: false)
        try await controller.start(binaryURL: mockBin, options: opts)

        for _ in 0..<40 {
            if rec.all().contains(where: { if case .finished = $0 { return true }; return false }) {
                break
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let events = rec.all()
        #expect(events.contains(.loginFailed))
        #expect(events.contains(.finished(1)))
        let loginFailIdx = try #require(events.firstIndex(of: .loginFailed))
        let finishedIdx = try #require(events.firstIndex(of: .finished(1)))
        #expect(loginFailIdx < finishedIdx)
    }

    @Test("ShellRunner stripProxyEnvironment neutralizes proxy env vars for weblogin")
    func stripProxyEnvironment() async {
        let out = await ShellRunner.run(
            executablePath: "/bin/zsh",
            arguments: ["-c", "echo \"NP=$NO_PROXY|np=$no_proxy|HP=$http_proxy|HPS=$HTTPS_PROXY\""],
            timeoutSeconds: 5,
            environmentOverrides: nil,
            stripProxyEnvironment: true
        )
        #expect(out.exitCode == 0)
        #expect(out.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "NP=*|np=*|HP=|HPS=")
    }

    @Test("AutoStartService handles DMG/AppTranslocation paths and BinaryLocator recovers read-only files")
    func autoStartPathResolutionAndWritableRecovery() throws {
        let dmgWithApp = AutoStartService.resolveLaunchExecutablePath(
            currentExecPath: "/Volumes/ZJU Connect for Mac/ZJU Connect for Mac.app/Contents/MacOS/ZJUConnectMac",
            applicationsExists: true
        )
        #expect(dmgWithApp.path == "/Applications/ZJU Connect for Mac.app/Contents/MacOS/ZJUConnectMac")
        #expect(dmgWithApp.isEphemeralWarning == false)

        let translocatedNoApp = AutoStartService.resolveLaunchExecutablePath(
            currentExecPath: "/private/var/folders/xx/AppTranslocation/ABC/d/ZJU Connect for Mac.app/Contents/MacOS/ZJUConnectMac",
            applicationsExists: false
        )
        #expect(translocatedNoApp.isEphemeralWarning == true)

        let normalApp = AutoStartService.resolveLaunchExecutablePath(
            currentExecPath: "/Applications/ZJU Connect for Mac.app/Contents/MacOS/ZJUConnectMac",
            applicationsExists: true
        )
        #expect(normalApp.isEphemeralWarning == false)

        // Verify read-only file inside user-owned dir is recreated as writable with contents preserved
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zjuconnect-perm-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let target = tempDir.appendingPathComponent("client_data.json")
        try Data("{\"device\":\"ok\"}".utf8).write(to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: target.path)
        #expect(FileManager.default.isWritableFile(atPath: target.path) == false)

        BinaryLocator.ensureUserWritableFile(at: target)
        #expect(FileManager.default.isWritableFile(atPath: target.path) == true)
        let restored = try String(contentsOf: target, encoding: .utf8)
        #expect(restored == "{\"device\":\"ok\"}")
    }

    @Test("LogManager redacts home directory paths and CLI password arguments")
    @MainActor
    func logSanitizationRedactsSecretsAndHomePaths() {
        let home = NSHomeDirectory()
        let raw = "Opening \(home)/Library/Application Support/ZJUConnectMac/ZJUVPN.mobileconfig with --password 'super_secret' and -p mypass123"
        let clean = LogManager.sanitize(raw)
        #expect(!clean.contains(home))
        #expect(clean.contains("~/Library/Application Support/ZJUConnectMac/ZJUVPN.mobileconfig"))
        #expect(!clean.contains("super_secret"))
        #expect(!clean.contains("mypass123"))
        #expect(clean.contains("--password [REDACTED]"))
        #expect(clean.contains("-p [REDACTED]"))
    }

    @Test("UpstreamProxyRelay strips Proxy-Authorization and SystemProxyService guards invalid ports")
    func proxySecurityAndInvalidPortSafety() throws {
        let req = "GET http://example.com/path HTTP/1.1\r\nHost: example.com\r\nProxy-Authorization: Basic dXNlcjpwYXNz\r\nConnection: keep-alive\r\nProxy-Connection: keep-alive\r\n\r\n"
        let parsed = try #require(UpstreamProxyRelay.parseHTTPProxyRequest(Data(req.utf8)))
        let forwarded = try #require(String(data: parsed.directForwardData, encoding: .utf8))
        #expect(!forwarded.contains("Proxy-Authorization"))
        #expect(!forwarded.contains("dXNlcjpwYXNz"))
        #expect(!forwarded.contains("Proxy-Connection"))
        // Should not duplicate Connection header when one was already present
        #expect(forwarded.components(separatedBy: "Connection:").count == 2)

        // Malformed out-of-range ports in backup snapshot must never trap UInt16 conversion
        let badSnapshot = SystemProxySnapshot(
            services: [
                ServiceProxyState(
                    serviceName: "Wi-Fi",
                    httpEnabled: true,
                    httpServer: "127.0.0.1",
                    httpPort: 99999,
                    httpsEnabled: true,
                    httpsServer: "127.0.0.1",
                    httpsPort: -5,
                    socksEnabled: true,
                    socksServer: "127.0.0.1",
                    socksPort: 70000,
                    bypassDomains: []
                )
            ]
        )
        #expect(SystemProxyService.isSnapshotProxyAlive(badSnapshot) == false)
    }

    @Test("UpdateCheckService semantic version comparison")
    func updateVersionComparison() {
        #expect(UpdateCheckService.isNewerVersion("v0.2.24-dev", than: "0.2.23-dev") == true)
        #expect(UpdateCheckService.isNewerVersion("v0.2.24-dev", than: "0.2.24-dev") == false)
        #expect(UpdateCheckService.isNewerVersion("v0.2.23-dev", than: "0.2.24-dev") == false)
        #expect(UpdateCheckService.isNewerVersion("v0.2.24", than: "0.2.24-dev") == true)
        #expect(UpdateCheckService.isNewerVersion("v0.2.24-dev", than: "0.2.24") == false)
        #expect(UpdateCheckService.isNewerVersion("v0.3.0-dev", than: "0.2.99") == true)
        #expect(UpdateCheckService.isNewerVersion("v1.0.0", than: "0.9.9-beta") == true)
    }

    @Test("AppSettings appearance and accent color decoding defaults and round-trip")
    func appearanceAndAccentSettingsDecode() throws {
        // Legacy JSON without appearanceMode/accentColorMode/autoCheckUpdates falls back safely
        let legacyJSON = #"{"username":"3200100000"}"#
        let legacy = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        #expect(legacy.appearanceMode == .system)
        #expect(legacy.accentColorMode == .followSystem)
        #expect(legacy.autoCheckUpdates == true)

        var custom = AppSettings()
        custom.appearanceMode = .dark
        custom.accentColorMode = .defaultBlue
        custom.autoCheckUpdates = false
        let encoded = try JSONEncoder().encode(custom)
        let roundTrip = try JSONDecoder().decode(AppSettings.self, from: encoded)
        #expect(roundTrip.appearanceMode == .dark)
        #expect(roundTrip.accentColorMode == .defaultBlue)
        #expect(roundTrip.autoCheckUpdates == false)
    }

    @Test("UpdateCheckService extracts release notes summary cleanly")
    func updateNotesExtraction() {
        let markdown = """
        ## ZJU Connect for Mac v0.2.25-dev (Apple Silicon / arm64)

        > 当前处于开发测试阶段

        ### 更新内容
        - **检查更新增强**：支持启动静默检查与直接下载 `.dmg`
        - **平滑动画**：日志面板展开零跳变

        ### 安装方法
        1. 下载安装包
        """
        let summary = UpdateCheckService.extractReleaseNotesSummary(from: markdown)
        #expect(summary.contains("• 检查更新增强：支持启动静默检查与直接下载 .dmg"))
        #expect(summary.contains("• 平滑动画：日志面板展开零跳变"))
        #expect(!summary.contains("下载安装包"))

        let fallback = UpdateCheckService.extractReleaseNotesSummary(from: "")
        #expect(fallback.contains("GitHub"))
    }

    @Test("WebLoginService maps SSLEOFError, timeout, and tracebacks to concise messages")
    func webLoginFriendlyErrorInterpretation() {
        let sslTraceback = """
        [Init]
        Traceback (most recent call last):
        requests.exceptions.SSLError: HTTPSConnectionPool(host='net.zju.edu.cn', port=443): Max retries exceeded with url: / (Caused by SSLError(SSLEOFError(8, '[SSL: UNEXPECTED_EOF_WHILE_READING]')))
        """
        let alreadyOnlineEnv = WebLoginService.interpretLoginOutput(
            text: sslTraceback,
            exitCode: 1,
            isInternetAvailable: true,
            isZjuWlan: false
        )
        #expect(alreadyOnlineEnv.success == false)
        #expect(alreadyOnlineEnv.friendlyMessage == "当前网络已联网，无需网页认证登录。")
        #expect(!alreadyOnlineEnv.friendlyMessage.contains("Traceback"))
        #expect(alreadyOnlineEnv.rawOutput.contains("SSLEOFError"))

        let offlineEnv = WebLoginService.interpretLoginOutput(
            text: sslTraceback,
            exitCode: 1,
            isInternetAvailable: false,
            isZjuWlan: false
        )
        #expect(offlineEnv.friendlyMessage.contains("无法连接认证门户"))
        #expect(!offlineEnv.friendlyMessage.contains("Traceback"))

        let timeoutRes = WebLoginService.interpretLoginOutput(
            text: "requests.exceptions.ReadTimeout: HTTPSConnectionPool timed out.",
            exitCode: 1
        )
        #expect(timeoutRes.friendlyMessage.contains("超时"))

        let unknownTraceback = WebLoginService.interpretLoginOutput(
            text: "Traceback (most recent call last):\nRuntimeError: boom",
            exitCode: 1
        )
        #expect(unknownTraceback.friendlyMessage == "网页认证登录失败，详情请查看运行日志。")

        let nasRes = WebLoginService.interpretLoginOutput(
            text: #"login:jQuery123({"error":"login_error","error_msg":"Nas type not found."})"#,
            exitCode: 0
        )
        #expect(nasRes.success == false)
        #expect(nasRes.friendlyMessage.contains("切换为 Wi-Fi"))

        let nonCampusEnv = WebLoginService.interpretLoginOutput(
            text: sslTraceback,
            exitCode: 1,
            isInternetAvailable: true,
            isZjuNet: false,
            isZjuWlan: false
        )
        #expect(nonCampusEnv.success == false)
        #expect(nonCampusEnv.friendlyMessage == "当前不是校园网环境，请通过 RVPN 访问校园网。")

        let okRes = WebLoginService.interpretLoginOutput(text: "[Already Online]", exitCode: 0)
        #expect(okRes.success == true)
    }

    @Test("NetworkDetectorService rejects Fake-IP TUN DNS hijack and accepts real ZJU 10.10.x.x answers")
    func zjuDnsAnswerFakeIPRejection() {
        let fakeIPOutput = """
        Server:\t\t10.10.0.21
        Address:\t10.10.0.21#53

        Non-authoritative answer:
        Name:\tdns1.zju.edu.cn
        Address: 198.18.0.42
        """
        #expect(NetworkDetectorService.nslookupHasZjuInternalAnswer(fakeIPOutput) == false)

        let realZjuOutput = """
        Server:\t\t10.10.0.21
        Address:\t10.10.0.21#53

        Name:\tdns1.zju.edu.cn
        Address: 10.10.0.21
        """
        #expect(NetworkDetectorService.nslookupHasZjuInternalAnswer(realZjuOutput) == true)

        let nxDomainOutput = """
        Server:\t\t10.10.0.21
        Address:\t10.10.0.21#53

        ** server can't find dns1.zju.edu.cn: NXDOMAIN
        """
        #expect(NetworkDetectorService.nslookupHasZjuInternalAnswer(nxDomainOutput) == false)
    }

    @Test("NetworkDetectorService classifies redacted macOS 14+ ZJUWLAN and ZJUWLAN-Secure via DHCP + security")
    func redactedWiFiClassification() {
        let campusSummary = """
        <dictionary> {
          IPv4 : <array> {
            0 : <dictionary> {
              0 : 10.97.44.33
            }
            DHCP : <dictionary> {
              yiaddr 10.97.44.33
              domain_name_server (ip_mult): {10.10.0.21, 10.10.2.21}
            }
            Router : 10.97.32.1
          }
          SSID : <redacted>
        }
        """
        #expect(
            NetworkDetectorService.classifyZjuWiFiFromSummary(
                campusSummary,
                security: .none,
                isZjuNetDetected: true
            ) == .zjuWlan
        )
        #expect(
            NetworkDetectorService.classifyZjuWiFiFromSummary(
                campusSummary,
                security: .wpa2Enterprise,
                isZjuNetDetected: true
            ) == .zjuWlanSecure
        )
        // Private dorm router with WPA2 Personal must NOT be misclassified as ZJUWLAN even if bridged on 10.x
        #expect(
            NetworkDetectorService.classifyZjuWiFiFromSummary(
                campusSummary,
                security: .wpa2Personal,
                isZjuNetDetected: true
            ) == .none
        )

        let dormRouterSummary = """
        <dictionary> {
          0 : 192.168.31.105
          Router : 192.168.31.1
          domain_name_server (ip_mult): {192.168.31.1}
          SSID : <redacted>
        }
        """
        #expect(
            NetworkDetectorService.classifyZjuWiFiFromSummary(
                dormRouterSummary,
                security: .none,
                isZjuNetDetected: true
            ) == .none
        )
    }

    @Test("Third-party TUN detection, physical underlay interface, and DNS parsing")
    func thirdPartyTunUnderlayBypassDetection() {
        let tunNetstat = """
        Routing tables

        Internet:
        Destination        Gateway            Flags               Netif Expire
        default            10.131.191.131     UGScg                 en0
        1                  198.18.0.1         UGSc             utun1024
        2/7                198.18.0.1         UGSc             utun1024
        8/5                198.18.0.1         UGSc             utun1024
        128.0/1            198.18.0.1         UGSc             utun1024
        198.18.0.1         198.18.0.1         UH               utun1024
        """
        let ipMap = ["en0": "10.131.191.107", "utun1024": "198.18.0.1"]

        let detected = NetworkInterfaceService.detectActiveThirdPartyTun(
            netstatOutput: tunNetstat,
            ipv4Map: ipMap
        )
        #expect(detected?.interface == "utun1024")
        #expect(detected?.usesFakeIPRange == true)

        let physical = NetworkInterfaceService.detectPhysicalDefaultInterface(
            netstatOutput: tunNetstat,
            ipv4Map: ipMap
        )
        #expect(physical == "en0")

        let cleanNetstat = """
        Internet:
        Destination        Gateway            Flags               Netif Expire
        default            192.168.1.1        UGScg                 en0
        127.0.0.1          127.0.0.1          UH                    lo0
        """
        #expect(NetworkInterfaceService.detectActiveThirdPartyTun(netstatOutput: cleanNetstat, ipv4Map: ["en0": "192.168.1.10"]) == nil)

        #expect(NetworkInterfaceService.parseFirstUsableDNS(from: "10.131.191.131\n") == "10.131.191.131")
        #expect(NetworkInterfaceService.parseFirstUsableDNS(from: "domain_name_server (ip_mult): {198.18.0.2, 127.0.0.1, 10.10.0.21}") == "10.10.0.21")
        #expect(NetworkInterfaceService.parseFirstUsableDNS(from: "198.18.0.2\n127.0.0.1") == nil)
        #expect(NetworkInterfaceService.parseFirstUsableDNS(from: "0.0.0.0, 169.254.10.1, 198.19.0.5, 223.5.5.5") == "223.5.5.5")

        // USB-C Ethernet default route takes precedence over secondary Wi-Fi, and non-Fake-IP TUN is still detected
        let dualNicNetstat = """
        Internet:
        Destination        Gateway            Flags               Netif Expire
        default            10.97.32.1         UGScg                 en7
        default            10.180.0.1         UGScIg                en0
        0/1                172.19.0.1         UGSc                utun5
        128.0/1            172.19.0.1         UGSc                utun5
        """
        let dualIpMap = ["en0": "10.180.1.20", "en7": "10.97.40.12", "utun5": "172.19.0.1"]
        let nonFakeTun = NetworkInterfaceService.detectActiveThirdPartyTun(netstatOutput: dualNicNetstat, ipv4Map: dualIpMap)
        #expect(nonFakeTun?.interface == "utun5")
        #expect(nonFakeTun?.usesFakeIPRange == false)
        #expect(NetworkInterfaceService.detectPhysicalDefaultInterface(netstatOutput: dualNicNetstat, ipv4Map: dualIpMap) == "en7")
    }

    @Test("zju-connect CLI arguments include bind-interface and local-dns-server when set")
    func zjuConnectUnderlayBypassArguments() {
        let opts = ZjuConnectLaunchOptions(
            protocolName: "atrust",
            username: "3200100000",
            password: "secret",
            bindInterface: "en0",
            localDnsServer: "10.131.191.131"
        )
        let args = opts.buildArguments()
        if let bindIdx = args.firstIndex(of: "--bind-interface") {
            #expect(args[bindIdx + 1] == "en0")
        } else {
            Issue.record("Missing --bind-interface argument")
        }
        if let dnsIdx = args.firstIndex(of: "--local-dns-server") {
            #expect(args[dnsIdx + 1] == "10.131.191.131")
        } else {
            Issue.record("Missing --local-dns-server argument")
        }

        let defaultArgs = ZjuConnectLaunchOptions(
            protocolName: "atrust",
            username: "3200100000",
            password: "secret"
        ).buildArguments()
        #expect(!defaultArgs.contains("--bind-interface"))
        #expect(!defaultArgs.contains("--local-dns-server"))
    }

    @Test("UpstreamProxyRelay direct TCP parameters explicitly bypass macOS system proxies")
    func upstreamRelayDirectParametersBypassSystemProxy() {
        let params = UpstreamProxyRelay.makeDirectTCPParameters()
        #expect(params.preferNoProxies == true)
    }

    @Test("UpstreamProxyRelay rejects self-loopback target with 508 Loop Detected")
    func upstreamRelayRejectsSelfLoop() async throws {
        // Point upstream to an unused high port so relay immediately starts in directFallback mode
        let relay = try #require(UpstreamProxyRelay(upstreamURLString: "http://127.0.0.1:1"))
        let state = try await relay.start()
        defer { relay.stop() }
        #expect(state == .directFallback)

        let port = relay.listenPort
        #expect(port > 0)

        let response = try await sendRawLoopbackHTTPRequest(
            port: port,
            request: "CONNECT 127.0.0.1:\(port) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\n\r\n"
        )
        #expect(response.contains("508 Loop Detected"))
    }

    @Test("Audit regression guards: timeout code, PPP options, parenthesized ports, percent-encoding, IPv4, StreamEventParser, and self-export")
    func auditRegressionGuards() async throws {
        // 1. WebLoginService timeout exit code is -2 (not -1)
        let timeoutRes = WebLoginService.interpretLoginOutput(text: "", exitCode: -2)
        #expect(timeoutRes.friendlyMessage.contains("超时"))
        let launchErrRes = WebLoginService.interpretLoginOutput(text: "", exitCode: -1)
        #expect(!launchErrRes.friendlyMessage.contains("超时"))

        // 2. L2TPService ignores commented-out /etc/ppp/options lines
        #expect(L2TPService.parsePPPNoIPSecOptions("# plugin L2TP.ppp\n# l2tpnoipsec\n") == false)
        #expect(L2TPService.parsePPPNoIPSecOptions("plugin L2TP.ppp\nl2tpnoipsec\n") == true)

        // 3. NetworkDetectorService handles hardware port names containing parentheses
        let orderOutput = """
        An asterisk (*) denotes that a network service is disabled.
        (1) USB 10/100/1000 LAN 2
        (Hardware Port: USB 10/100/1000 LAN (2), Device: en7)

        (2) Wi-Fi
        (Hardware Port: Wi-Fi, Device: en0)
        """
        let map = NetworkDetectorService.parseNetworkServiceOrder(orderOutput)
        #expect(map["en7"] == "USB 10/100/1000 LAN 2")
        #expect(map["en0"] == "Wi-Fi")

        // 4. UpstreamProxyRelay preserves percent-encoding & validates IPv6 brackets
        let rawReq = Data("GET http://example.com/a%20b/c%2Fd?q=x%20y HTTP/1.1\r\nHost: example.com\r\n\r\n".utf8)
        let parsed = try #require(UpstreamProxyRelay.parseHTTPProxyRequest(rawReq))
        let forwarded = String(decoding: parsed.directForwardData, as: UTF8.self)
        #expect(forwarded.hasPrefix("GET /a%20b/c%2Fd?q=x%20y HTTP/1.1\r\n"))
        #expect(UpstreamProxyRelay.splitHostPort("[]", defaultPort: 80) == nil)
        #expect(UpstreamProxyRelay.splitHostPort("[::1]:abc", defaultPort: 80) == nil)
        #expect(UpstreamProxyRelay.splitHostPort("[::1]:443", defaultPort: 80)?.1 == 443)

        // 5. AppSettings.isValidIPv4 rejects signed integers
        #expect(AppSettings.isValidIPv4("+1.2.3.4") == false)
        #expect(AppSettings.isValidIPv4("-0.0.0.0") == false)

        // 6. StreamEventParser does not re-fire pre-ready permission/login errors on .ready
        let parser = StreamEventParser(tunMode: true)
        _ = parser.feed(Data("permission denied while probing optional hook\n".utf8))
        let readyEvents = parser.feed(Data("VPN client started\n".utf8))
        #expect(readyEvents.contains(.ready))
        #expect(!readyEvents.contains(.accessDenied))

        // 7. LogManager redacts --password=... and safely handles self-export
        let sanitized = await MainActor.run { LogManager.sanitize("cmd --password=mysecret --ok") }
        #expect(sanitized.contains("mysecret") == false)
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("log-self-export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let manager = await MainActor.run { LogManager(logsDirectory: tmpDir) }
        await MainActor.run { manager.append("self export line") }
        let activeURL = await MainActor.run { manager.logFileURL }
        try await MainActor.run { try manager.export(to: activeURL) }
        #expect(FileManager.default.fileExists(atPath: activeURL.path))
    }

    @Test("StreamEventParser extracts initial and split-chunk updated virtual IPs for TUN DNS hot-sync")
    func streamParserVirtualIPUpdates() {
        let parser = StreamEventParser(tunMode: true)
        let e1 = parser.feed(Data("2026/12/18 18:58:51 Received IP: 10.190.133.161\n".utf8))
        #expect(e1.contains(.virtualIPUpdated("10.190.133.161")))

        // Simulate split chunk right in the middle of the reassigned IP address
        let e2 = parser.feed(Data("2026/12/18 19:29:30 Updated l3-tunnel virtual IP: 10.190.".utf8))
        #expect(!e2.contains(where: { if case .virtualIPUpdated = $0 { return true }; return false }))

        let e3 = parser.feed(Data("161.223\n".utf8))
        #expect(e3.contains(.virtualIPUpdated("10.190.161.223")))

        // Invalid IP is ignored
        let e4 = parser.feed(Data("Updated l3-tunnel virtual IP: 999.999.1.1\n".utf8))
        #expect(!e4.contains(where: { if case .virtualIPUpdated = $0 { return true }; return false }))
    }

    @Test("ZjuConnectLaunchOptions emits --secondary-dns-server when specified and LogManager batches multi-line chunks")
    func secondaryDNSOptionAndLogBatching() async throws {
        let withSecondary = ZjuConnectLaunchOptions(
            protocolName: "atrust",
            username: "testuser",
            password: "secret",
            tunMode: true,
            secondaryDnsServer: NetworkInterfaceService.fallbackPublicDNSServer
        )
        let argsWith = withSecondary.buildArguments()
        if let idx = argsWith.firstIndex(of: "--secondary-dns-server") {
            #expect(idx + 1 < argsWith.count)
            #expect(argsWith[idx + 1] == "223.5.5.5")
        } else {
            Issue.record("Expected --secondary-dns-server flag to be present")
        }

        let withoutSecondary = ZjuConnectLaunchOptions(
            protocolName: "atrust",
            username: "testuser",
            password: "secret",
            tunMode: true
        )
        #expect(!withoutSecondary.buildArguments().contains("--secondary-dns-server"))

        // Batch append a single chunk with more lines than maxEntries
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("log-batch-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let manager = await MainActor.run {
            LogManager(
                logsDirectory: tmpDir,
                maxEntries: 5,
                maxFileBytes: 256,
                maxRetainedFiles: 4,
                maxTotalDiskBytes: 2048,
                maxLineLength: 64
            )
        }
        let burst = (1...12).map { "burst-line-\($0)" }.joined(separator: "\n")
        await MainActor.run { manager.append(burst, showTimestamp: false) }
        let texts = await MainActor.run { manager.entries.map(\.text) }
        let lastID = await MainActor.run { manager.lastEntryID }
        #expect(texts == ["burst-line-8", "burst-line-9", "burst-line-10", "burst-line-11", "burst-line-12"])
        #expect(lastID == 12)
    }
}

private func sendRawLoopbackHTTPRequest(port: UInt16, request: String) async throws -> String {
    try await withCheckedThrowingContinuation { continuation in
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            continuation.resume(throwing: NSError(domain: "CoreTests", code: 1))
            return
        }
        defer { Darwin.close(fd) }

        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr)

        let connectRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connectRes == 0 else {
            continuation.resume(throwing: NSError(domain: "CoreTests", code: 2))
            return
        }

        let payload = Array(request.utf8)
        _ = payload.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, payload.count, 0) }

        var buf = [UInt8](repeating: 0, count: 512)
        let n = Darwin.recv(fd, &buf, buf.count, 0)
        let str = n > 0 ? String(decoding: buf.prefix(n), as: UTF8.self) : ""
        continuation.resume(returning: str)
    }
}
