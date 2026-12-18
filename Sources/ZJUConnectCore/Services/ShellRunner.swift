import Foundation

public struct CommandOutput: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public var combined: String {
        if stderr.isEmpty { return stdout }
        if stdout.isEmpty { return stderr }
        return stdout + "\n" + stderr
    }
}

public enum ShellRunner {
    public static func shellQuote(_ value: String) -> String {
        if value.isEmpty { return "''" }
        return "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    public static func appleScriptEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    public static func run(
        executablePath: String,
        arguments: [String] = [],
        timeoutSeconds: Double? = nil,
        environmentOverrides: [String: String]? = nil,
        stripProxyEnvironment: Bool = false
    ) async -> CommandOutput {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executablePath)
                process.arguments = arguments

                if stripProxyEnvironment || environmentOverrides != nil {
                    var env = ProcessInfo.processInfo.environment
                    if stripProxyEnvironment {
                        for key in [
                            "http_proxy", "https_proxy", "all_proxy", "ftp_proxy",
                            "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "FTP_PROXY"
                        ] {
                            env.removeValue(forKey: key)
                        }
                        env["NO_PROXY"] = "*"
                        env["no_proxy"] = "*"
                    }
                    if let overrides = environmentOverrides {
                        for (k, v) in overrides {
                            env[k] = v
                        }
                    }
                    process.environment = env
                }

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: CommandOutput(exitCode: -1, stdout: "", stderr: error.localizedDescription))
                    return
                }

                final class RunStateBox: @unchecked Sendable {
                    private let lock = NSLock()
                    private var _didTimeout = false
                    private var _outData = Data()
                    private var _errData = Data()

                    func markTimedOut() { lock.withLock { _didTimeout = true } }
                    func setOut(_ d: Data) { lock.withLock { _outData = d } }
                    func setErr(_ d: Data) { lock.withLock { _errData = d } }
                    func snapshot() -> (timedOut: Bool, out: Data, err: Data) {
                        lock.withLock { (_didTimeout, _outData, _errData) }
                    }
                }

                let state = RunStateBox()
                let timeoutWorkItem = DispatchWorkItem {
                    if process.isRunning {
                        state.markTimedOut()
                        process.terminate()
                        // Escalate to SIGKILL if a hung child ignores SIGTERM so readGroup.wait() never stalls
                        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
                            if process.isRunning {
                                kill(process.processIdentifier, SIGKILL)
                            }
                        }
                    }
                }
                if let timeoutSeconds {
                    DispatchQueue.global(qos: .utility).asyncAfter(
                        deadline: .now() + timeoutSeconds,
                        execute: timeoutWorkItem
                    )
                }

                // Read stdout and stderr concurrently to prevent pipe buffer deadlocks
                let readGroup = DispatchGroup()

                readGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    state.setOut((try? outPipe.fileHandleForReading.readToEnd()) ?? Data())
                    readGroup.leave()
                }

                readGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    state.setErr((try? errPipe.fileHandleForReading.readToEnd()) ?? Data())
                    readGroup.leave()
                }

                readGroup.wait()
                process.waitUntilExit()
                timeoutWorkItem.cancel()

                let snap = state.snapshot()
                let stdout = String(data: snap.out, encoding: .utf8) ?? ""
                let stderr = String(data: snap.err, encoding: .utf8) ?? ""
                let code: Int32 = snap.timedOut ? -2 : process.terminationStatus
                continuation.resume(returning: CommandOutput(exitCode: code, stdout: stdout, stderr: stderr))
            }
        }
    }

    public static func runPrivilegedShellScript(_ script: String, prompt: String? = nil) async -> CommandOutput {
        let escapedScript = appleScriptEscape(script)
        let appleScript: String
        if let prompt {
            let escapedPrompt = appleScriptEscape(prompt)
            appleScript = "do shell script \"\(escapedScript)\" with prompt \"\(escapedPrompt)\" with administrator privileges"
        } else {
            appleScript = "do shell script \"\(escapedScript)\" with administrator privileges"
        }
        return await run(executablePath: "/usr/bin/osascript", arguments: ["-e", appleScript])
    }

    public static func sendIcmpEcho(targetIP: String, timeoutMs: Int = 1000) async -> Bool {
        guard AppSettings.isValidIPv4(targetIP) else { return false }
        let result = await run(
            executablePath: "/sbin/ping",
            arguments: ["-c", "1", "-W", String(max(100, timeoutMs)), targetIP],
            timeoutSeconds: Double(max(timeoutMs, 1000)) / 1000.0 + 1.5
        )
        return result.exitCode == 0
    }
}

/// Manages a root-privileged long-running CLI process (such as `zju-connect --tun-mode`)
/// using private FIFOs and a log file hosted directly inside a single `osascript` privileged
/// session (no broken `nohup &` detachment under macOS `authtrampoline`).
///
/// Requires only ONE macOS administrator authorization prompt on start and ZERO prompts on stop,
/// streams stdout/stderr live, supports interactive stdin (SMS/captcha/randcode), and guarantees
/// clean termination callbacks without ever hanging the UI.
public final class PrivilegedStreamingSession: @unchecked Sendable {
    private let sessionDir: URL
    private let stdinFifoURL: URL
    private let cmdFifoURL: URL
    private let outLogURL: URL
    private let startedMarkerURL: URL
    private let exitMarkerURL: URL
    private let wrapperScriptURL: URL

    private let lock = NSLock()
    private let drainLock = NSLock()
    private let monitorQueue = DispatchQueue(label: "com.zjuconnect.mac.priv-log", qos: .userInitiated)
    private var hostProcess: Process?
    private var stdinWriteFD: Int32 = -1
    private var cmdWriteFD: Int32 = -1
    private var monitorTimer: DispatchSourceTimer?
    private var logReadOffset: UInt64 = 0
    private var isStopped = false
    private var didReportExit = false

    public var onOutputData: (@Sendable (Data) -> Void)?
    public var onTerminated: (@Sendable (Int32) -> Void)?

    public init() throws {
        // Use /tmp instead of per-user /var/folders so root authtrampoline never hits per-user TMPDIR quirks
        let dir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("zjuconnect-tun-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        self.sessionDir = dir
        self.stdinFifoURL = dir.appendingPathComponent("in.fifo")
        self.cmdFifoURL = dir.appendingPathComponent("cmd.fifo")
        self.outLogURL = dir.appendingPathComponent("out.log")
        self.startedMarkerURL = dir.appendingPathComponent("started.flag")
        self.exitMarkerURL = dir.appendingPathComponent("exit.code")
        self.wrapperScriptURL = dir.appendingPathComponent("runner.sh")

        guard mkfifo(stdinFifoURL.path, 0o600) == 0,
              mkfifo(cmdFifoURL.path, 0o600) == 0 else {
            try? FileManager.default.removeItem(at: dir)
            throw NSError(domain: "PrivilegedStreamingSession", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "无法创建 IPC 命名管道"
            ])
        }
        FileManager.default.createFile(atPath: outLogURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
    }

    public func start(executablePath: String, arguments: [String], privileged: Bool = true) async throws {
        let quotedCmd = ([executablePath] + arguments).map { ShellRunner.shellQuote($0) }.joined(separator: " ")
        let uid = getuid()
        let gid = getgid()

        // Runs in the foreground of the authorized osascript session so macOS authtrampoline
        // never reaps the child prematurely. Writes started.flag immediately upon root execution,
        // streams child stdout+stderr to out.log, listens on cmd.fifo for STOP, and fixes ownership
        // of client_data.json / graph_code.jpg so non-TUN runs stay writable.
        let wrapperScript = """
        #!/bin/zsh
        set +e
        SESSION_DIR=\(ShellRunner.shellQuote(sessionDir.path))
        IN_FIFO=\(ShellRunner.shellQuote(stdinFifoURL.path))
        CMD_FIFO=\(ShellRunner.shellQuote(cmdFifoURL.path))
        OUT_LOG=\(ShellRunner.shellQuote(outLogURL.path))
        STARTED_FILE=\(ShellRunner.shellQuote(startedMarkerURL.path))
        EXIT_FILE=\(ShellRunner.shellQuote(exitMarkerURL.path))
        APP_SUPPORT=\(ShellRunner.shellQuote(BinaryLocator.appSupportDirectory.path))

        echo "$$" > "$STARTED_FILE"
        rm -f "$0" 2>/dev/null || true

        unset http_proxy https_proxy all_proxy ftp_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY FTP_PROXY
        \(quotedCmd) < "$IN_FIFO" >> "$OUT_LOG" 2>&1 &
        CHILD_PID=$!

        (
          while IFS= read -r line; do
            if [ "$line" = "STOP" ]; then
              kill -TERM "$CHILD_PID" 2>/dev/null
              for i in $(seq 1 20); do
                kill -0 "$CHILD_PID" 2>/dev/null || break
                sleep 0.2
              done
              kill -KILL "$CHILD_PID" 2>/dev/null
              break
            elif [[ "$line" == SYNC_DNS\\ * ]]; then
              typeset -a parts=(${=line})
              OLD_DNS="${parts[2]}"
              NEW_DNS="${parts[3]}"
              if [[ "$OLD_DNS" =~ '^[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+$' ]] && [[ "$NEW_DNS" =~ '^[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+$' ]]; then
                /usr/sbin/networksetup -listallnetworkservices 2>/dev/null | tail -n +2 | while IFS= read -r svc; do
                  [ -z "$svc" ] && continue
                  [[ "$svc" == \\** ]] && continue
                  typeset -a cur_dns=(${(f)"$(/usr/sbin/networksetup -getdnsservers "$svc" 2>/dev/null)"})
                  matched=0
                  typeset -a new_dns=()
                  for d in "${cur_dns[@]}"; do
                    if [ "$d" = "$OLD_DNS" ]; then
                      new_dns+=("$NEW_DNS")
                      matched=1
                    elif [[ "$d" =~ '^[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+$' ]] || [[ "$d" == *:* ]]; then
                      new_dns+=("$d")
                    fi
                  done
                  if [ "$matched" -eq 1 ] && [ "${#new_dns[@]}" -gt 0 ]; then
                    /usr/sbin/networksetup -setdnsservers "$svc" "${new_dns[@]}" >/dev/null 2>&1 || true
                  fi
                done
                /usr/bin/dscacheutil -flushcache 2>/dev/null || true
              fi
            fi
          done < "$CMD_FIFO"
        ) &
        WATCH_PID=$!

        wait "$CHILD_PID"
        STATUS=$?
        kill "$WATCH_PID" 2>/dev/null
        chown \(uid):\(gid) "$APP_SUPPORT/client_data.json" "$APP_SUPPORT/graph_code.jpg" 2>/dev/null || true
        echo "$STATUS" > "$EXIT_FILE"
        exit $STATUS
        """

        try wrapperScript.write(to: wrapperScriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: wrapperScriptURL.path)

        let inFD = open(stdinFifoURL.path, O_RDWR | O_NONBLOCK)
        let cmdFD = open(cmdFifoURL.path, O_RDWR | O_NONBLOCK)
        guard inFD >= 0, cmdFD >= 0 else {
            if inFD >= 0 { close(inFD) }
            if cmdFD >= 0 { close(cmdFD) }
            cleanupFiles()
            throw NSError(domain: "PrivilegedStreamingSession", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "无法打开 IPC 通道"
            ])
        }
        // Prevent SIGPIPE from killing the host process if child exits mid-write on Darwin
        _ = fcntl(inFD, F_SETNOSIGPIPE, 1)
        _ = fcntl(cmdFD, F_SETNOSIGPIPE, 1)

        lock.withLock {
            self.stdinWriteFD = inFD
            self.cmdWriteFD = cmdFD
        }

        let proc = Process()
        let errPipe = Pipe()
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe

        if privileged {
            let launchCmd = "/bin/zsh \(ShellRunner.shellQuote(wrapperScriptURL.path))"
            let escapedCmd = ShellRunner.appleScriptEscape(launchCmd)
            let escapedPrompt = ShellRunner.appleScriptEscape("ZJU Connect for Mac 需要管理员权限以启用 TUN 虚拟网卡和系统路由。")
            let appleScript = "do shell script \"\(escapedCmd)\" with prompt \"\(escapedPrompt)\" with administrator privileges"
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", appleScript]
        } else {
            proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
            proc.arguments = [wrapperScriptURL.path]
        }

        final class StartGate: @unchecked Sendable {
            private let lock = NSLock()
            private var completed = false
            private var stderrText = ""
            func appendErr(_ s: String) {
                lock.withLock {
                    if stderrText.count < 8192 {
                        stderrText += String(s.prefix(8192 - stderrText.count))
                    }
                }
            }
            func getErr() -> String { lock.withLock { stderrText } }
            func tryComplete() -> Bool {
                lock.withLock {
                    if completed { return false }
                    completed = true
                    return true
                }
            }
        }
        let startGate = StartGate()

        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            if let s = String(data: data, encoding: .utf8) {
                startGate.appendErr(s)
            }
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            proc.terminationHandler = { [weak self] finishedProc in
                errPipe.fileHandleForReading.readabilityHandler = nil
                if let remainingErr = try? errPipe.fileHandleForReading.readToEnd(),
                   !remainingErr.isEmpty,
                   let text = String(data: remainingErr, encoding: .utf8) {
                    startGate.appendErr(text)
                }

                // If host process exited BEFORE runner.sh wrote started.flag, user cancelled auth or launch failed.
                // Resume continuation BEFORE checking `self` so early deallocation can never leak the continuation.
                if startGate.tryComplete() {
                    self?.drainOutLog()
                    let rawErr = startGate.getErr().trimmingCharacters(in: .whitespacesAndNewlines)
                    let msg: String
                    if rawErr.contains("-128") || rawErr.localizedCaseInsensitiveContains("cancel") {
                        msg = "已取消管理员授权"
                    } else if !rawErr.isEmpty {
                        msg = rawErr
                    } else {
                        msg = "管理员授权失败或进程意外退出（退出码 \(finishedProc.terminationStatus)）"
                    }
                    self?.closeDescriptors()
                    self?.cleanupFiles()
                    continuation.resume(throwing: NSError(domain: "PrivilegedStreamingSession", code: Int(finishedProc.terminationStatus), userInfo: [
                        NSLocalizedDescriptionKey: msg
                    ]))
                    return
                }

                guard let self else { return }

                // Normal post-start exit: drain log & notify termination cleanly
                self.handleFinalExit(fallbackStatus: finishedProc.terminationStatus)
            }

            do {
                try proc.run()
            } catch {
                if startGate.tryComplete() {
                    self.closeDescriptors()
                    self.cleanupFiles()
                    continuation.resume(throwing: error)
                }
                return
            }

            self.lock.withLock {
                self.hostProcess = proc
            }

            // Poll for started.flag (appears immediately once user approves Touch ID / password)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self else { return }
                while proc.isRunning {
                    if FileManager.default.fileExists(atPath: self.startedMarkerURL.path) {
                        if startGate.tryComplete() {
                            self.startMonitoring()
                            continuation.resume(returning: ())
                        }
                        return
                    }
                    Thread.sleep(forTimeInterval: 0.08)
                }
            }
        }
    }

    public func writeInput(_ text: String) {
        let fd = lock.withLock { stdinWriteFD }
        guard fd >= 0 else { return }
        let data = Data(text.utf8)
        data.withUnsafeBytes { rawBuffer in
            if let baseAddress = rawBuffer.baseAddress {
                _ = write(fd, baseAddress, rawBuffer.count)
            }
        }
    }

    /// Sends a single-line control command (e.g. `SYNC_DNS <oldIP> <newIP>`) to the privileged
    /// wrapper script via `cmd.fifo` without requiring another admin prompt.
    public func sendControlCommand(_ command: String) {
        guard !command.contains("\n"), !command.contains("\r"), !command.isEmpty else { return }
        let fd: Int32 = lock.withLock {
            guard !isStopped else { return -1 }
            return cmdWriteFD
        }
        guard fd >= 0 else { return }
        let data = Data((command + "\n").utf8)
        data.withUnsafeBytes { rawBuffer in
            if let baseAddress = rawBuffer.baseAddress {
                _ = write(fd, baseAddress, rawBuffer.count)
            }
        }
    }

    public func stop(waitForExit: Bool = false) {
        let (alreadyStopped, fd, proc): (Bool, Int32, Process?) = lock.withLock {
            let wasStopped = isStopped
            isStopped = true
            return (wasStopped, wasStopped ? -1 : cmdWriteFD, hostProcess)
        }

        if alreadyStopped && !waitForExit {
            return
        }

        if fd >= 0 {
            let stopBytes = Data("STOP\n".utf8)
            stopBytes.withUnsafeBytes { rawBuffer in
                if let baseAddress = rawBuffer.baseAddress {
                    _ = write(fd, baseAddress, rawBuffer.count)
                }
            }
        }

        if waitForExit {
            let deadline = Date().addingTimeInterval(4.5)
            while Date() < deadline {
                let exited = lock.withLock { didReportExit }
                if exited || !(proc?.isRunning ?? false) {
                    break
                }
                Thread.sleep(forTimeInterval: 0.08)
            }
            if let proc, proc.isRunning {
                proc.terminate()
            }
            handleFinalExit(fallbackStatus: 0)
        } else {
            // Retain `self` in the watchdog so the session stays alive until exit callback completes,
            // guaranteeing onTerminated always fires even if caller drops its reference early.
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5.0) {
                let alreadyDone = self.lock.withLock { self.didReportExit }
                if !alreadyDone {
                    if let p = self.lock.withLock({ self.hostProcess }), p.isRunning {
                        p.terminate()
                    }
                    self.handleFinalExit(fallbackStatus: -1)
                }
            }
        }
    }

    private func startMonitoring() {
        let timer = DispatchSource.makeTimerSource(queue: monitorQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(100))
        timer.setEventHandler { [weak self] in
            self?.drainOutLog()
        }
        lock.withLock {
            self.monitorTimer = timer
        }
        timer.resume()
    }

    private func drainOutLog() {
        let outputChunk: Data? = drainLock.withLock {
            guard let fh = try? FileHandle(forReadingFrom: outLogURL) else { return nil }
            defer { try? fh.close() }
            do {
                let fileSize = try fh.seekToEnd()
                if logReadOffset > fileSize {
                    logReadOffset = 0
                }
                try fh.seek(toOffset: logReadOffset)
                let newData = (try? fh.readToEnd()) ?? Data()
                if !newData.isEmpty {
                    logReadOffset += UInt64(newData.count)
                }

                // Cap /tmp out.log at 10 MB during multi-day TUN sessions.
                // Because runner.sh redirects with `>>` (O_APPEND), truncating to 0 when caught up
                // keeps future root writes seamless at offset 0 without growing /tmp indefinitely.
                let maxTmpLogBytes: UInt64 = 10 * 1024 * 1024
                if logReadOffset >= maxTmpLogBytes,
                   let wf = try? FileHandle(forWritingTo: outLogURL) {
                    defer { try? wf.close() }
                    try? wf.truncate(atOffset: 0)
                    logReadOffset = 0
                }
                return newData.isEmpty ? nil : newData
            } catch {
                return nil
            }
        }
        if let outputChunk {
            let cb = lock.withLock { onOutputData }
            cb?(outputChunk)
        }
    }

    private func handleFinalExit(fallbackStatus: Int32) {
        lock.withLock {
            monitorTimer?.cancel()
            monitorTimer = nil
        }

        drainOutLog()

        let code: Int32
        if let statusText = try? String(contentsOf: exitMarkerURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
           let parsed = Int32(statusText) {
            code = parsed
        } else {
            code = fallbackStatus
        }

        let (shouldNotify, callback): (Bool, (@Sendable (Int32) -> Void)?) = lock.withLock {
            if didReportExit { return (false, nil) }
            didReportExit = true
            hostProcess = nil
            let cb = onTerminated
            onOutputData = nil
            onTerminated = nil
            return (true, cb)
        }

        closeDescriptors()
        cleanupFiles()
        if shouldNotify {
            callback?(code)
        }
    }

    private func closeDescriptors() {
        lock.withLock {
            if stdinWriteFD >= 0 {
                close(stdinWriteFD)
                stdinWriteFD = -1
            }
            if cmdWriteFD >= 0 {
                close(cmdWriteFD)
                cmdWriteFD = -1
            }
        }
    }

    private func cleanupFiles() {
        try? FileManager.default.removeItem(at: sessionDir)
    }

    deinit {
        // Purely synchronous, non-retaining cleanup — NEVER call stop(waitForExit: false) here,
        // because scheduling an asyncAfter capturing `self` inside deinit resurrects a dead object.
        let (fd, timer): (Int32, DispatchSourceTimer?) = lock.withLock {
            let t = monitorTimer
            monitorTimer = nil
            let f = isStopped ? -1 : cmdWriteFD
            isStopped = true
            return (f, t)
        }
        timer?.cancel()
        if fd >= 0 {
            let stopBytes = Data("STOP\n".utf8)
            stopBytes.withUnsafeBytes { rawBuffer in
                if let baseAddress = rawBuffer.baseAddress {
                    _ = write(fd, baseAddress, rawBuffer.count)
                }
            }
        }
        closeDescriptors()
    }
}
