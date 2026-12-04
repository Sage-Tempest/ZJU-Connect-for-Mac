import Foundation

public struct WebLoginResult: Sendable {
    public let success: Bool
    public let rawOutput: String
    public let friendlyMessage: String
}

public enum WebLoginService {
    public static func login(
        binaryURL: URL,
        username: String,
        password: String,
        sourceIP: String,
        portalURL: String
    ) async -> WebLoginResult {
        let ipArg = sourceIP.isEmpty ? "default" : sourceIP
        let output = await ShellRunner.run(
            executablePath: binaryURL.path,
            arguments: [
                "login",
                "-u", username,
                "-p", password,
                "-i", ipArg,
                "--url", portalURL
            ],
            timeoutSeconds: 20,
            stripProxyEnvironment: true
        )

        let text = output.combined.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("[Login Successful]") || text.contains("[Already Online]") {
            return WebLoginResult(success: true, rawOutput: text, friendlyMessage: "登录成功！")
        }

        if text.localizedCaseInsensitiveContains("dhcp") {
            return WebLoginResult(
                success: false,
                rawOutput: text,
                friendlyMessage: "IP 不在 DHCP 表中！\n这通常表明您正在使用不支持网页认证登录的有线网 / ZJUWLAN-Secure\n详细信息为：\n\(text)"
            )
        }

        if text.contains("User not found") || text.contains("Password is error") {
            return WebLoginResult(
                success: false,
                rawOutput: text,
                friendlyMessage: "登录失败！\n请检查设置中的网络账号和密码是否设置正确！\n详细信息为：\n\(text)"
            )
        }

        let msg = text.isEmpty ? "登录失败（进程退出码 \(output.exitCode)）" : text
        return WebLoginResult(success: false, rawOutput: text, friendlyMessage: msg)
    }

    public static func logout(
        binaryURL: URL,
        username: String,
        sourceIP: String,
        portalURL: String
    ) async -> WebLoginResult {
        let ipArg = sourceIP.isEmpty ? "default" : sourceIP
        let output = await ShellRunner.run(
            executablePath: binaryURL.path,
            arguments: [
                "logout",
                "-u", username,
                "-i", ipArg,
                "--url", portalURL
            ],
            timeoutSeconds: 20,
            stripProxyEnvironment: true
        )
        let text = output.combined.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasPythonError = text.contains("Traceback (most recent call last)")
            || text.contains("ConnectionError")
            || text.contains("Timeout")
        let ok = (output.exitCode == 0) && !hasPythonError
        let friendly = ok
            ? "注销成功！"
            : "注销请求失败（退出码 \(output.exitCode)），请检查当前是否连接在校园网认证网络下。"
        return WebLoginResult(success: ok, rawOutput: text, friendlyMessage: friendly)
    }
}
