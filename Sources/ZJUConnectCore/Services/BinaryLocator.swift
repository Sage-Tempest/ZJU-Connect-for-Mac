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

    /// On macOS, if a previous privileged TUN session crashed before `chown` could run,
    /// `client_data.json` or `graph_code.jpg` may remain owned by `root:wheel` (0644).
    /// Because the parent `appSupportDirectory` is user-owned, we can read the contents,
    /// unlink the root-owned file, and recreate a user-owned copy so non-TUN runs stay writable.
    public static func ensureUserWritableFile(at url: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path), !fm.isWritableFile(atPath: url.path) else {
            return
        }
        let existingData = try? Data(contentsOf: url)
        try? fm.removeItem(at: url)
        if let existingData {
            try? existingData.write(to: url, options: .atomic)
        }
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

    public static func locateResource(subpath: String) -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []

        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent(subpath))
        }
        if let execURL = Bundle.main.executableURL {
            let contentsDir = execURL.deletingLastPathComponent().deletingLastPathComponent()
            candidates.append(contentsDir.appendingPathComponent("Resources/\(subpath)"))
        }
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
        candidates.append(cwd.appendingPathComponent("Resources/\(subpath)"))

        for candidate in candidates {
            if fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }
}
