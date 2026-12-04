import Foundation

public enum BinaryLocator {
    public static var appSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("ZJUConnectMac", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static var logsDirectory: URL {
        let dir = appSupportDirectory.appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static var clientDataFileURL: URL {
        appSupportDirectory.appendingPathComponent("client_data.json")
    }

    public static var graphCodeFileURL: URL {
        appSupportDirectory.appendingPathComponent("graph_code.jpg")
    }

    public static func locateBinary(named name: String) -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []

        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("Binaries/\(name)"))
            candidates.append(resURL.appendingPathComponent(name))
        }

        if let execURL = Bundle.main.executableURL {
            let contentsDir = execURL.deletingLastPathComponent().deletingLastPathComponent()
            candidates.append(contentsDir.appendingPathComponent("Resources/Binaries/\(name)"))
            candidates.append(execURL.deletingLastPathComponent().appendingPathComponent(name))
        }

        // Development fallback (running from SwiftPM workspace)
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
        candidates.append(cwd.appendingPathComponent("Resources/Binaries/\(name)"))

        for candidate in candidates {
            if fm.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }
}
