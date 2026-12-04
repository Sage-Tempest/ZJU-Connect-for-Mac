import Foundation

public enum AutoStartService {
    private static let label = "com.zjuconnect.mac.autostart"

    private static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    public static let applicationsExecPath = "/Applications/ZJU Connect for Mac.app/Contents/MacOS/ZJUConnectMac"

    /// Resolves a durable executable path for LaunchAgent. If running from a mounted DMG
    /// (`/Volumes/...`) or macOS App Translocation (`/AppTranslocation/`), prefers the
    /// `/Applications` install if present, and flags whether the path is ephemeral.
    public static func resolveLaunchExecutablePath(
        currentExecPath: String? = Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments.first,
        applicationsExists: Bool = FileManager.default.isExecutableFile(atPath: applicationsExecPath)
    ) -> (path: String, isEphemeralWarning: Bool) {
        let raw = currentExecPath ?? ""
        let isEphemeral = raw.hasPrefix("/Volumes/") || raw.contains("AppTranslocation")
        if isEphemeral && applicationsExists {
            return (applicationsExecPath, false)
        }
        return (raw, isEphemeral)
    }

    @discardableResult
    public static func setEnabled(_ enabled: Bool) -> String? {
        let fm = FileManager.default
        if !enabled {
            try? fm.removeItem(at: plistURL)
            return nil
        }

        let resolved = resolveLaunchExecutablePath()
        guard !resolved.path.isEmpty else { return nil }

        let dir = plistURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [resolved.path, "-s"],
            "RunAtLoad": true,
            "KeepAlive": false,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua"
        ]

        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? data.write(to: plistURL, options: .atomic)
        }

        if resolved.isEphemeralWarning {
            return "提示：当前应用正从临时挂载路径运行，建议将其拖入「应用程序 (/Applications)」文件夹后再重新保存设置，以确保开机自启长期生效。"
        }
        return nil
    }

    public static func isEnabled() -> Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }
}
