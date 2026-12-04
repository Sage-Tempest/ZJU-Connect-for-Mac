import Foundation

public struct NetworkDetectResult: Equatable, Sendable {
    public var isDefaultDnsAvailable: Bool = false
    public var isZjuNet: Bool = false
    public var isZjuDnsCorrect: Bool = false
    public var isZjuWlan: Bool = false
    public var isZjuWlanSecure: Bool = false
    public var isZjuLan: Bool = false
    public var zjuLanGateway: String = ""
    public var zjuLanServiceName: String = ""
    public var isInternetAvailable: Bool = false
    public var isProxyEnabled: Bool = false

    public init() {}

    public var diagnosisQueryString: String {
        var parts: [String] = []
        parts.append("dns=\(isDefaultDnsAvailable ? "true" : "false")")
        parts.append("zjunet=\(isZjuNet ? "true" : "false")")
        parts.append("zjudns=\(isZjuDnsCorrect ? "true" : "false")")
        parts.append("zjuwlan=\(isZjuWlan ? "true" : "false")")
        parts.append("zjuwlansecure=\(isZjuWlanSecure ? "true" : "false")")
        if isZjuLan {
            parts.append("zjulan=true")
            parts.append("zjulangateway=\(zjuLanGateway)")
        } else {
            parts.append("zjulan=false")
        }
        parts.append("internet=\(isInternetAvailable ? "true" : "false")")
        parts.append("proxy=\(isProxyEnabled ? "true" : "false")")
        return parts.joined(separator: "&")
    }

    public var diagnosisURLString: String {
        "https://diagnosis.myth.cx/query?\(diagnosisQueryString)"
    }

    public var formattedLogLine: String {
        var segments: [String] = ["网络检测结果"]
        segments.append("默认 DNS 可用：\(isDefaultDnsAvailable ? "是" : "否")")
        segments.append("ZJU 校园网：\(isZjuNet ? "是" : "否")")
        segments.append("ZJU 内网 DNS 解析：\(isZjuDnsCorrect ? "是" : "否")")
        segments.append("ZJUWLAN：\(isZjuWlan ? "是" : "否")")
        segments.append("ZJUWLAN-Secure：\(isZjuWlanSecure ? "是" : "否")")
        if isZjuLan {
            segments.append("ZJU 有线网：是")
            segments.append("ZJU 有线网网关：\(zjuLanGateway)")
        } else {
            segments.append("ZJU 有线网：否")
        }
        segments.append("互联网连接：\(isInternetAvailable ? "是" : "否")")
        segments.append("是否启用代理：\(isProxyEnabled ? "是" : "否")")
        return segments.joined(separator: " | ")
    }
}

public struct NetworkInterfaceItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let bsdName: String
    public let ipv4Address: String

    public init(displayName: String, bsdName: String, ipv4Address: String) {
        self.id = bsdName
        self.displayName = displayName
        self.bsdName = bsdName
        self.ipv4Address = ipv4Address
    }

    public var menuTitle: String {
        if ipv4Address.isEmpty {
            return "\(displayName) (\(bsdName))"
        }
        return "\(displayName) (\(bsdName) - \(ipv4Address))"
    }
}
