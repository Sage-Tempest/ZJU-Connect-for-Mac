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
    public let logFileURL: URL

    private let maxEntries = 2000
    private var nextID: UInt64 = 1
    private var fileHandle: FileHandle?
    private let timestampFormatter: DateFormatter

    public init() {
        let fileFormatter = DateFormatter()
        fileFormatter.dateFormat = "yyyyMMdd_HHmmss"
        let filename = "log_\(fileFormatter.string(from: Date())).log"
        self.logFileURL = BinaryLocator.logsDirectory.appendingPathComponent(filename)

        let tsFormatter = DateFormatter()
        tsFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        self.timestampFormatter = tsFormatter

        FileManager.default.createFile(atPath: logFileURL.path, contents: nil)
        self.fileHandle = try? FileHandle(forWritingTo: logFileURL)
        _ = try? self.fileHandle?.seekToEnd()
    }

    public var fullLogText: String {
        entries.map(\.text).joined(separator: "\n")
    }

    public func append(_ message: String, showTimestamp: Bool = true) {
        let normalized = message.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .newlines)
        guard !normalized.isEmpty else { return }

        let lines = normalized.components(separatedBy: "\n")
        for line in lines {
            let formatted: String
            if showTimestamp {
                formatted = "\(timestampFormatter.string(from: Date())) \(line)"
            } else {
                formatted = line
            }
            let entry = LogEntry(id: nextID, text: formatted)
            nextID += 1
            entries.append(entry)
            lastEntryID = entry.id

            if let data = (formatted + "\n").data(using: .utf8) {
                try? fileHandle?.write(contentsOf: data)
            }
        }

        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
    }

    public func clear(header: String) {
        entries.removeAll(keepingCapacity: true)
        append(header, showTimestamp: false)
    }

    public func export(to destinationURL: URL) throws {
        try? fileHandle?.synchronize()
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }
        try FileManager.default.copyItem(at: logFileURL, to: destinationURL)
    }

    deinit {
        try? fileHandle?.close()
    }
}
