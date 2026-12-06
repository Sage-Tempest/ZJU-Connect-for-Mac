import SwiftUI
import AppKit
import ZJUConnectCore

private enum LogFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case vpn = "校网 VPN"
    case proxy = "上游代理"
    case alert = "告警/错误"

    var id: String { rawValue }

    func matches(_ text: String) -> Bool {
        switch self {
        case .all:
            return true
        case .vpn:
            return text.contains("-> VPN") || text.contains("RVPN") || text.contains("Received IP") || text.contains("L2TP")
        case .proxy:
            return text.contains("-> PROXY") || text.contains("-> DIRECT") || text.contains("系统代理") || text.contains("上游代理")
        case .alert:
            return text.contains("失败") || text.contains("错误") || text.contains("警告") || text.contains("[E]") || text.contains("断开") || text.contains("回退")
        }
    }
}

@MainActor
private final class MainUIModel: ObservableObject {
    @Published var copiedProxyToast = false
    private var toastResetTask: Task<Void, Never>?

    func showCopiedProxyToast() {
        toastResetTask?.cancel()
        withAnimation(AppMotion.quickFeedback) {
            copiedProxyToast = true
        }
        toastResetTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1800))
            guard !Task.isCancelled else { return }
            withAnimation(AppMotion.quickFeedback) {
                self?.copiedProxyToast = false
            }
        }
    }
}

@MainActor
private final class LogDrawerModel: ObservableObject {
    @Published var logFilter: LogFilter = .all
    @Published var autoScrollEnabled = true
}

public struct MainView: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var theme = ThemeManager.shared
    @StateObject private var uiModel = MainUIModel()
    @Namespace private var modePillNamespace

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        ZStack {
            AmbientGlassBackdrop(tone: backdropTone)

            GeometryReader { geo in
                if appState.showLogDrawer {
                    // Seamless 0-pixel-jump horizontal drawer slide across ALL heights (539..847+):
                    // Because GeometryReader uses .ignoresSafeArea(.all), geo.size matches window contentRect
                    // 1:1 (exact 53:77 ratio in compact mode), so leftScale and leftColumnWidth are pixel-identical
                    // before, during, and after expanding/collapsing the log drawer.
                    let baseW: CGFloat = 424
                    let baseH: CGFloat = 616
                    let maxCompactScale: CGFloat = 847.0 / 616.0
                    let leftScale = min(maxCompactScale, geo.size.height / baseH)
                    let leftColumnWidth = (baseW * leftScale).rounded()
                    let remainingWidth = max(0, geo.size.width - leftColumnWidth - 1)

                    HStack(spacing: 0) {
                        controlSurface(topSafePadding: 36)
                            .frame(width: baseW, height: baseH)
                            .scaleEffect(leftScale, anchor: .center)
                            .frame(width: leftColumnWidth, height: geo.size.height, alignment: .center)

                        if remainingWidth > 12 {
                            SubtleDivider()
                                .padding(.vertical, 16)

                            LogDrawerView(
                                logManager: appState.logManager,
                                overview: logOverviewSnapshot,
                                topPadding: (36 * leftScale).rounded(),
                                bottomPadding: (16 * leftScale).rounded(),
                                onExport: { appState.exportLogs() },
                                onClose: { appState.setLogDrawer(false) }
                            )
                            .frame(width: max(360, remainingWidth), height: geo.size.height)
                            .frame(width: remainingWidth, height: geo.size.height, alignment: .leading)
                            .clipped()
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
                } else {
                    // Compact initial view: true proportional vector scaling of entire panel
                    // Exact 53:77 aspect ratio enforced solely by AppKit (zero SwiftUI constraint fighting!)
                    let baseW: CGFloat = 424
                    let baseH: CGFloat = 616
                    let scale = min(geo.size.width / baseW, geo.size.height / baseH)

                    controlSurface(topSafePadding: 36)
                        .frame(width: baseW, height: baseH)
                        .scaleEffect(scale, anchor: .center)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .ignoresSafeArea(.all)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $appState.showSettings) {
            SettingsView(appState: appState)
        }
        .sheet(isPresented: $appState.showDiagnosis) {
            DiagnosisSheet(appState: appState)
        }
        .sheet(isPresented: $appState.showGuide) {
            GuideSheet(appState: appState)
        }
        .sheet(isPresented: $appState.showAbout) {
            AboutSheet(appState: appState)
        }
        .sheet(item: $appState.presentedUpdateRelease) { release in
            UpdateAvailableSheet(release: release)
        }
        .sheet(item: $appState.pendingChallenge) { challenge in
            switch challenge {
            case .sms:
                SMSCodeSheet(
                    onSubmit: { appState.submitChallengeResponse($0) },
                    onCancel: { appState.cancelChallenge() }
                )
            case .graphClick(_, let imageData):
                GraphCaptchaSheet(
                    imageData: imageData,
                    onSubmit: { appState.submitChallengeResponse($0) },
                    onCancel: { appState.cancelChallenge() }
                )
            case .randCode(_, let imageData):
                RandCodeSheet(
                    imageData: imageData,
                    onSubmit: { appState.submitChallengeResponse($0) },
                    onCancel: { appState.cancelChallenge() }
                )
            }
        }
        .alert(
            appState.activeAlert?.title ?? "",
            isPresented: Binding(
                get: { appState.activeAlert != nil },
                set: { if !$0 { appState.activeAlert = nil } }
            ),
            presenting: appState.activeAlert
        ) { alert in
            if let url = alert.linkURL, let linkTitle = alert.linkTitle {
                Button(linkTitle) {
                    NSWorkspace.shared.open(url)
                }
                Button("关闭", role: .cancel) {}
            } else {
                Button("确定", role: .cancel) {}
            }
        } message: { alert in
            Text(alert.message)
        }
        .alert("警告", isPresented: $appState.showProxyOverwriteConfirm) {
            Button("取消", role: .cancel) {}
            Button("覆盖") {
                Task { await appState.applySystemProxyNow() }
            }
        } message: {
            Text("当前已存在系统代理配置，是否覆盖当前系统代理配置？")
        }
        .alert("创建 L2TP VPN", isPresented: $appState.showCreateL2tpConfirm) {
            Button("取消", role: .cancel) {}
            Button("继续") {
                Task { await appState.executeCreateL2tpVPN() }
            }
        } message: {
            Text("是否配置无 IPsec L2TP (/etc/ppp/options) 并生成名称为「\(appState.settings.l2tpName)」的 L2TP VPN 描述文件？\n过程中会请求管理员权限。")
        }
        .alert("设置静态路由", isPresented: $appState.showSetStaticRoutesConfirm) {
            Button("取消", role: .cancel) {
                appState.pendingStaticRouteGateway = nil
                appState.pendingStaticRouteService = nil
            }
            Button("设置") {
                Task { await appState.confirmSetStaticRoutes() }
            }
        } message: {
            Text("在使用 L2TP 时，设置静态路由有助于从校网访问 RDP、NHD 等服务。\n是否设置网关为 \(appState.pendingStaticRouteGateway ?? "") 的 11 条静态路由？\n过程中会请求管理员权限。")
        }
        .alert("删除静态路由", isPresented: $appState.showDeleteRouteConfirm) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                Task { await appState.executeDeleteStaticRoutes() }
            }
        } message: {
            Text("是否删除 11 条浙大校网静态路由？\n过程中会请求管理员权限。")
        }
        .alert("清除系统代理", isPresented: $appState.showClearProxyConfirm) {
            Button("取消", role: .cancel) {}
            Button("清除") {
                Task { await appState.disableSystemProxy(forceClear: true) }
            }
        } message: {
            Text("是否强制关闭当前 macOS 所有活跃网络服务的系统代理设置？")
        }
        .alert("检测到 L2TP 网卡兼容问题", isPresented: $appState.showL2tpRxChecksumFixConfirm) {
            Button("暂不修改", role: .cancel) {}
            Button("立即修复") {
                Task { await appState.executeDisableRxChecksumFix() }
            }
        } message: {
            Text("当前有线网卡的 RX 硬件校验和卸载导致 L2TP 下的网页 TCP 连接被系统误丢（常见于部分 USB-C 扩展坞）。\n是否临时关闭该选项以恢复上网？（需管理员权限，重启 Mac 后自动恢复默认）")
        }
    }

    // MARK: - Compact Liquid Glass Control Surface

    private func controlSurface(topSafePadding: CGFloat) -> some View {
        VStack(spacing: appState.isAccountConfigured ? 13 : 9) {
            // Top Brand & Glass Toolbar (always aligned on the exact same top baseline as LogDrawerView)
            HStack(spacing: 10) {
                Image(nsImage: theme.headerIconImage ?? NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 42, height: 42)
                    .fixedSize()
                    .shadow(color: AppDesign.accentBlue.opacity(0.18), radius: 4, y: 2)

                VStack(alignment: .leading, spacing: 3) {
                    Text("ZJU Connect for Mac")
                        .font(AppTypography.appTitle)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text("v\(AppState.appVersion)")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .liquidGlassCapsule()

                        if let update = appState.bannerUpdateRelease {
                            Button {
                                appState.presentUpdateSheet(update)
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "arrow.down.circle.fill")
                                        .font(.system(size: 9.5, weight: .semibold))
                                    Text("有新版")
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(AppDesign.accentBlue, in: Capsule())
                                .shadow(color: AppDesign.accentBlue.opacity(0.28), radius: 3, y: 1)
                            }
                            .buttonStyle(.plain)
                            .help("发现新版本 \(update.tagName)，点击查看更新内容并一键下载")
                            .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .animation(AppMotion.quickFeedback, value: appState.bannerUpdateRelease?.tagName)
                }

                Spacer()

                // Live clickable network environment pill in header (click to refresh immediately)
                Button {
                    appState.scheduleNetworkDetect(delay: .zero, logOnlyOnChange: false, manual: true, refreshInterfacesIfWebLogin: true)
                } label: {
                    HStack(spacing: 5) {
                        if appState.isRefreshingNetwork || !appState.hasCompletedInitialDetect {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.75)
                                .frame(width: 11, height: 11)
                        } else {
                            Image(systemName: appState.lastDetectResult.isZjuNet ? "building.columns.fill" : "globe")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(appState.lastDetectResult.isZjuNet ? AppDesign.successGreen : .secondary)
                        }
                        Text(networkEnvironmentBadge)
                            .font(AppTypography.badge)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .liquidGlassCapsule(interactive: true)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(appState.isRefreshingNetwork)
                .help(networkEnvironmentTooltip)
            }
            .padding(.top, topSafePadding)

            // First-run Account Setup Banner
            if !appState.isAccountConfigured {
                Button {
                    appState.presentSettings()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "person.crop.circle.badge.exclamationmark")
                            .font(.system(size: 17))
                            .foregroundStyle(AppDesign.warningAmber)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("尚未配置浙大网络账号")
                                .font(AppTypography.controlLabel)
                                .foregroundStyle(.primary)
                            Text("点此前往「设置 → 通用」填写网络账号与密码")
                                .font(AppTypography.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(AppTypography.captionMedium)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .adaptiveSurfaceCard(cornerRadius: 12, tint: AppDesign.warningAmber)
                }
                .buttonStyle(.plain)
                .transition(AppMotion.subtleRise)
            }

            // Floating Mode Switcher with Smooth Sliding Capsule (controls both Hero CTA and options below)
            HStack(spacing: 4) {
                ForEach(WorkMode.allCases) { item in
                    let isSelected = appState.mode == item
                    Button {
                        guard item != appState.mode else { return }
                        Task {
                            await appState.switchMode(to: item)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: modeIcon(item))
                                .font(.system(size: 11, weight: .semibold))
                            Text(item.rawValue)
                                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .foregroundStyle(isSelected ? .white : .secondary)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(AppDesign.accentBlue)
                                    .shadow(color: AppDesign.accentBlue.opacity(0.28), radius: 4, y: 1)
                                    .matchedGeometryEffect(id: "activeModePill", in: modePillNamespace)
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(appState.modeSelectionDisabled)
                }
            }
            .padding(4)
            .liquidGlassCapsule()
            .animation(AppMotion.tabSwitch, value: appState.mode)
            .opacity(appState.modeSelectionDisabled ? 0.65 : 1.0)

            // Hero Connection Status + Primary CTA Card
            VStack(spacing: 14) {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(statusDotColor.opacity(0.22))
                            .frame(width: 44, height: 44)
                        Circle()
                            .fill(statusDotColor)
                            .frame(width: 14, height: 14)
                            .shadow(color: statusDotColor.opacity(0.6), radius: 6)
                    }
                    .animation(AppMotion.contentFade, value: statusDotColor)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(appState.statusSummary)
                            .font(AppTypography.statusTitle)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(heroSubtitle)
                            .font(AppTypography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()
                }

                Button {
                    Task { await appState.performPrimaryAction() }
                } label: {
                    HStack(spacing: 8) {
                        if appState.isBusy {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        } else {
                            Image(systemName: primaryButtonIcon)
                                .font(.system(size: 14, weight: .semibold))
                        }
                        Text(primaryButtonTitle)
                    }
                }
                .liquidGlassProminentButton(tint: primaryButtonTint, size: .large)
                .disabled(appState.isBusy)
            }
            .padding(16)
            .liquidGlassCard(cornerRadius: 20, tint: heroCardTint)
            .animation(AppMotion.contentFade, value: isPrimaryActive)

            // Mode-Specific Content Card (Apple HIG: clean adaptive surface avoids Glass-on-Glass)
            ZStack {
                VStack(alignment: .leading, spacing: 12) {
                    switch appState.mode {
                    case .rvpn:
                        rvpnSection
                    case .webLogin:
                        webLoginSection
                    case .l2tp:
                        l2tpSection
                    }
                }
                .id(appState.mode)
                .transition(AppMotion.subtleRise)
            }
            .animation(AppMotion.contentFade, value: appState.mode)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .adaptiveSurfaceCard(cornerRadius: 16)

            Spacer(minLength: 0)

            // Optional terminal proxy shortcut bar in RVPN mode
            if appState.mode == .rvpn {
                HStack {
                    Text("终端快捷代理")
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        appState.copyTerminalProxyCommand()
                        uiModel.showCopiedProxyToast()
                    } label: {
                        Label(
                            uiModel.copiedProxyToast ? "已复制 export 命令" : "复制终端代理命令",
                            systemImage: uiModel.copiedProxyToast ? "checkmark.circle.fill" : "apple.terminal"
                        )
                    }
                    .buttonStyle(
                        UniformCompactPillButtonStyle(
                            isActive: uiModel.copiedProxyToast,
                            accent: AppDesign.successGreen
                        )
                    )
                    .help("复制 export http_proxy / https_proxy / all_proxy 命令到剪贴板")
                }
                .padding(.horizontal, 2)
                .transition(.opacity)
            }

            // Unified Fixed-Geometry Bottom Dock (identical height/width across active & resting states)
            HStack(spacing: 8) {
                dockGlassButton(
                    title: "日志",
                    systemName: appState.showLogDrawer ? "terminal.fill" : "terminal",
                    isActive: appState.showLogDrawer,
                    help: appState.showLogDrawer ? "收起运行日志 (⌘L)" : "展开运行日志 (⌘L)"
                ) {
                    appState.toggleLogDrawer()
                }

                dockGlassButton(
                    title: "诊断",
                    systemName: "stethoscope",
                    isActive: appState.showDiagnosis,
                    help: "检测本机网络环境与生成诊断二维码"
                ) {
                    Task { await appState.runNetworkDiagnosis() }
                }

                dockGlassButton(
                    title: "指南",
                    systemName: appState.showGuide ? "book.pages.fill" : "book.pages",
                    isActive: appState.showGuide,
                    help: "查看新手引导与代理共存 / TUN / L2TP 使用说明"
                ) {
                    appState.presentGuide()
                }

                dockGlassButton(
                    title: "设置",
                    systemName: appState.showSettings ? "gearshape.fill" : "gearshape",
                    isActive: appState.showSettings,
                    help: "打开账号、RVPN 与代理共存设置 (⌘,)"
                ) {
                    appState.presentSettings()
                }
            }
            .padding(.bottom, 2)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
    }

    private var logOverviewSnapshot: LogOverviewSnapshot {
        let d = appState.lastDetectResult
        let proxyStatus: String
        if appState.isRvpnConnected && appState.isActiveRvpnTunMode {
            proxyStatus = "TUN 模式接管"
        } else if appState.isSystemProxySet {
            proxyStatus = "本应用 (:\(appState.activeHttpPort))"
        } else if d.isProxyEnabled {
            proxyStatus = "由其他应用接管"
        } else {
            proxyStatus = "未开启"
        }
        return LogOverviewSnapshot(
            hasCompletedDetect: appState.hasCompletedInitialDetect,
            isInternetAvailable: d.isInternetAvailable,
            networkBadge: networkEnvironmentBadge,
            defaultDnsOK: d.isDefaultDnsAvailable,
            zjuDnsOK: d.isZjuDnsCorrect,
            proxyStatus: proxyStatus
        )
    }

    // MARK: - Mode Subsections

    private var rvpnSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Direct inline System Proxy toggle (works both before and after connecting!)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("接管系统代理")
                        .font(AppTypography.controlLabel)
                    Text(systemProxySubtitle)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: {
                        if appState.isRvpnConnected && appState.isRvpnReady {
                            return appState.isSystemProxySet
                        }
                        return appState.settings.autoSetProxy
                    },
                    set: { newVal in
                        if appState.isRvpnConnected && appState.isRvpnReady {
                            Task {
                                if newVal {
                                    await appState.enableSystemProxy(askOverwrite: true)
                                } else {
                                    await appState.disableSystemProxy(forceClear: false, waitForInFlight: true)
                                }
                            }
                        } else {
                            var updated = appState.settings
                            updated.autoSetProxy = newVal
                            appState.settings = updated
                            appState.persistQuickState()
                        }
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .disabled(
                    appState.isActiveRvpnTunMode
                    || appState.isBusy
                    || appState.isUpdatingProxy
                    || (appState.isRvpnConnected && !appState.isRvpnReady)
                )
            }

            SubtleDivider()

            // TUN Mode toggle
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("TUN 全局模式")
                        .font(AppTypography.controlLabel)
                    Text("虚拟网卡全局接管（连接时需管理员授权）")
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { appState.settings.tunMode },
                    set: { newVal in
                        var updated = appState.settings
                        updated.tunMode = newVal
                        appState.settings = updated
                        appState.persistQuickState()
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .disabled(appState.isRvpnConnected || appState.isBusy)
            }

            SubtleDivider()

            // Compact Metadata Rows
            VStack(spacing: 6) {
                infoRow(
                    label: "协议 / 服务器",
                    value: "\(appState.settings.rvpnProtocol.rawValue) · \(appState.settings.serverAddress):\(appState.settings.serverPort)"
                )
                infoRow(
                    label: "本地代理端口",
                    value: "SOCKS5 :\(appState.activeSocks5Port)  HTTP :\(appState.activeHttpPort)"
                )

                HStack {
                    Text("非校网流量")
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !appState.settings.resolvedDialDirectProxy.isEmpty {
                        if appState.isRvpnConnected, let relayState = appState.upstreamRelayState {
                            switch relayState {
                            case .upstreamActive:
                                Text("\(appState.settings.resolvedDialDirectProxy) · 正常")
                                    .font(AppTypography.mono)
                                    .foregroundStyle(AppDesign.successGreen)
                            case .directFallback:
                                Text("已自动回退直连")
                                    .font(AppTypography.captionMedium)
                                    .foregroundStyle(AppDesign.warningAmber)
                            }
                        } else {
                            Text("串联 \(appState.settings.resolvedDialDirectProxy)")
                                .font(AppTypography.mono)
                                .foregroundStyle(AppDesign.accentBlue)
                        }
                    } else {
                        Text("直连")
                            .font(AppTypography.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var webLoginSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("网络接口")
                    .font(AppTypography.controlLabel)
                Spacer()
                Button {
                    Task { await appState.refreshInterfaces() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .liquidGlassButton(size: .small)
                .disabled(appState.isWebLogged || appState.isBusy)
            }

            Picker("网络接口", selection: $appState.selectedInterfaceID) {
                Text("默认").tag("默认")
                ForEach(appState.interfaces) { iface in
                    Text(iface.menuTitle).tag(iface.bsdName)
                }
            }
            .labelsHidden()
            .disabled(appState.isWebLogged || appState.isBusy)
            .help("只有同时连接有线和无线网络时需要指定接口")

            SubtleDivider()

            infoRow(label: "认证门户", value: appState.settings.resolvedWebLoginURL)

            if !appState.isWebLogged && appState.hasCompletedInitialDetect {
                if !appState.lastDetectResult.isZjuNet && !appState.settings.enableCustomUrl && !appState.settings.intlUrl {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AppDesign.warningAmber)
                        Text("当前不是校园网环境，请通过 RVPN 访问校园网")
                            .font(AppTypography.captionMedium)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(AppDesign.warningAmber.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(AppDesign.warningAmber.opacity(0.32), lineWidth: 0.75)
                    )
                } else if appState.lastDetectResult.isZjuNet && appState.lastDetectResult.isInternetAvailable && !appState.lastDetectResult.isZjuWlan {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AppDesign.successGreen)
                        Text("当前网络已联网，无需重复登录")
                            .font(AppTypography.captionMedium)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(AppDesign.successGreen.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(AppDesign.successGreen.opacity(0.28), lineWidth: 0.75)
                    )
                }
            }
        }
    }

    private var l2tpSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            infoRow(label: "系统 VPN 名称", value: appState.settings.l2tpName)

            HStack {
                Text("l2tpnoipsec 配置")
                    .font(AppTypography.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                let ok = L2TPService.hasPPPNoIPSecOptions()
                Text(ok ? "已就绪" : "未配置")
                    .font(AppTypography.captionMedium)
                    .foregroundStyle(ok ? AppDesign.successGreen : AppDesign.warningAmber)
            }

            SubtleDivider()

            HStack(spacing: 8) {
                Button {
                    appState.showCreateL2tpConfirm = true
                } label: {
                    Label("创建 VPN", systemImage: "plus.circle")
                        .frame(maxWidth: .infinity)
                }
                .liquidGlassButton(size: .small)
                .disabled(appState.isL2tpConnected || appState.isBusy)
                .help("写入 l2tpnoipsec 并生成 L2TP VPN 描述文件")

                Button {
                    Task { await appState.requestSetStaticRoutes() }
                } label: {
                    Label("设置路由", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                        .frame(maxWidth: .infinity)
                }
                .liquidGlassButton(size: .small)
                .disabled(appState.isBusy)
                .help("添加 11 条浙大校网静态路由")

                Button {
                    appState.showDeleteRouteConfirm = true
                } label: {
                    Label("删除路由", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
                .liquidGlassButton(size: .small)
                .disabled(appState.isBusy)
                .help("删除 11 条浙大校网静态路由")
            }
        }
    }

    // MARK: - Small UI Helpers

    private func dockGlassButton(
        title: String,
        systemName: String,
        isActive: Bool,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemName)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(title)
            }
        }
        .buttonStyle(UniformDockButtonStyle(isActive: isActive, accent: AppDesign.accentBlue))
        .help(help)
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(AppTypography.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(AppTypography.mono)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func modeIcon(_ mode: WorkMode) -> String {
        switch mode {
        case .rvpn: return "lock.shield"
        case .webLogin: return "globe"
        case .l2tp: return "cable.connector"
        }
    }

    private var backdropTone: AmbientGlassBackdrop.Tone {
        if appState.isBusy || (appState.isRvpnConnected && !appState.isRvpnReady) {
            return .connecting
        }
        if appState.isRvpnConnected && appState.upstreamRelayState == .directFallback {
            return .warning
        }
        return isPrimaryActive ? .connected : .idle
    }

    private var heroCardTint: Color? {
        if appState.isBusy || (appState.isRvpnConnected && !appState.isRvpnReady) {
            return AppDesign.warningAmber
        }
        if isPrimaryActive {
            return AppDesign.successGreen
        }
        return nil
    }

    private var statusDotColor: Color {
        if appState.isBusy || (appState.isRvpnConnected && !appState.isRvpnReady) {
            return AppDesign.warningAmber
        }
        return isPrimaryActive ? AppDesign.successGreen : Color.secondary.opacity(0.55)
    }

    private var heroSubtitle: String {
        switch appState.mode {
        case .rvpn:
            if appState.isRvpnConnected {
                if let ip = appState.assignedRvpnIP {
                    return "校内分配 IP：\(ip) · 节点保活中"
                }
                return appState.isRvpnReady ? "校内隧道运行正常" : "正在进行身份验证与节点测速..."
            }
            return "点击下方按钮建立校内加密隧道"
        case .webLogin:
            return appState.isWebLogged ? "校园网页认证在线" : "适用于 ZJUWLAN 及宿舍有线网认证"
        case .l2tp:
            return appState.isL2tpConnected ? "系统 L2TP 隧道已建立" : "适用于校园有线网无 IPsec L2TP 拨号"
        }
    }

    private var systemProxySubtitle: String {
        if appState.isActiveRvpnTunMode {
            return "TUN 模式下已由虚拟网卡接管"
        }
        if appState.isRvpnConnected {
            if !appState.isRvpnReady {
                return appState.settings.autoSetProxy ? "等待连接就绪后自动接管..." : "认证中（未开启自动接管）"
            }
            if appState.isSystemProxySet {
                if let backup = appState.backedUpProxySummary {
                    return "已接管（断开时恢复 \(backup)）"
                }
                return "已接管本机 HTTP/SOCKS5 系统代理"
            }
            return "未开启（仅本地代理端口可用）"
        }
        return appState.settings.autoSetProxy ? "连接就绪后自动接管，断开自动还原" : "连接后需手动开启或仅用端口转发"
    }

    private var networkEnvironmentBadge: String {
        guard appState.hasCompletedInitialDetect else { return "检测网络中..." }
        let d = appState.lastDetectResult
        if d.isZjuLan { return "浙大有线网 (\(d.zjuLanGateway))" }
        if d.isZjuWlanSecure { return "ZJUWLAN-Secure" }
        if d.isZjuWlan { return "ZJUWLAN" }
        if d.isZjuNet { return "ZJU 校园网" }
        return d.isInternetAvailable ? "校外互联网" : "未检测到互联网"
    }

    private var networkEnvironmentTooltip: String {
        guard appState.hasCompletedInitialDetect else { return "正在检测当前网络环境..." }
        let d = appState.lastDetectResult
        let net = d.isInternetAvailable ? "已连通" : "未连通"
        let proxy = d.isProxyEnabled ? "已开启" : "未开启"
        return "互联网：\(net) · 系统代理：\(proxy)（点击立即刷新）"
    }

    private var isPrimaryActive: Bool {
        switch appState.mode {
        case .rvpn: return appState.isRvpnConnected
        case .webLogin: return appState.isWebLogged
        case .l2tp: return appState.isL2tpConnected
        }
    }

    private var primaryButtonTint: Color {
        isPrimaryActive ? AppDesign.dangerRed : AppDesign.accentBlue
    }

    private var primaryButtonTitle: String {
        switch appState.mode {
        case .rvpn: return appState.isRvpnConnected ? "断开服务器" : "连接服务器"
        case .webLogin: return appState.isWebLogged ? "注销" : "登录"
        case .l2tp: return appState.isL2tpConnected ? "断开 L2TP" : "连接 L2TP"
        }
    }

    private var primaryButtonIcon: String {
        switch appState.mode {
        case .rvpn: return appState.isRvpnConnected ? "bolt.slash.fill" : "bolt.fill"
        case .webLogin: return appState.isWebLogged ? "rectangle.portrait.and.arrow.right" : "person.badge.key.fill"
        case .l2tp: return appState.isL2tpConnected ? "network.slash" : "cable.connector"
        }
    }
}

private struct LogOverviewSnapshot: Equatable {
    let hasCompletedDetect: Bool
    let isInternetAvailable: Bool
    let networkBadge: String
    let defaultDnsOK: Bool
    let zjuDnsOK: Bool
    let proxyStatus: String
}

/// Dedicated view observing `LogManager` directly so live log updates stream smoothly when open,
/// while incurring ZERO SwiftUI re-renders when the log drawer is collapsed.
private struct LogDrawerView: View {
    @ObservedObject var logManager: LogManager
    @ObservedObject private var theme = ThemeManager.shared
    let overview: LogOverviewSnapshot
    let topPadding: CGFloat
    let bottomPadding: CGFloat
    let onExport: () -> Void
    let onClose: () -> Void

    @StateObject private var model = LogDrawerModel()
    @Namespace private var filterPillNamespace

    var body: some View {
        let displayed = filteredEntries
        VStack(spacing: 10) {
            // Top Header aligned with Left Control Surface Header
            HStack(spacing: 8) {
                Label("运行日志", systemImage: "terminal")
                    .font(AppTypography.sectionTitle)

                Text("\(displayed.count) 条")
                    .font(AppTypography.badge)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .liquidGlassCapsule()

                Spacer()

                Button {
                    onClose()
                } label: {
                    Label("收起", systemImage: "sidebar.right")
                }
                .buttonStyle(UniformCompactPillButtonStyle())
                .help("收起运行日志面板 (⌘L)")
            }
            .padding(.horizontal, 16)
            .padding(.top, topPadding)

            // Sliding Filter Capsule (clean single row even in Half-Screen tiling)
            HStack(spacing: 3) {
                ForEach(LogFilter.allCases) { filter in
                    let active = model.logFilter == filter
                    Button {
                        withAnimation(AppMotion.tabSwitch) {
                            model.logFilter = filter
                        }
                    } label: {
                        Text(filter.rawValue)
                            .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .foregroundStyle(active ? .white : .secondary)
                            .background {
                                if active {
                                    Capsule()
                                        .fill(AppDesign.accentBlue)
                                        .shadow(color: AppDesign.accentBlue.opacity(0.28), radius: 4, y: 1)
                                        .matchedGeometryEffect(id: "activeLogFilter", in: filterPillNamespace)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .liquidGlassCapsule()
            .padding(.horizontal, 16)

            // Compact Live Network & Proxy Overview (lives inside right drawer so left panel has zero layout jump)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Label("实时环境与代理概览", systemImage: "waveform.path.ecg")
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    HStack(spacing: 4) {
                        Circle()
                            .fill(
                                !overview.hasCompletedDetect
                                    ? Color.secondary
                                    : (overview.isInternetAvailable ? AppDesign.successGreen : AppDesign.warningAmber)
                            )
                            .frame(width: 6, height: 6)
                        Text(!overview.hasCompletedDetect ? "检测中..." : (overview.isInternetAvailable ? "网络畅通" : "离线"))
                            .font(AppTypography.badge)
                            .foregroundStyle(
                                !overview.hasCompletedDetect
                                    ? Color.secondary
                                    : (overview.isInternetAvailable ? AppDesign.successGreen : AppDesign.warningAmber)
                            )
                    }
                }

                SubtleDivider()

                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                    GridRow {
                        overviewMetric(label: "当前网络", value: overview.networkBadge)
                        overviewMetric(label: "默认 DNS", value: !overview.hasCompletedDetect ? "检测中..." : (overview.defaultDnsOK ? "解析正常" : "异常"))
                    }
                    GridRow {
                        overviewMetric(label: "校内 DNS", value: !overview.hasCompletedDetect ? "检测中..." : (overview.zjuDnsOK ? "已生效 (10.x)" : "未命中"))
                        overviewMetric(label: "系统代理", value: overview.proxyStatus)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .adaptiveSurfaceCard(cornerRadius: 12)
            .padding(.horizontal, 16)

            // Full-Height Adaptive Log Console
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(displayed) { entry in
                            Text(entry.text)
                                .font(AppTypography.monoLog)
                                .lineSpacing(2)
                                .foregroundStyle(logLineColor(entry.text))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(entry.id)
                        }
                    }
                    .padding(14)
                }
                .adaptiveSurfaceCard(cornerRadius: 14)
                .padding(.horizontal, 16)
                .onValueChange(of: logManager.lastEntryID) { lastID in
                    guard model.autoScrollEnabled, lastID > 0 else { return }
                    if let targetID = displayed.last?.id {
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(targetID, anchor: .bottom)
                        }
                    }
                }
            }

            // Bottom Action Bar aligned cleanly on the exact same 34pt baseline as the Left Dock
            HStack(spacing: 8) {
                Button {
                    model.autoScrollEnabled.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: model.autoScrollEnabled ? "arrow.down.to.line.circle.fill" : "pause.circle")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(model.autoScrollEnabled ? "滚动" : "暂停")
                    }
                }
                .buttonStyle(UniformDockButtonStyle(isActive: model.autoScrollEnabled, accent: AppDesign.accentBlue))
                .help(model.autoScrollEnabled ? "自动滚动中（点击暂停）" : "已暂停自动滚动（点击恢复）")

                Button {
                    logManager.clear(header: "ZJU Connect for Mac v\(AppState.appVersion) · 日志已清空")
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "trash")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("清空")
                    }
                }
                .buttonStyle(UniformDockButtonStyle(isActive: false))

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(logManager.fullLogText, forType: .string)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("复制")
                    }
                }
                .buttonStyle(UniformDockButtonStyle(isActive: false))

                Button {
                    onExport()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("导出")
                    }
                }
                .buttonStyle(UniformDockButtonStyle(isActive: false))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, bottomPadding)
        }
    }

    private func overviewMetric(label: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var filteredEntries: [LogEntry] {
        if model.logFilter == .all {
            return logManager.entries
        }
        return logManager.entries.filter { model.logFilter.matches($0.text) }
    }

    private func logLineColor(_ text: String) -> Color {
        if text.contains("失败") || text.contains("错误") || text.contains("[E]") {
            return AppDesign.dangerRed
        }
        if text.contains("警告") || text.contains("回退") || text.contains("断开") {
            return AppDesign.warningAmber
        }
        if text.contains("-> VPN") {
            return AppDesign.accentBlue
        }
        if text.contains("-> PROXY") {
            return AppDesign.proxyViolet
        }
        if text.contains("成功") || text.contains("KeepAlive") || text.contains("已恢复") {
            return AppDesign.successGreen
        }
        return .primary
    }
}

private extension View {
    /// Uses macOS 14+ two-parameter `onChange(of:)` while maintaining macOS 13 compatibility.
    @ViewBuilder
    func onValueChange<V: Equatable>(of value: V, perform action: @escaping (V) -> Void) -> some View {
        if #available(macOS 14.0, *) {
            self.onChange(of: value) { _, newValue in
                action(newValue)
            }
        } else {
            self.onChange(of: value, perform: action)
        }
    }
}
