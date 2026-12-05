import Foundation

public struct ReleaseInfo: Equatable, Sendable, Identifiable {
    public var id: String { tagName }
    public let tagName: String
    public let name: String
    public let body: String
    public let htmlURL: URL
    public let dmgDownloadURL: URL?
    public let dmgFileName: String?
    public let dmgSizeBytes: Int64?
    public let isPrerelease: Bool

    public init(
        tagName: String,
        name: String,
        body: String,
        htmlURL: URL,
        dmgDownloadURL: URL? = nil,
        dmgFileName: String? = nil,
        dmgSizeBytes: Int64? = nil,
        isPrerelease: Bool = false
    ) {
        self.tagName = tagName
        self.name = name
        self.body = body
        self.htmlURL = htmlURL
        self.dmgDownloadURL = dmgDownloadURL
        self.dmgFileName = dmgFileName
        self.dmgSizeBytes = dmgSizeBytes
        self.isPrerelease = isPrerelease
    }
}

public enum UpdateCheckOutcome: Equatable, Sendable {
    case upToDate(current: String, latest: ReleaseInfo)
    case updateAvailable(current: String, latest: ReleaseInfo)
    case failed(String)
}

public enum UpdateCheckService {
    public static let repoOwner = "Sage-Tempest"
    public static let repoName = "ZJU-Connect-for-Mac"
    public static let releasesPageURL = URL(string: "https://github.com/\(repoOwner)/\(repoName)/releases")!

    private struct GitHubAssetDTO: Decodable {
        let name: String
        let size: Int64?
        let browser_download_url: String
    }

    private struct GitHubReleaseDTO: Decodable {
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: String
        let prerelease: Bool?
        let draft: Bool?
        let assets: [GitHubAssetDTO]?
    }

    public static func checkLatestRelease(currentVersion: String) async -> UpdateCheckOutcome {
        let latestURL = URL(string: "https://api.github.com/repos/\(repoOwner)/\(repoName)/releases/latest")!
        let listURL = URL(string: "https://api.github.com/repos/\(repoOwner)/\(repoName)/releases?per_page=1")!

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 12
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        do {
            let (data, status) = try await fetchJSON(from: latestURL, currentVersion: currentVersion, session: session)
            let dto: GitHubReleaseDTO
            if status == 200 {
                dto = try JSONDecoder().decode(GitHubReleaseDTO.self, from: data)
            } else if status == 404 {
                // Fallback when repository only has pre-releases
                let (listData, listStatus) = try await fetchJSON(from: listURL, currentVersion: currentVersion, session: session)
                guard listStatus == 200 else {
                    return .failed(friendlyHTTPError(status: listStatus))
                }
                let list = try JSONDecoder().decode([GitHubReleaseDTO].self, from: listData)
                guard let first = list.first(where: { !($0.draft ?? false) }) else {
                    return .failed("GitHub 仓库暂无已发布的 Release 版本")
                }
                dto = first
            } else {
                return .failed(friendlyHTTPError(status: status))
            }

            let release = mapDTO(dto)
            if isNewerVersion(release.tagName, than: currentVersion) {
                return .updateAvailable(current: currentVersion, latest: release)
            } else {
                return .upToDate(current: currentVersion, latest: release)
            }
        } catch {
            return .failed("无法连接 GitHub 检查更新（\(error.localizedDescription)）")
        }
    }

    private static func fetchJSON(from url: URL, currentVersion: String, session: URLSession) async throws -> (Data, Int) {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("ZJU-Connect-for-Mac/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? -1
        return (data, code)
    }

    private static func mapDTO(_ dto: GitHubReleaseDTO) -> ReleaseInfo {
        let htmlURL = URL(string: dto.html_url) ?? releasesPageURL
        let dmgAsset = dto.assets?.first(where: { $0.name.lowercased().hasSuffix(".dmg") })
        let dmgURL = dmgAsset.flatMap { URL(string: $0.browser_download_url) }
        return ReleaseInfo(
            tagName: dto.tag_name,
            name: (dto.name?.isEmpty == false ? dto.name! : dto.tag_name),
            body: dto.body ?? "",
            htmlURL: htmlURL,
            dmgDownloadURL: dmgURL,
            dmgFileName: dmgAsset?.name,
            dmgSizeBytes: dmgAsset?.size,
            isPrerelease: dto.prerelease ?? false
        )
    }

    private static func friendlyHTTPError(status: Int) -> String {
        switch status {
        case 403, 429:
            return "GitHub API 访问频率受限（HTTP \(status)），请稍后再试或直接前往 Releases 页面查看。"
        case 404:
            return "未找到发布记录（HTTP 404）。"
        default:
            return "检查更新失败（GitHub 返回 HTTP \(status)）。"
        }
    }

    /// Parses semantic versions such as `"v0.2.24-dev"`, `"0.2.24"`, `"v1.0.0-beta.2"`
    /// and returns `true` iff `remote` is strictly newer than `current`.
    public static func isNewerVersion(_ remote: String, than current: String) -> Bool {
        let r = parseVersion(remote)
        let c = parseVersion(current)

        let maxCount = max(r.core.count, c.core.count)
        for i in 0..<maxCount {
            let rv = i < r.core.count ? r.core[i] : 0
            let cv = i < c.core.count ? c.core[i] : 0
            if rv != cv {
                return rv > cv
            }
        }

        // Same numeric core: stable release (nil prerelease) is newer than any prerelease (-dev/-beta)
        switch (r.prerelease, c.prerelease) {
        case (nil, nil):
            return false
        case (nil, .some):
            return true
        case (.some, nil):
            return false
        case (.some(let rp), .some(let cp)):
            return comparePrerelease(rp, cp) > 0
        }
    }

    private struct ParsedVersion {
        let core: [Int]
        let prerelease: String?
    }

    private static func parseVersion(_ raw: String) -> ParsedVersion {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        // Strip build metadata (+...)
        if let plusIdx = s.firstIndex(of: "+") {
            s = String(s[..<plusIdx])
        }
        let mainPart: String
        let prerelease: String?
        if let dashIdx = s.firstIndex(of: "-") {
            mainPart = String(s[..<dashIdx])
            let pre = String(s[s.index(after: dashIdx)...]).trimmingCharacters(in: .whitespaces)
            prerelease = pre.isEmpty ? nil : pre
        } else {
            mainPart = s
            prerelease = nil
        }
        let core = mainPart.split(separator: ".").map { Int($0) ?? 0 }
        return ParsedVersion(core: core, prerelease: prerelease)
    }

    private static func comparePrerelease(_ lhs: String, _ rhs: String) -> Int {
        let lParts = lhs.split(separator: ".").map(String.init)
        let rParts = rhs.split(separator: ".").map(String.init)
        let count = max(lParts.count, rParts.count)
        for i in 0..<count {
            if i >= lParts.count { return -1 }
            if i >= rParts.count { return 1 }
            let lp = lParts[i]
            let rp = rParts[i]
            if lp == rp { continue }
            if let li = Int(lp), let ri = Int(rp) {
                return li < ri ? -1 : 1
            }
            return lp.localizedStandardCompare(rp) == .orderedAscending ? -1 : 1
        }
        return 0
    }

    /// Extracts concise, human-readable changelog lines from a GitHub Release markdown body.
    /// Prefers an explicit `更新内容` / `更新日志` / `What's Changed` / `Changelog` section if present,
    /// stripping boilerplate install/checksum sections.
    public static func extractReleaseNotesSummary(from body: String) -> String {
        let normalized = body.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        let sectionKeywords = ["更新内容", "更新日志", "新特性", "变更", "what's changed", "changelog", "release notes"]
        var capturing = false
        var captured: [String] = []

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                let heading = trimmed.drop(while: { $0 == "#" || $0 == " " }).lowercased()
                if capturing {
                    break
                }
                if sectionKeywords.contains(where: { heading.contains($0) }) {
                    capturing = true
                    continue
                }
            } else if capturing {
                if !trimmed.isEmpty {
                    captured.append(cleanMarkdownLine(trimmed))
                }
            }
        }

        if !captured.isEmpty {
            return captured.joined(separator: "\n")
        }

        // Fallback: take first meaningful lines (skipping top title / blockquote / code fences)
        var fallback: [String] = []
        var inCodeBlock = false
        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCodeBlock.toggle()
                continue
            }
            if inCodeBlock || trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix(">") {
                continue
            }
            fallback.append(cleanMarkdownLine(trimmed))
            if fallback.count >= 8 { break }
        }

        return fallback.isEmpty ? "暂无详细更新说明，可点击下方按钮前往 GitHub 查看完整 Release 信息。" : fallback.joined(separator: "\n")
    }

    private static func cleanMarkdownLine(_ line: String) -> String {
        var s = line
        if s.hasPrefix("- ") || s.hasPrefix("* ") {
            s = "• " + s.dropFirst(2)
        }
        s = s.replacingOccurrences(of: "**", with: "")
        s = s.replacingOccurrences(of: "__", with: "")
        s = s.replacingOccurrences(of: "`", with: "")
        return s
    }
}
