import Foundation

public struct LogEntry: Identifiable, Equatable, Sendable {
    public let id: UInt64
    public let text: String

    public init(id: UInt64, text: String) {
        self.id = id
        self.text = text
    }
}

@MainActor
public final class LogManager: ObservableObject {
    @Published public private(set) var entries: [LogEntry] = []
    @Published public private(set) var lastEntryID: UInt64 = 0
    public private(set) var logFileURL: URL

    public let maxEntries: Int
    public let maxFileBytes: UInt64
    public let maxRetainedFiles: Int
    public let maxTotalDiskBytes: UInt64
    public let maxLineLength: Int

    private let logsDirectory: URL
    private var nextID: UInt64 = 1
    private var currentFileBytes: UInt64 = 0
    private var fileHandle: FileHandle?
    private let timestampFormatter: DateFormatter

    public init(
        logsDirectory: URL = BinaryLocator.logsDirectory,
        maxEntries: Int = 2000,
        maxFileBytes: UInt64 = 5 * 1024 * 1024,       // 5 MB per active log file
        maxRetainedFiles: Int = 10,                   // keep at most 10 files
        maxTotalDiskBytes: UInt64 = 20 * 1024 * 1024, // 20 MB total disk cap
        maxLineLength: Int = 4096
    ) {
        self.logsDirectory = logsDirectory
        self.maxEntries = maxEntries
        self.maxFileBytes = maxFileBytes
        self.maxRetainedFiles = maxRetainedFiles
        self.maxTotalDiskBytes = maxTotalDiskBytes
        self.maxLineLength = maxLineLength

        try? FileManager.default.createDirectory(at: logsDirectory, withIntermediateDirectories: true)

        let tsFormatter = DateFormatter()
        tsFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        self.timestampFormatter = tsFormatter

        self.logFileURL = Self.makeLogFileURL(in: logsDirectory)
        openNewLogFile(at: self.logFileURL)
        pruneOldLogs()
    }

    public var fullLogText: String {
        entries.map(\.text).joined(separator: "\n")
    }

    private static let passwordRedactionRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?:(?<=^)|(?<=\s))(--password|-passwd|-p)(?:=|\s+)('[^']*'|"[^"]*"|\S+)"#
    )

    /// Redacts macOS user home directory names and accidental CLI password arguments before storing/exporting logs.
    public static func sanitize(_ line: String) -> String {
        var result = line
        let homePath = NSHomeDirectory()
        if !homePath.isEmpty && result.contains(homePath) {
            result = result.replacingOccurrences(of: homePath, with: "~")
        }
        if let regex = passwordRedactionRegex {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "$1 [REDACTED]")
        }
        return result
    }

    public func append(_ message: String, showTimestamp: Bool = true) {
        let normalized = message.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .newlines)
        guard !normalized.isEmpty else { return }

        let lines = normalized.components(separatedBy: "\n")
        let timestampPrefix = showTimestamp ? "\(timestampFormatter.string(from: Date())) " : ""
        var newEntries: [LogEntry] = []
        newEntries.reserveCapacity(lines.count)
        var diskChunk = Data()

        for rawLine in lines {
            let sanitized = Self.sanitize(rawLine)
            let safeLine: String
            if sanitized.count > maxLineLength {
                safeLine = String(sanitized.prefix(maxLineLength)) + "... [truncated]"
            } else {
                safeLine = sanitized
            }

            let formatted = showTimestamp ? "\(timestampPrefix)\(safeLine)" : safeLine
            let entry = LogEntry(id: nextID, text: formatted)
            nextID += 1
            newEntries.append(entry)

            if let data = (formatted + "\n").data(using: .utf8) {
                if currentFileBytes + UInt64(diskChunk.count + data.count) > maxFileBytes {
                    if !diskChunk.isEmpty {
                        writeDataWithRotation(diskChunk)
                        diskChunk.removeAll(keepingCapacity: true)
                    }
                    writeDataWithRotation(data)
                } else {
                    diskChunk.append(data)
                }
            }
        }

        if !diskChunk.isEmpty {
            writeDataWithRotation(diskChunk)
        }

        guard let last = newEntries.last else { return }
        if newEntries.count >= maxEntries {
            entries = Array(newEntries.suffix(maxEntries))
        } else {
            var updated = entries
            updated.append(contentsOf: newEntries)
            if updated.count > maxEntries {
                updated.removeFirst(updated.count - maxEntries)
            }
            entries = updated
        }
        lastEntryID = last.id
    }

    public func clear(header: String) {
        entries.removeAll(keepingCapacity: true)
        append(header, showTimestamp: false)
    }

    public func export(to destinationURL: URL) throws {
        try? fileHandle?.synchronize()
        if destinationURL.standardizedFileURL == logFileURL.standardizedFileURL {
            return
        }
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }
        try FileManager.default.copyItem(at: logFileURL, to: destinationURL)
    }

    private func writeDataWithRotation(_ data: Data) {
        if currentFileBytes + UInt64(data.count) > maxFileBytes {
            rotateLogFile()
        }
        try? fileHandle?.write(contentsOf: data)
        currentFileBytes += UInt64(data.count)
    }

    private func rotateLogFile() {
        try? fileHandle?.synchronize()
        try? fileHandle?.close()
        fileHandle = nil

        let nextURL = Self.makeLogFileURL(in: logsDirectory, avoiding: logFileURL)
        self.logFileURL = nextURL
        openNewLogFile(at: nextURL)
        pruneOldLogs()
    }

    private func openNewLogFile(at url: URL) {
        FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        self.fileHandle = try? FileHandle(forWritingTo: url)
        _ = try? self.fileHandle?.seekToEnd()
        self.currentFileBytes = 0
    }

    public func pruneOldLogs() {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: logsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let logFiles = urls.filter { $0.pathExtension == "log" }
        struct FileMeta {
            let url: URL
            let modified: Date
            let size: UInt64
        }

        var metas: [FileMeta] = logFiles.map { url in
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let mod = values?.contentModificationDate ?? .distantPast
            let sz = UInt64(max(0, values?.fileSize ?? 0))
            return FileMeta(url: url, modified: mod, size: sz)
        }

        // Sort newest first
        metas.sort { $0.modified > $1.modified }

        var keptCount = 0
        var keptBytes: UInt64 = 0

        for meta in metas {
            // Always keep the currently active log file
            if meta.url.standardizedFileURL == logFileURL.standardizedFileURL {
                keptCount += 1
                keptBytes += meta.size
                continue
            }

            let overCount = keptCount >= maxRetainedFiles
            let overBytes = keptBytes + meta.size > maxTotalDiskBytes
            if overCount || overBytes {
                try? fm.removeItem(at: meta.url)
            } else {
                keptCount += 1
                keptBytes += meta.size
            }
        }
    }

    private static func makeLogFileURL(in directory: URL, avoiding previous: URL? = nil) -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let baseName = "log_\(formatter.string(from: Date()))"
        var candidate = directory.appendingPathComponent("\(baseName).log")
        if (previous != nil && candidate.standardizedFileURL == previous!.standardizedFileURL)
            || FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(baseName)_\(UUID().uuidString.prefix(4)).log")
        }
        return candidate
    }

    deinit {
        try? fileHandle?.close()
    }
}
