import Foundation
import Network
import Darwin

private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var triggered = false

    func tryClaim() -> Bool {
        lock.withLock {
            if triggered { return false }
            triggered = true
            return true
        }
    }
}

public enum UpstreamRelayState: Equatable, Sendable {
    case upstreamActive
    case directFallback
}

public struct ParsedProxyRequest: Equatable, Sendable {
    public let isConnect: Bool
    public let targetHost: String
    public let targetPort: UInt16
    public let directForwardData: Data
}

/// A lightweight local HTTP proxy relay (`127.0.0.1:<ephemeral>`) placed between `zju-connect --dial-direct-proxy`
/// and a user's upstream HTTP proxy (such as `127.0.0.1:7890`).
///
/// - When the upstream proxy is reachable, requests are forwarded transparently to it.
/// - When the upstream proxy is down or closed mid-session, requests seamlessly fall back to
///   direct TCP connections (no RVPN reconnect required), and `onStateChanged` fires so the UI
///   can notify the user immediately.
/// - When the upstream proxy comes back online, traffic automatically switches back to it.
public final class UpstreamProxyRelay: @unchecked Sendable {
    public let upstreamHost: String
    public let upstreamPort: UInt16
    public var upstreamDisplayAddress: String { "\(upstreamHost):\(upstreamPort)" }

    private let queue = DispatchQueue(label: "com.zjuconnect.mac.upstream-relay", qos: .userInitiated)
    private let probeQueue = DispatchQueue(label: "com.zjuconnect.mac.upstream-probe", qos: .utility)
    private let lock = NSLock()
    private var listener: NWListener?
    private var monitorTimer: DispatchSourceTimer?
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private var lastFallbackProbeTime: Date = .distantPast
    private var _listenPort: UInt16 = 0
    private var _state: UpstreamRelayState?
    private var isStopped = false

    public var onStateChanged: (@Sendable (UpstreamRelayState) -> Void)?

    public var listenPort: UInt16 {
        lock.withLock { _listenPort }
    }

    public var currentState: UpstreamRelayState? {
        lock.withLock { _state }
    }

    public var relayProxyURL: String {
        "http://127.0.0.1:\(listenPort)"
    }

    public init?(upstreamURLString: String) {
        let normalized = AppSettings.normalizeHTTPProxyURL(upstreamURLString)
        guard let url = URL(string: normalized),
              let host = url.host, !host.isEmpty,
              let port = url.port, (1...65535).contains(port) else {
            return nil
        }
        self.upstreamHost = host
        self.upstreamPort = UInt16(port)
    }

    public func start() async throws -> UpstreamRelayState {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)

        let listener = try NWListener(using: params)
        self.lock.withLock {
            self.listener = listener
            self.isStopped = false
        }

        let boundPort: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let once = OnceFlag()

            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let port = listener.port?.rawValue ?? 0
                    guard once.tryClaim() else { return }
                    if port > 0 {
                        continuation.resume(returning: port)
                    } else {
                        continuation.resume(throwing: NSError(
                            domain: "UpstreamProxyRelay",
                            code: 1,
                            userInfo: [NSLocalizedDescriptionKey: "无法获取本地中继监听端口"]
                        ))
                    }
                case .failed(let error):
                    guard once.tryClaim() else { return }
                    continuation.resume(throwing: error)
                case .cancelled:
                    guard once.tryClaim() else { return }
                    continuation.resume(throwing: NSError(
                        domain: "UpstreamProxyRelay",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "本地中继已取消"]
                    ))
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.handleIncomingClient(connection)
            }

            listener.start(queue: queue)
        }

        lock.withLock {
            self._listenPort = boundPort
        }

        // Initial reachability probe
        let reachable = await Self.probeTCP(host: upstreamHost, port: upstreamPort, timeoutMs: 250)
        let initialState: UpstreamRelayState = reachable ? .upstreamActive : .directFallback
        let shouldMonitor: Bool = lock.withLock {
            guard !isStopped else { return false }
            self._state = initialState
            return true
        }
        if shouldMonitor {
            startHealthMonitor()
        }
        return initialState
    }

    public func stop() {
        let (lis, timer, conns) = lock.withLock { () -> (NWListener?, DispatchSourceTimer?, [NWConnection]) in
            isStopped = true
            let l = listener
            let t = monitorTimer
            let c = Array(activeConnections.values)
            listener = nil
            monitorTimer = nil
            activeConnections.removeAll()
            onStateChanged = nil
            return (l, t, c)
        }
        timer?.cancel()
        lis?.cancel()
        for conn in conns {
            conn.stateUpdateHandler = nil
            conn.cancel()
        }
    }

    private func trackConnection(_ conn: NWConnection) -> Bool {
        lock.withLock {
            guard !isStopped else { return false }
            activeConnections[ObjectIdentifier(conn)] = conn
            return true
        }
    }

    private func closeConnection(_ conn: NWConnection) {
        lock.withLock {
            _ = activeConnections.removeValue(forKey: ObjectIdentifier(conn))
        }
        conn.stateUpdateHandler = nil
        conn.cancel()
    }

    deinit {
        stop()
    }

    // MARK: - Health Monitor

    private func startHealthMonitor() {
        let timer = DispatchSource.makeTimerSource(queue: probeQueue)
        timer.schedule(deadline: .now() + 3.0, repeating: 3.0)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if self.lock.withLock({ self.isStopped }) { return }
            let ok = Self.probeTCPSync(host: self.upstreamHost, port: self.upstreamPort, timeoutMs: 250)
            self.updateState(ok ? .upstreamActive : .directFallback)
        }
        lock.withLock {
            self.monitorTimer = timer
        }
        timer.resume()
    }

    private func updateState(_ newState: UpstreamRelayState) {
        let callback: (@Sendable (UpstreamRelayState) -> Void)? = lock.withLock {
            guard !isStopped else { return nil }
            if _state == newState { return nil }
            _state = newState
            return onStateChanged
        }
        callback?(newState)
    }

    // MARK: - Connection Handling

    private func handleIncomingClient(_ client: NWConnection) {
        guard trackConnection(client) else {
            client.cancel()
            return
        }
        client.start(queue: queue)
        let headerDone = OnceFlag()
        // Prevent slowloris / stuck half-open client sockets from leaking memory or descriptors
        queue.asyncAfter(deadline: .now() + 10.0) { [weak self] in
            if headerDone.tryClaim() {
                if let self {
                    self.closeConnection(client)
                } else {
                    client.cancel()
                }
            }
        }
        readHTTPHeader(from: client, accumulated: Data(), headerDone: headerDone)
    }

    private func readHTTPHeader(from client: NWConnection, accumulated: Data, headerDone: OnceFlag) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self else {
                _ = headerDone.tryClaim()
                client.cancel()
                return
            }
            if error != nil || self.lock.withLock({ self.isStopped }) {
                _ = headerDone.tryClaim()
                self.closeConnection(client)
                return
            }

            var buffer = accumulated
            if let data, !data.isEmpty {
                buffer.append(data)
            }

            let delimiter = Data([13, 10, 13, 10]) // \r\n\r\n
            if buffer.range(of: delimiter) != nil {
                guard headerDone.tryClaim() else { return }
                self.dispatchClientRequest(client: client, rawRequest: buffer)
                return
            }

            if isComplete || buffer.count > 65536 {
                _ = headerDone.tryClaim()
                self.closeConnection(client)
                return
            }

            self.readHTTPHeader(from: client, accumulated: buffer, headerDone: headerDone)
        }
    }

    private func dispatchClientRequest(client: NWConnection, rawRequest: Data) {
        // Fast path: if health monitor knows upstream is down, serve directly without blocking I/O queue,
        // and opportunistically trigger a rate-limited background probe so upstream recovery is still detected fast.
        let (stopped, knownDown, shouldBackgroundProbe): (Bool, Bool, Bool) = lock.withLock {
            if isStopped { return (true, false, false) }
            let down = (_state == .directFallback)
            guard down else { return (false, false, false) }
            let now = Date()
            if now.timeIntervalSince(lastFallbackProbeTime) >= 1.5 {
                lastFallbackProbeTime = now
                return (false, true, true)
            }
            return (false, true, false)
        }
        guard !stopped else {
            closeConnection(client)
            return
        }

        if knownDown {
            if shouldBackgroundProbe {
                probeQueue.async { [weak self] in
                    guard let self, !self.lock.withLock({ self.isStopped }) else { return }
                    if Self.probeTCPSync(host: self.upstreamHost, port: self.upstreamPort, timeoutMs: 120) {
                        self.updateState(.upstreamActive)
                    }
                }
            }
            connectDirectly(client: client, rawRequest: rawRequest)
        } else {
            connectViaUpstream(client: client, rawRequest: rawRequest)
        }
    }

    /// Direct TCP parameters that explicitly bypass macOS system proxies so fallback
    /// connections can never loop back into ZJU Connect's own local HTTP/SOCKS5 proxy.
    public static func makeDirectTCPParameters() -> NWParameters {
        let params = NWParameters.tcp
        params.preferNoProxies = true
        return params
    }

    private func connectViaUpstream(client: NWConnection, rawRequest: Data) {
        guard let port = NWEndpoint.Port(rawValue: upstreamPort) else {
            connectDirectly(client: client, rawRequest: rawRequest)
            return
        }

        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(upstreamHost), port: port)
        let upstream = NWConnection(to: endpoint, using: Self.makeDirectTCPParameters())
        guard trackConnection(upstream) else {
            closeConnection(client)
            upstream.cancel()
            return
        }
        let once = OnceFlag()

        let timeoutMs: Int = (upstreamHost == "127.0.0.1" || upstreamHost.lowercased() == "localhost") ? 350 : 1500
        queue.asyncAfter(deadline: .now() + .milliseconds(timeoutMs)) { [weak self] in
            if once.tryClaim() {
                if let self {
                    self.closeConnection(upstream)
                    self.updateState(.directFallback)
                    self.connectDirectly(client: client, rawRequest: rawRequest)
                } else {
                    upstream.stateUpdateHandler = nil
                    upstream.cancel()
                    client.cancel()
                }
            }
        }

        upstream.stateUpdateHandler = { [weak self] state in
            guard let self else {
                upstream.stateUpdateHandler = nil
                upstream.cancel()
                client.cancel()
                return
            }
            switch state {
            case .ready:
                upstream.stateUpdateHandler = nil
                guard once.tryClaim() else {
                    self.closeConnection(upstream)
                    return
                }
                self.updateState(.upstreamActive)
                upstream.send(content: rawRequest, completion: .contentProcessed { [weak self] sendErr in
                    if sendErr != nil {
                        self?.closeConnection(client) ?? client.cancel()
                        self?.closeConnection(upstream) ?? upstream.cancel()
                        return
                    }
                    if let self {
                        self.bridgeBidirectionally(client, upstream)
                    } else {
                        client.cancel()
                        upstream.cancel()
                    }
                })
            case .failed, .waiting:
                upstream.stateUpdateHandler = nil
                if once.tryClaim() {
                    self.closeConnection(upstream)
                    self.updateState(.directFallback)
                    self.connectDirectly(client: client, rawRequest: rawRequest)
                }
            default:
                break
            }
        }

        upstream.start(queue: queue)
    }

    private func connectDirectly(client: NWConnection, rawRequest: Data) {
        guard let parsed = Self.parseHTTPProxyRequest(rawRequest),
              let nwPort = NWEndpoint.Port(rawValue: parsed.targetPort) else {
            sendErrorAndClose(client, status: "400 Bad Request")
            return
        }

        let lowerHost = parsed.targetHost.lowercased()
        let isLoopbackTarget = (lowerHost == "127.0.0.1" || lowerHost == "localhost" || lowerHost == "::1")
        if isLoopbackTarget && parsed.targetPort == listenPort {
            sendErrorAndClose(client, status: "508 Loop Detected")
            return
        }

        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(parsed.targetHost), port: nwPort)
        let remote = NWConnection(to: endpoint, using: Self.makeDirectTCPParameters())
        guard trackConnection(remote) else {
            closeConnection(client)
            remote.cancel()
            return
        }
        let once = OnceFlag()

        queue.asyncAfter(deadline: .now() + 10.0) { [weak self] in
            if once.tryClaim() {
                if let self {
                    self.closeConnection(remote)
                    self.sendErrorAndClose(client, status: "504 Gateway Timeout")
                } else {
                    remote.stateUpdateHandler = nil
                    remote.cancel()
                    client.cancel()
                }
            }
        }

        remote.stateUpdateHandler = { [weak self] state in
            guard let self else {
                remote.stateUpdateHandler = nil
                remote.cancel()
                client.cancel()
                return
            }
            switch state {
            case .ready:
                remote.stateUpdateHandler = nil
                guard once.tryClaim() else {
                    self.closeConnection(remote)
                    return
                }

                if parsed.isConnect {
                    let okResp = Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8)
                    client.send(content: okResp, completion: .contentProcessed { [weak self] err in
                        if err != nil {
                            self?.closeConnection(client) ?? client.cancel()
                            self?.closeConnection(remote) ?? remote.cancel()
                            return
                        }
                        if !parsed.directForwardData.isEmpty {
                            remote.send(content: parsed.directForwardData, completion: .contentProcessed { [weak self] sendErr in
                                if sendErr != nil {
                                    self?.closeConnection(client) ?? client.cancel()
                                    self?.closeConnection(remote) ?? remote.cancel()
                                    return
                                }
                                if let self {
                                    self.bridgeBidirectionally(client, remote)
                                } else {
                                    client.cancel()
                                    remote.cancel()
                                }
                            })
                        } else if let self {
                            self.bridgeBidirectionally(client, remote)
                        } else {
                            client.cancel()
                            remote.cancel()
                        }
                    })
                } else {
                    remote.send(content: parsed.directForwardData, completion: .contentProcessed { [weak self] sendErr in
                        if sendErr != nil {
                            self?.closeConnection(client) ?? client.cancel()
                            self?.closeConnection(remote) ?? remote.cancel()
                            return
                        }
                        if let self {
                            self.bridgeBidirectionally(client, remote)
                        } else {
                            client.cancel()
                            remote.cancel()
                        }
                    })
                }
            case .waiting(let err):
                // Fail fast on definitive unreachable / refused errors instead of waiting 10s
                if case .posix(let code) = err,
                   code == .ECONNREFUSED || code == .EHOSTUNREACH || code == .ENETUNREACH {
                    remote.stateUpdateHandler = nil
                    if once.tryClaim() {
                        self.closeConnection(remote)
                        self.sendErrorAndClose(client, status: "502 Bad Gateway")
                    }
                }
            case .failed:
                remote.stateUpdateHandler = nil
                if once.tryClaim() {
                    self.closeConnection(remote)
                    self.sendErrorAndClose(client, status: "502 Bad Gateway")
                }
            default:
                break
            }
        }

        remote.start(queue: queue)
    }

    private func sendErrorAndClose(_ client: NWConnection, status: String) {
        let resp = Data("HTTP/1.1 \(status)\r\nConnection: close\r\nContent-Length: 0\r\n\r\n".utf8)
        client.send(content: resp, completion: .contentProcessed { [weak self] _ in
            self?.closeConnection(client) ?? client.cancel()
        })
    }

    private final class BidirectionalCloseState: @unchecked Sendable {
        private let lock = NSLock()
        private var remainingDirections = 2
        private var aborted = false

        func markDirectionFinished() -> Bool {
            lock.withLock {
                if aborted { return false }
                remainingDirections -= 1
                return remainingDirections <= 0
            }
        }

        func markAborted() -> Bool {
            lock.withLock {
                if aborted { return false }
                aborted = true
                return true
            }
        }
    }

    private func bridgeBidirectionally(_ a: NWConnection, _ b: NWConnection) {
        let closeState = BidirectionalCloseState()
        pipeOneWay(from: a, to: b, closeState: closeState)
        pipeOneWay(from: b, to: a, closeState: closeState)
    }

    private func pipeOneWay(from source: NWConnection, to destination: NWConnection, closeState: BidirectionalCloseState) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let relay = self, !relay.lock.withLock({ relay.isStopped }) else {
                if closeState.markAborted() {
                    self?.closeConnection(source) ?? source.cancel()
                    self?.closeConnection(destination) ?? destination.cancel()
                }
                return
            }

            if let data, !data.isEmpty {
                destination.send(content: data, completion: .contentProcessed { [weak relay] sendError in
                    if sendError != nil {
                        if closeState.markAborted() {
                            relay?.closeConnection(source) ?? source.cancel()
                            relay?.closeConnection(destination) ?? destination.cancel()
                        }
                        return
                    }
                    if isComplete {
                        // Propagate TCP FIN half-close without aborting the reverse direction
                        destination.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak relay] _ in
                            if closeState.markDirectionFinished() {
                                relay?.closeConnection(source) ?? source.cancel()
                                relay?.closeConnection(destination) ?? destination.cancel()
                            }
                        })
                    } else if let relay {
                        relay.pipeOneWay(from: source, to: destination, closeState: closeState)
                    } else if closeState.markAborted() {
                        source.cancel()
                        destination.cancel()
                    }
                })
                return
            }

            if error != nil {
                if closeState.markAborted() {
                    relay.closeConnection(destination)
                    relay.closeConnection(source)
                }
            } else if isComplete {
                destination.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak relay] _ in
                    if closeState.markDirectionFinished() {
                        relay?.closeConnection(source) ?? source.cancel()
                        relay?.closeConnection(destination) ?? destination.cancel()
                    }
                })
            } else {
                relay.pipeOneWay(from: source, to: destination, closeState: closeState)
            }
        }
    }

    // MARK: - HTTP Proxy Request Parsing

    public static func parseHTTPProxyRequest(_ rawData: Data) -> ParsedProxyRequest? {
        let delimiter = Data([13, 10, 13, 10])
        guard let headerEndRange = rawData.range(of: delimiter) else { return nil }
        let headerData = rawData[..<headerEndRange.lowerBound]
        let trailingData = Data(rawData[headerEndRange.upperBound...])

        guard let headerText = String(data: headerData, encoding: .utf8) ?? String(data: headerData, encoding: .isoLatin1) else {
            return nil
        }

        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let target = String(parts[1])
        let version = parts.count >= 3 ? String(parts[2]) : "HTTP/1.1"

        if method == "CONNECT" {
            guard let (host, port) = splitHostPort(target, defaultPort: 443) else { return nil }
            return ParsedProxyRequest(
                isConnect: true,
                targetHost: host,
                targetPort: port,
                directForwardData: trailingData
            )
        }

        // Plain HTTP proxy request: e.g. GET http://example.com:8080/foo?a=1 HTTP/1.1
        var host = ""
        var port: UInt16 = 80
        var originTarget = target

        if let url = URL(string: target), let urlHost = url.host, !urlHost.isEmpty {
            host = urlHost
            if let urlPort = url.port, (1...65535).contains(urlPort) {
                port = UInt16(urlPort)
            } else if url.scheme?.lowercased() == "https" {
                port = 443
            }

            var path = "/"
            if let comps = URLComponents(string: target) {
                path = comps.percentEncodedPath.isEmpty ? "/" : comps.percentEncodedPath
                if let query = comps.percentEncodedQuery, !query.isEmpty {
                    path += "?\(query)"
                }
            } else {
                path = url.path.isEmpty ? "/" : url.path
                if let query = url.query, !query.isEmpty {
                    path += "?\(query)"
                }
            }
            originTarget = path
        } else {
            // Fallback to Host header
            for line in lines.dropFirst() {
                if line.lowercased().hasPrefix("host:") {
                    let hostVal = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    if let hp = splitHostPort(hostVal, defaultPort: 80) {
                        host = hp.0
                        port = hp.1
                    }
                    break
                }
            }
        }

        guard !host.isEmpty else { return nil }

        let hasExplicitConnection = lines.dropFirst().contains { $0.lowercased().hasPrefix("connection:") }
        var rewrittenLines: [String] = ["\(method) \(originTarget) \(version)"]
        for line in lines.dropFirst() {
            let lower = line.lowercased()
            if lower.hasPrefix("proxy-authorization:") {
                // Never leak proxy credentials to origin servers on direct fallback
                continue
            } else if lower.hasPrefix("proxy-connection:") {
                if !hasExplicitConnection {
                    let val = line.dropFirst("proxy-connection:".count).trimmingCharacters(in: .whitespaces)
                    rewrittenLines.append("Connection: \(val)")
                }
            } else {
                rewrittenLines.append(line)
            }
        }

        var forward = Data((rewrittenLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        forward.append(trailingData)

        return ParsedProxyRequest(
            isConnect: false,
            targetHost: host,
            targetPort: port,
            directForwardData: forward
        )
    }

    public static func splitHostPort(_ value: String, defaultPort: UInt16) -> (String, UInt16)? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Handle IPv6 bracketed notation [::1]:443
        if trimmed.hasPrefix("["), let closeBracket = trimmed.firstIndex(of: "]") {
            let host = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeBracket])
            guard !host.isEmpty else { return nil }
            let afterBracket = trimmed[trimmed.index(after: closeBracket)...]
            if afterBracket.isEmpty {
                return (host, defaultPort)
            }
            if afterBracket.hasPrefix(":"), let portNum = UInt16(afterBracket.dropFirst()), portNum > 0 {
                return (host, portNum)
            }
            return nil
        }

        if let colon = trimmed.lastIndex(of: ":") {
            let host = String(trimmed[..<colon])
            let portStr = String(trimmed[trimmed.index(after: colon)...])
            if let portNum = UInt16(portStr), portNum > 0, !host.isEmpty {
                return (host, portNum)
            }
            return nil
        }

        return (trimmed, defaultPort)
    }

    // MARK: - Fast POSIX TCP Probe

    public static func probeTCP(host: String, port: UInt16, timeoutMs: Int = 250) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: probeTCPSync(host: host, port: port, timeoutMs: timeoutMs))
            }
        }
    }

    public static func probeTCPSync(host: String, port: UInt16, timeoutMs: Int = 250) -> Bool {
        var hints = addrinfo(
            ai_flags: 0,
            ai_family: AF_UNSPEC,
            ai_socktype: SOCK_STREAM,
            ai_protocol: IPPROTO_TCP,
            ai_addrlen: 0,
            ai_canonname: nil,
            ai_addr: nil,
            ai_next: nil
        )
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &res) == 0, let first = res else {
            return false
        }
        defer { freeaddrinfo(first) }

        var ptr: UnsafeMutablePointer<addrinfo>? = first
        while let current = ptr {
            let fd = socket(current.pointee.ai_family, current.pointee.ai_socktype, current.pointee.ai_protocol)
            if fd >= 0 {
                defer { close(fd) }
                let flags = fcntl(fd, F_GETFL, 0)
                _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

                let rc = connect(fd, current.pointee.ai_addr, current.pointee.ai_addrlen)
                if rc == 0 {
                    return true
                }
                if errno == EINPROGRESS {
                    var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    let pollRC = poll(&pfd, 1, Int32(max(50, timeoutMs)))
                    if pollRC > 0 {
                        var soError: Int32 = 0
                        var len = socklen_t(MemoryLayout<Int32>.size)
                        if getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &len) == 0 && soError == 0 {
                            return true
                        }
                    }
                }
            }
            ptr = current.pointee.ai_next
        }
        return false
    }
}
