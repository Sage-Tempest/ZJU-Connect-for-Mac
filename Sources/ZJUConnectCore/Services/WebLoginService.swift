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
        portalURL: String,
        isInternetAvailable: Bool = false,
        isZjuNet: Bool = true,
        isZjuWlan: Bool = false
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
        return interpretLoginOutput(
            text: text,
            exitCode: output.exitCode,
            isInternetAvailable: isInternetAvailable,
            isZjuNet: isZjuNet,
            isZjuWlan: isZjuWlan
        )
    }

    public static func interpretLoginOutput(
        text: String,
        exitCode: Int32,
        isInternetAvailable: Bool = false,
        isZjuNet: Bool = true,
        isZjuWlan: Bool = false
    ) -> WebLoginResult {
        if text.contains("[Login Successful]") || text.contains("[Already Online]") {
            return WebLoginResult(success: true, rawOutput: text, friendlyMessage: "登录成功！")
        }

        if text.localizedCaseInsensitiveContains("Nas type not found") {
            return WebLoginResult(
                success: false,
                rawOutput: text,
                friendlyMessage: "当前网卡不支持网页认证（如校园有线网）。若同时插着网线和 Wi-Fi，请在主界面的「网络接口」中切换为 Wi-Fi 后重试。"
            )
        }

        if text.localizedCaseInsensitiveContains("dhcp") {
            return WebLoginResult(
                success: false,
                rawOutput: text,
                friendlyMessage: "当前网络不支持网页认证（IP 不在 DHCP 表中），请确认已连入 ZJUWLAN。"
            )
        }

        if text.contains("User not found") || text.contains("Password is error") {
            return WebLoginResult(
                success: false,
                rawOutput: text,
                friendlyMessage: "网络账号或密码错误，请前往「设置 → 通用」检查后重试。"
            )
        }

        let isTimeout = text.contains("ReadTimeout")
            || text.contains("ConnectTimeout")
            || text.localizedCaseInsensitiveContains("timed out")
            || exitCode == -2
        if isTimeout {
            return WebLoginResult(
                success: false,
                rawOutput: text,
                friendlyMessage: "连接认证门户超时，请检查网络后重试。"
            )
        }

        let isConnectionOrSSL = text.contains("SSLEOFError")
            || text.contains("SSLError")
            || text.contains("UNEXPECTED_EOF_WHILE_READING")
            || text.contains("MaxRetryError")
            || text.contains("ConnectionError")
            || text.contains("ConnectionRefusedError")
            || text.contains("NewConnectionError")
            || text.contains("RemoteDisconnected")
        if isConnectionOrSSL {
            let message: String
            if !isZjuNet {
                message = "当前不是校园网环境，请通过 RVPN 访问校园网。"
            } else if isInternetAvailable && !isZjuWlan {
                message = "当前网络已联网，无需网页认证登录。"
            } else {
                message = "无法连接认证门户，请确认已连入 ZJUWLAN，或暂时关闭其他软件的 TUN 虚拟网卡模式。"
            }
            return WebLoginResult(success: false, rawOutput: text, friendlyMessage: message)
        }

        if text.contains("Traceback (most recent call last)") {
            return WebLoginResult(
                success: false,
                rawOutput: text,
                friendlyMessage: "网页认证登录失败，详情请查看运行日志。"
            )
        }

        let msg = text.isEmpty ? "登录失败（进程退出码 \(exitCode)）" : text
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
