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
        timeoutSeconds: Double? = nil
    ) async -> CommandOutput {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executablePath)
                process.arguments = arguments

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
                    state.setOut(outPipe.fileHandleForReading.readDataToEndOfFile())
                    readGroup.leave()
                }

                readGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    state.setErr(errPipe.fileHandleForReading.readDataToEndOfFile())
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
/// using private FIFOs and a log file, requiring only ONE macOS administrator authorization
/// prompt on start and ZERO prompts on stop, while supporting real-time stdout streaming
/// and interactive stdin (SMS/captcha/randcode).
public final class PrivilegedStreamingSession: @unchecked Sendable {
    private let sessionDir: URL
    private let stdinFifoURL: URL
    private let cmdFifoURL: URL
    private let outLogURL: URL
    private let exitMarkerURL: URL
    private let wrapperScriptURL: URL

    private let lock = NSLock()
    private var stdinWriteFD: Int32 = -1
    private var cmdWriteFD: Int32 = -1
    private var monitorTimer: DispatchSourceTimer?
    private var logReadOffset: UInt64 = 0
    private var isStarted = false
    private var isStopped = false
    private var didReportExit = false

    public var onOutputData: (@Sendable (Data) -> Void)?
    public var onTerminated: (@Sendable (Int32) -> Void)?

    public init() throws {
        let base = FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("zjuconnect-tun-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        self.sessionDir = dir
        self.stdinFifoURL = dir.appendingPathComponent("in.fifo")
        self.cmdFifoURL = dir.appendingPathComponent("cmd.fifo")
        self.outLogURL = dir.appendingPathComponent("out.log")
        self.exitMarkerURL = dir.appendingPathComponent("exit.code")
        self.wrapperScriptURL = dir.appendingPathComponent("runner.sh")

        guard mkfifo(stdinFifoURL.path, 0o600) == 0,
              mkfifo(cmdFifoURL.path, 0o600) == 0 else {
            try? FileManager.default.removeItem(at: dir)
            throw NSError(domain: "PrivilegedStreamingSession", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "无法创建 IPC 命名管道"
            ])
        }
        FileManager.default.createFile(atPath: outLogURL.path, contents: nil, attributes: [.posixPermissions: 0o644])
    }

    public func start(executablePath: String, arguments: [String]) async throws {
        let quotedCmd = ([executablePath] + arguments).map { ShellRunner.shellQuote($0) }.joined(separator: " ")

        // Background supervisor runs as root: starts child with stdin=in.fifo, stdout+stderr=out.log,
        // listens on cmd.fifo for "STOP", forwards SIGTERM -> SIGKILL cleanly, records exit status,
        // and cleans up sessionDir after a short grace window if the app already exited.
        let wrapperScript = """
        #!/bin/zsh
        set +e
        SESSION_DIR=\(ShellRunner.shellQuote(sessionDir.path))
        IN_FIFO=\(ShellRunner.shellQuote(stdinFifoURL.path))
        CMD_FIFO=\(ShellRunner.shellQuote(cmdFifoURL.path))
        OUT_LOG=\(ShellRunner.shellQuote(outLogURL.path))
        EXIT_FILE=\(ShellRunner.shellQuote(exitMarkerURL.path))

        \(quotedCmd) < "$IN_FIFO" >> "$OUT_LOG" 2>&1 &
        CHILD_PID=$!

        (
          while IFS= read -r line; do
            if [ "$line" = "STOP" ]; then
              kill -TERM "$CHILD_PID" 2>/dev/null
              for i in 1 2 3 4 5 6 7 8 9 10; do
                kill -0 "$CHILD_PID" 2>/dev/null || break
                sleep 0.15
              done
              kill -KILL "$CHILD_PID" 2>/dev/null
              break
            fi
          done < "$CMD_FIFO"
        ) &
        WATCH_PID=$!

        wait "$CHILD_PID"
        STATUS=$?
        kill "$WATCH_PID" 2>/dev/null
        echo "$STATUS" > "$EXIT_FILE"
        sleep 2
        rm -rf "$SESSION_DIR" 2>/dev/null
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

        lock.withLock {
            self.stdinWriteFD = inFD
            self.cmdWriteFD = cmdFD
        }

        let launchCmd = "nohup /bin/zsh \(ShellRunner.shellQuote(wrapperScriptURL.path)) >/dev/null 2>&1 &"
        let result = await ShellRunner.runPrivilegedShellScript(
            launchCmd,
            prompt: "ZJU Connect for Mac 需要管理员权限以启用 TUN 虚拟网卡和系统路由。"
        )

        if result.exitCode != 0 {
            closeDescriptors()
            cleanupFiles()
            let errMsg = result.stderr.isEmpty ? "管理员授权被取消或失败" : result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw NSError(domain: "PrivilegedStreamingSession", code: Int(result.exitCode), userInfo: [
                NSLocalizedDescriptionKey: errMsg
            ])
        }

        lock.withLock {
            self.isStarted = true
        }
        startMonitoring()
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

    public func stop(waitForExit: Bool = false) {
        let fd: Int32 = lock.withLock {
            if isStopped { return -1 }
            isStopped = true
            return cmdWriteFD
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
            // Wait up to 1.8s synchronously during app termination so root child exits cleanly
            let deadline = Date().addingTimeInterval(1.8)
            while Date() < deadline {
                if FileManager.default.fileExists(atPath: exitMarkerURL.path) {
                    break
                }
                Thread.sleep(forTimeInterval: 0.08)
            }
        }
    }

    private func startMonitoring() {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
        timer.schedule(deadline: .now(), repeating: .milliseconds(120))
        timer.setEventHandler { [weak self] in
            self?.pollLogAndStatus()
        }
        lock.withLock {
            self.monitorTimer = timer
        }
        timer.resume()
    }

    private func pollLogAndStatus() {
        if let fh = try? FileHandle(forReadingFrom: outLogURL) {
            defer { try? fh.close() }
            do {
                try fh.seek(toOffset: logReadOffset)
                let newData = fh.readDataToEndOfFile()
                if !newData.isEmpty {
                    logReadOffset += UInt64(newData.count)
                    onOutputData?(newData)
                }
            } catch {
                // Ignore transient seek errors
            }
        }

        if FileManager.default.fileExists(atPath: exitMarkerURL.path) {
            if let fh = try? FileHandle(forReadingFrom: outLogURL) {
                defer { try? fh.close() }
                if (try? fh.seek(toOffset: logReadOffset)) != nil {
                    let tail = fh.readDataToEndOfFile()
                    if !tail.isEmpty {
                        logReadOffset += UInt64(tail.count)
                        onOutputData?(tail)
                    }
                }
            }

            let statusText = (try? String(contentsOf: exitMarkerURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "0"
            let code = Int32(statusText) ?? 0

            let shouldNotify: Bool = lock.withLock {
                if didReportExit { return false }
                didReportExit = true
                monitorTimer?.cancel()
                monitorTimer = nil
                return true
            }

            closeDescriptors()
            if shouldNotify {
                onTerminated?(code)
            }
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
        let started = lock.withLock { isStarted }
        stop(waitForExit: false)
        lock.withLock {
            monitorTimer?.cancel()
            monitorTimer = nil
        }
        closeDescriptors()
        // If root supervisor was never launched, clean up immediately;
        // otherwise let runner.sh delete sessionDir after wait finishes so STOP is never lost.
        if !started {
            cleanupFiles()
        }
    }
}
