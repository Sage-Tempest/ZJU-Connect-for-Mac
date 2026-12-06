import SwiftUI
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ZJUConnectCore

public struct DiagnosisSheet: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var theme = ThemeManager.shared
    @Environment(\.dismiss) private var dismiss
    private static let ciContext = CIContext()

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                UnifiedSheetHeader(
                    icon: "stethoscope",
                    title: "网络诊断",
                    subtitle: "检测 DNS、浙大校园网接口与互联网连通性"
                )
                if appState.isRunningDiagnosis {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            ZStack {
                if appState.isRunningDiagnosis {
                    VStack(spacing: 12) {
                        ProgressView("正在检测 DNS、校园网、有线/无线接口与互联网连通性...")
                            .font(AppTypography.body)
                            .frame(maxWidth: .infinity, minHeight: 244)
                    }
                    .transition(.opacity)
                } else {
                    let res = appState.lastDetectResult
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("本机检测详情")
                                .font(AppTypography.sectionTitle)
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
                        .padding(14)
                        .adaptiveSurfaceCard(cornerRadius: 14)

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
                                .font(AppTypography.caption)
                                .foregroundStyle(.secondary)
                            if let url = URL(string: res.diagnosisURLString) {
                                Link("在浏览器中打开诊断页面", destination: url)
                                    .font(AppTypography.captionMedium)
                            }
                        }
                    }
                    .transition(AppMotion.subtleRise)
                }
            }
            .frame(minHeight: 244)
            .animation(AppMotion.contentFade, value: appState.isRunningDiagnosis)

            HStack {
                Button {
                    Task { await appState.runNetworkDiagnosis() }
                } label: {
                    Label("重新检测", systemImage: "arrow.clockwise")
                }
                .liquidGlassButton()
                .disabled(appState.isRunningDiagnosis)

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Text("关闭")
                }
                .liquidGlassProminentButton(tint: AppDesign.accentBlue)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560)
        .fixedSize(horizontal: true, vertical: true)
        .background { AmbientGlassBackdrop(tone: .idle) }
        .onExitCommand { dismiss() }
    }

    private func diagRow(_ title: String, ok: Bool, detail: String? = nil, neutral: Bool = false) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : (neutral ? "minus.circle" : "xmark.circle.fill"))
                .foregroundStyle(ok ? (neutral ? AppDesign.accentBlue : AppDesign.successGreen) : Color.secondary)
            Text(title)
                .font(AppTypography.caption)
            Spacer()
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(AppTypography.mono)
                    .foregroundStyle(.secondary)
            } else {
                Text(ok ? "是" : "否")
                    .font(AppTypography.captionMedium)
                    .foregroundStyle(ok ? .primary : .secondary)
            }
        }
    }

    private func generateQRCode(from string: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = Self.ciContext.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: 170, height: 170))
    }
}

private struct EagleMascotView: View {
    @ObservedObject private var theme = ThemeManager.shared
    let size: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        Group {
            if let img = theme.mascotImage ?? NSApp.applicationIconImage {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                AppIconBadge(systemName: "network.badge.shield.half.filled", size: size, cornerRadius: cornerRadius)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.38), lineWidth: 1.2)
        )
        .shadow(color: AppDesign.accentBlue.opacity(0.22), radius: 6, y: 2)
    }
}

public struct AboutSheet: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var theme = ThemeManager.shared
    @Environment(\.dismiss) private var dismiss

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                EagleMascotView(size: 74, cornerRadius: 18)

                VStack(alignment: .leading, spacing: 4) {
                    Text("ZJU Connect for Mac")
                        .font(AppTypography.sheetTitle)
                    HStack(spacing: 8) {
                        Text("v\(AppState.appVersion)")
                            .font(AppTypography.mono)
                            .foregroundStyle(AppDesign.accentBlue)
                        if let repoURL = URL(string: "https://github.com/Sage-Tempest/ZJU-Connect-for-Mac") {
                            Link("GitHub 仓库", destination: repoURL)
                                .font(AppTypography.captionMedium)
                        }
                    }
                    Text("原生 macOS 浙大校园网客户端 · LGPL-3.0")
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(12)
            .adaptiveSurfaceCard(cornerRadius: 16)

            VStack(alignment: .leading, spacing: 11) {
                creditItem(
                    name: "ZJU-Connect-for-Windows（功能设计参考）",
                    desc: "原作者 Myth · LGPL-3.0",
                    url: "https://github.com/Mythologyli/ZJU-Connect-for-Windows"
                )
                SubtleDivider()
                creditItem(
                    name: "zju-connect v1.3.1 (darwin-arm64)",
                    desc: "ZJU RVPN 核心程序（基于 lyc8503/EasierConnect）· AGPL-3.0",
                    url: "https://github.com/Mythologyli/zju-connect"
                )
                SubtleDivider()
                creditItem(
                    name: "zju-web-login v1.0.3 (macOS-arm64)",
                    desc: "ZJU 网页认证登录工具（原作者 Azuk 443 / Myth）· MIT",
                    url: "https://github.com/Mythologyli/zju-web-login"
                )
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .adaptiveSurfaceCard(cornerRadius: 14)

            Text("注：内置上游核心程序均以未修改的独立子进程方式调用，完整开源协议文本随应用程序包附带于 Resources/Licenses 目录。")
                .font(AppTypography.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button {
                    Task { await appState.checkForUpdates(interactive: true) }
                } label: {
                    HStack(spacing: 6) {
                        if appState.isCheckingUpdates {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        Text(appState.isCheckingUpdates ? "检查中..." : "检查更新")
                    }
                }
                .liquidGlassButton()
                .disabled(appState.isCheckingUpdates)

                if let available = appState.availableUpdate {
                    Button {
                        appState.presentUpdateSheet(available)
                    } label: {
                        Label("查看 \(available.tagName)", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(UniformCompactPillButtonStyle(isActive: true))
                } else if let statusText = appState.updateStatusText {
                    Text(statusText)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()
                Button {
                    dismiss()
                } label: {
                    Text("关闭")
                }
                .liquidGlassProminentButton(tint: AppDesign.accentBlue)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 500)
        .fixedSize(horizontal: true, vertical: true)
        .background { AmbientGlassBackdrop(tone: .idle) }
        .onExitCommand { dismiss() }
    }

    private func creditItem(name: String, desc: String, url: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
                .font(AppTypography.controlLabel)
            Text(desc)
                .font(AppTypography.caption)
                .foregroundStyle(.secondary)
            if let link = URL(string: url) {
                Link(url, destination: link)
                    .font(AppTypography.caption)
            }
        }
    }
}

// MARK: - Rich Update Available Sheet (Changelog + Direct DMG Download)

public struct UpdateAvailableSheet: View {
    let release: ReleaseInfo
    @ObservedObject private var theme = ThemeManager.shared
    @Environment(\.dismiss) private var dismiss

    public init(release: ReleaseInfo) {
        self.release = release
    }

    private var summaryText: String {
        UpdateCheckService.extractReleaseNotesSummary(from: release.body)
    }

    private var dmgSizeBadge: String? {
        guard let bytes = release.dmgSizeBytes, bytes > 0 else { return nil }
        let mb = Double(bytes) / (1024.0 * 1024.0)
        return String(format: "%.1f MB", mb)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                EagleMascotView(size: 56, cornerRadius: 14)
                    .fixedSize()

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("发现新版本 \(release.tagName)")
                            .font(AppTypography.sheetTitle)
                        if let dmgSizeBadge {
                            Text(dmgSizeBadge)
                                .font(AppTypography.badge)
                                .foregroundStyle(AppDesign.accentBlue)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .liquidGlassCapsule()
                        }
                    }
                    Text("当前版本 v\(AppState.appVersion) → 最新版本 \(release.name)")
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(12)
            .adaptiveSurfaceCard(cornerRadius: 16)

            VStack(alignment: .leading, spacing: 8) {
                Label("本次更新内容", systemImage: "sparkles")
                    .font(AppTypography.sectionTitle)

                SubtleDivider()

                ScrollView {
                    Text(summaryText)
                        .font(AppTypography.body)
                        .lineSpacing(4)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 2)
                }
                .frame(height: 150)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .adaptiveSurfaceCard(cornerRadius: 14)

            if let fileName = release.dmgFileName {
                Text("安装包文件：\(fileName)（下载完成后双击挂载并拖入「应用程序」覆盖即可）")
                    .font(AppTypography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 10) {
                Button {
                    NSWorkspace.shared.open(release.htmlURL)
                } label: {
                    Label("查看 Release 页面", systemImage: "safari")
                }
                .liquidGlassButton()

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Text("稍后")
                }
                .liquidGlassButton()
                .keyboardShortcut(.cancelAction)

                Button {
                    let target = release.dmgDownloadURL ?? release.htmlURL
                    NSWorkspace.shared.open(target)
                    dismiss()
                } label: {
                    Label(
                        release.dmgDownloadURL != nil ? "直接下载安装包" : "前往下载",
                        systemImage: "arrow.down.circle.fill"
                    )
                }
                .liquidGlassProminentButton(tint: AppDesign.accentBlue)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .fixedSize(horizontal: true, vertical: true)
        .background { AmbientGlassBackdrop(tone: .idle) }
        .onExitCommand { dismiss() }
    }
}

// MARK: - Interactive User Guide / Onboarding Sheet

private enum GuideTopic: String, CaseIterable, Identifiable {
    case quickStart = "快速上手"
    case proxyCoexistence = "代理共存"
    case tun = "TUN 与终端"
    case campus = "网页与 L2TP"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .quickStart: return "sparkles"
        case .proxyCoexistence: return "arrow.triangle.branch"
        case .tun: return "network.badge.shield.half.filled"
        case .campus: return "cable.connector"
        }
    }
}

@MainActor
private final class GuideTopicModel: ObservableObject {
    @Published var topic: GuideTopic = .quickStart
    @Published var movingForward: Bool = true
    @Published var copiedTempSshToast: Bool = false
    @Published var copiedSshToast: Bool = false
    private var tempSshToastTask: Task<Void, Never>?
    private var sshToastTask: Task<Void, Never>?

    func select(_ next: GuideTopic) {
        let all = GuideTopic.allCases
        let oldIdx = all.firstIndex(of: topic) ?? 0
        let newIdx = all.firstIndex(of: next) ?? 0
        guard oldIdx != newIdx else { return }
        movingForward = newIdx > oldIdx
        topic = next
    }

    func showTempSshCopied() {
        tempSshToastTask?.cancel()
        withAnimation(AppMotion.quickFeedback) { copiedTempSshToast = true }
        tempSshToastTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1800))
            guard !Task.isCancelled else { return }
            withAnimation(AppMotion.quickFeedback) { self?.copiedTempSshToast = false }
        }
    }

    func showSshConfigCopied() {
        sshToastTask?.cancel()
        withAnimation(AppMotion.quickFeedback) { copiedSshToast = true }
        sshToastTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1800))
            guard !Task.isCancelled else { return }
            withAnimation(AppMotion.quickFeedback) { self?.copiedSshToast = false }
        }
    }
}

public struct GuideSheet: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var theme = ThemeManager.shared
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = GuideTopicModel()
    @Namespace private var guidePillNamespace

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        ZStack {
            AmbientGlassBackdrop(tone: .idle)

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    EagleMascotView(size: 44, cornerRadius: 11)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("使用指南与常见问题")
                            .font(AppTypography.sheetTitle)
                        Text("随时可通过底部「指南」按钮或顶部「帮助 → 使用指南」再次打开")
                            .font(AppTypography.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

            // Topic Switcher Capsule with Sliding Indicator
            HStack(spacing: 4) {
                ForEach(GuideTopic.allCases) { item in
                    let active = model.topic == item
                    Button {
                        withAnimation(AppMotion.tabSwitch) {
                            model.select(item)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: item.icon)
                                .font(.system(size: 11, weight: .semibold))
                            Text(item.rawValue)
                                .font(.system(size: 12, weight: active ? .semibold : .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .foregroundStyle(active ? .white : .secondary)
                        .background {
                            if active {
                                Capsule()
                                    .fill(AppDesign.accentBlue)
                                    .shadow(color: AppDesign.accentBlue.opacity(0.28), radius: 4, y: 1)
                                    .matchedGeometryEffect(id: "activeGuideTopic", in: guidePillNamespace)
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .liquidGlassCapsule()

            ZStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        switch model.topic {
                        case .quickStart:
                            guideCard(
                                step: "1",
                                title: "填写浙大网络账号与密码",
                                body: "点击主界面底部的「设置 → 通用」，填写学号/工号及网络密码（注意：部分同学的网络密码与浙大统一身份认证密码不同）。密码会加密保存在 macOS 钥匙串中。"
                            )
                            guideCard(
                                step: "2",
                                title: "一键连接校外 RVPN",
                                body: "将顶部模式切换条选为「RVPN 连接」，并确认「接管系统代理」开关处于开启状态。点击「连接服务器」，按弹窗完成图形点选或短信验证码后，即可直接访问 CC98、NexusHD、浙大图书馆等全部校内资源。"
                            )
                            guideCard(
                                step: "3",
                                title: "实时状态感知 & 断开自动还原",
                                body: "主界面右上角徽章会随网络切换自动更新（点击可立即刷新）；关闭主窗口会自动最小化到菜单栏（不断网）；断开服务器或退出应用时，系统代理会自动清理或还原为原有代理。"
                            )
                        case .proxyCoexistence:
                            guideCard(
                                step: "1",
                                title: "开启上游 HTTP 代理串联",
                                body: "打开「设置 → 代理共存」，开启「非校网流量转发给上游 HTTP 代理」，点击「自动检测」（或手动填入本地代理工具的混合端口，如 http://127.0.0.1:7890），点击「应用」后重连 RVPN。"
                            )
                            guideCard(
                                step: "2",
                                title: "自动分流 & 第三方 TUN 底层绕过",
                                body: "命中浙大内网与外文学术数据库（IEEE / Springer / Elsevier 等）的请求自动走 RVPN，其余流量交给上游代理分流。若已开启其他软件的 TUN 虚拟网卡，连接 RVPN 时会自动绑定物理网卡与真实 DHCP DNS 绕过劫持，无需在意启动顺序。"
                            )
                            guideCard(
                                step: "3",
                                title: "上游代理未开或中途退出也不断网",
                                body: "内置智能中继会实时检测上游端口：若上游代理未运行或中途被关闭，非校网流量会毫秒级自动回退为直连，并通过系统通知与主界面状态提示；重新启动后自动无缝切回，无需重连 RVPN。如对方代理软件开启了「系统代理守卫」，建议先在对方设置里关闭以免互抢代理。"
                            )
                        case .tun:
                            guideCard(
                                step: "1",
                                title: "TUN 全局模式：终端 / SSH / 数据库零配置直通",
                                body: "开启主界面的「TUN 全局模式」连接后，校内网段路由会自动写入系统内核。无需任何环境变量或代理配置，终端 ssh / scp / ping、数据库客户端与开发工具均可直接访问校内 IP（连接时需一次管理员授权，断开自动清理；若其他软件也开启了 Fake-IP TUN，建议关闭其中一方改用「代理共存」）。"
                            )
                            guideCard(
                                step: "2",
                                title: "普通模式下终端代理（curl / git / pip / brew）",
                                body: "不开 TUN 时，点主界面「复制终端代理命令」在 zsh 执行 export http_proxy/https_proxy/all_proxy 即可让 curl、git、pip 等走校内代理。注意：ping（ICMP）不支持 HTTP/SOCKS5 代理，OpenSSH 也不会读取这些环境变量。"
                            )
                            tempSshCommandGuideCard()
                            sshConfigGuideCard()
                        case .campus:
                            guideCard(
                                step: "1",
                                title: "网页认证登录（ZJUWLAN / 宿舍网）",
                                body: "切换至「网页认证登录」模式，通常保持网络接口为「默认」点击「登录」即可；若同时插着网线和 Wi-Fi，可点「刷新」指定接口。离开校园网时会自动重置登录态，校外点击「登录」会自动切换至 RVPN。海宁国际校区可在「设置 → 网页认证」中开启海宁校区选项。"
                            )
                            guideCard(
                                step: "2",
                                title: "有线网 L2TP 首次配置",
                                body: "浙大校园有线网使用无 IPsec 的 L2TP 协议。首次使用请点击主界面「创建 VPN」（或顶部菜单「高级 → 创建 L2TP VPN...」）：软件会自动写入 /etc/ppp/options (l2tpnoipsec) 并生成 .mobileconfig 描述文件，在「系统设置 → 通用 → 设备管理」安装后即可一键连接。"
                            )
                            guideCard(
                                step: "3",
                                title: "静态路由 & USB-C 扩展坞兼容修复",
                                body: "在校园有线网下点击主界面「设置路由」/「删除路由」可一键管理 11 条浙大校网静态路由，提升校内 RDP / NHD 访问速度。若部分 USB-C 扩展坞出现 L2TP 连上后网页打不开的情况，软件会自动检测并提示一键修复。"
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
                .id(model.topic)
                .transition(AppMotion.directionalSlide(forward: model.movingForward))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .animation(AppMotion.tabSwitch, value: model.topic)

            HStack {
                Button {
                    appState.presentSettings()
                } label: {
                    Label("前往设置", systemImage: "gearshape")
                }
                .liquidGlassButton()

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Text("我知道了")
                }
                .liquidGlassProminentButton(tint: AppDesign.accentBlue)
                .keyboardShortcut(.defaultAction)
            }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(
            minWidth: 560, idealWidth: 580, maxWidth: 720,
            minHeight: 480, idealHeight: 540, maxHeight: 760
        )
        .onExitCommand { dismiss() }
    }

    private func guideCard(step: String, title: String, body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle()
                    .fill(AppDesign.accentBlue.opacity(0.16))
                    .frame(width: 24, height: 24)
                Text(step)
                    .font(AppTypography.captionMedium)
                    .foregroundStyle(AppDesign.accentBlue)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(AppTypography.sectionTitle)
                Text(body)
                    .font(AppTypography.body)
                    .lineSpacing(3)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .adaptiveSurfaceCard(cornerRadius: 14)
    }

    private func tempSshCommandGuideCard() -> some View {
        let socksPort = appState.settings.socks5Port
        let sshCmd = "ssh -o \"ProxyCommand=nc -X 5 -x 127.0.0.1:\(socksPort) %h %p\" -p 22 your_username@10.x.x.x"
        let displaySnippet = """
        # 临时 SSH 登录（单次生效，无需改配置）
        \(sshCmd)

        # 临时 SCP 传文件（同样适用）
        scp -o "ProxyCommand=nc -X 5 -x 127.0.0.1:\(socksPort) %h %p" -P 22 ./local_file your_username@10.x.x.x:~/
        """

        return HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle()
                    .fill(AppDesign.accentBlue.opacity(0.16))
                    .frame(width: 24, height: 24)
                Text("3")
                    .font(AppTypography.captionMedium)
                    .foregroundStyle(AppDesign.accentBlue)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("临时 SSH / SCP 命令（单次免改配置）")
                        .font(AppTypography.sectionTitle)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(sshCmd, forType: .string)
                        model.showTempSshCopied()
                    } label: {
                        Label(
                            model.copiedTempSshToast ? "已复制命令" : "复制临时命令",
                            systemImage: model.copiedTempSshToast ? "checkmark.circle.fill" : "apple.terminal"
                        )
                    }
                    .buttonStyle(
                        UniformCompactPillButtonStyle(
                            isActive: model.copiedTempSshToast,
                            accent: AppDesign.successGreen
                        )
                    )
                }

                Text("不开 TUN、且不想修改 ~/.ssh/config 时，可直接在终端临时附加 -o ProxyCommand 走本地 SOCKS5 :\(socksPort)（把示例 IP / 端口 / 用户名替换成你的目标服务器即可）：")
                    .font(AppTypography.body)
                    .lineSpacing(2.5)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(displaySnippet)
                    .font(AppTypography.monoLog)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppDesign.codeBlockBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .adaptiveSurfaceCard(cornerRadius: 14)
    }

    private func sshConfigGuideCard() -> some View {
        let socksPort = appState.settings.socks5Port
        let snippet = """
        Host lab-server
            HostName 10.x.x.x
            Port 22
            User your_username
            ProxyCommand sh -c 'nc -z 127.0.0.1 \(socksPort) 2>/dev/null && exec nc -X 5 -x 127.0.0.1:\(socksPort) %h %p || exec nc %h %p'
        """

        return HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle()
                    .fill(AppDesign.accentBlue.opacity(0.16))
                    .frame(width: 24, height: 24)
                Text("4")
                    .font(AppTypography.captionMedium)
                    .foregroundStyle(AppDesign.accentBlue)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("长期配置：~/.ssh/config 与 VS Code Remote")
                        .font(AppTypography.sectionTitle)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(snippet, forType: .string)
                        model.showSshConfigCopied()
                    } label: {
                        Label(
                            model.copiedSshToast ? "已复制示例" : "复制配置示例",
                            systemImage: model.copiedSshToast ? "checkmark.circle.fill" : "doc.on.doc"
                        )
                    }
                    .buttonStyle(
                        UniformCompactPillButtonStyle(
                            isActive: model.copiedSshToast,
                            accent: AppDesign.successGreen
                        )
                    )
                }

                Text("在 ~/.ssh/config 中添加 ProxyCommand（自动识别：RVPN 开着走 SOCKS5 :\(socksPort)，在校内没开 RVPN 自动直连）：")
                    .font(AppTypography.body)
                    .lineSpacing(2.5)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(snippet)
                    .font(AppTypography.monoLog)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppDesign.codeBlockBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .adaptiveSurfaceCard(cornerRadius: 14)
    }
}
