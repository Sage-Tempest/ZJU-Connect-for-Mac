import SwiftUI
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ZJUConnectCore

public struct DiagnosisSheet: View {
    @ObservedObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("网络诊断", systemImage: "stethoscope")
                    .font(.headline)
                Spacer()
                if appState.isRunningDiagnosis {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if appState.isRunningDiagnosis {
                VStack(spacing: 12) {
                    ProgressView("正在检测 DNS、校园网、有线/无线接口与互联网连通性...")
                        .frame(maxWidth: .infinity, minHeight: 220)
                }
            } else {
                let res = appState.lastDetectResult
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("本机检测详情")
                            .font(.subheadline.weight(.semibold))
                        diagRow("默认 DNS 可用", ok: res.isDefaultDnsAvailable)
                        diagRow("ZJU 校园网", ok: res.isZjuNet)
                        diagRow("ZJU 内网 DNS 解析", ok: res.isZjuDnsCorrect)
                        diagRow("ZJUWLAN", ok: res.isZjuWlan)
                        diagRow("ZJUWLAN-Secure", ok: res.isZjuWlanSecure)
                        diagRow("ZJU 有线网", ok: res.isZjuLan, detail: res.isZjuLan ? res.zjuLanGateway : nil)
                        diagRow("互联网连接", ok: res.isInternetAvailable)
                        diagRow("系统代理已开启", ok: res.isProxyEnabled, neutral: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .liquidGlassCard(cornerRadius: 14)

                    VStack(spacing: 8) {
                        if let qrImage = generateQRCode(from: res.diagnosisURLString) {
                            Image(nsImage: qrImage)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: 170, height: 170)
                                .padding(8)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
                        }
                        Text("使用手机扫码诊断")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let url = URL(string: res.diagnosisURLString) {
                            Link("在浏览器中打开诊断页面", destination: url)
                                .font(.caption)
                        }
                    }
                }
            }

            HStack {
                Button("重新检测") {
                    Task { await appState.runNetworkDiagnosis() }
                }
                .liquidGlassButton()
                .disabled(appState.isRunningDiagnosis)

                Spacer()

                Button("关闭") {
                    dismiss()
                }
                .liquidGlassProminentButton(tint: Color(red: 0.04, green: 0.45, blue: 0.85))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540)
    }

    private func diagRow(_ title: String, ok: Bool, detail: String? = nil, neutral: Bool = false) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : (neutral ? "minus.circle" : "xmark.circle.fill"))
                .foregroundStyle(ok ? (neutral ? Color.blue : Color.green) : Color.secondary)
            Text(title)
                .font(.caption)
            Spacer()
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            } else {
                Text(ok ? "是" : "否")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ok ? .primary : .secondary)
            }
        }
    }

    private func generateQRCode(from string: String) -> NSImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: 170, height: 170))
    }
}

public struct AboutSheet: View {
    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.0, green: 0.25, blue: 0.55), Color(red: 0.04, green: 0.45, blue: 0.80)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 52, height: 52)
                    Image(systemName: "network.badge.shield.half.filled")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("ZJU Connect for Mac v\(AppState.appVersion)")
                        .font(.title3.weight(.semibold))
                    Text("原生 Apple Silicon (M 系列芯片) SwiftUI 客户端 · LGPL-3.0")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                creditItem(
                    name: "ZJU-Connect-for-Windows（功能设计参考）",
                    desc: "原作者 Myth · LGPL-3.0",
                    url: "https://github.com/Mythologyli/ZJU-Connect-for-Windows"
                )
                creditItem(
                    name: "zju-connect v1.3.1 (darwin-arm64)",
                    desc: "ZJU RVPN 核心程序（基于 lyc8503/EasierConnect）· AGPL-3.0",
                    url: "https://github.com/Mythologyli/zju-connect"
                )
                creditItem(
                    name: "zju-web-login v1.0.3 (macOS-arm64)",
                    desc: "ZJU 网页认证登录工具（原作者 Azuk 443 / Myth）· MIT",
                    url: "https://github.com/Mythologyli/zju-web-login"
                )
            }

            Text("注：内置上游核心程序均以未修改的独立子进程方式调用，完整开源协议文本随应用程序包附带于 Resources/Licenses 目录。")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("关闭") {
                    dismiss()
                }
                .liquidGlassProminentButton(tint: Color(red: 0.04, green: 0.45, blue: 0.85))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func creditItem(name: String, desc: String, url: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
                .font(.subheadline.weight(.medium))
            Text(desc)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let link = URL(string: url) {
                Link(url, destination: link)
                    .font(.caption)
            }
        }
    }
}
