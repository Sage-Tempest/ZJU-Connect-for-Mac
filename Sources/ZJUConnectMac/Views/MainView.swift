import SwiftUI
import AppKit
import ZJUConnectCore

public struct MainView: View {
    @ObservedObject var appState: AppState

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        HSplitView {
            logPanel
                .frame(minWidth: 380, idealWidth: 450, maxWidth: .infinity)

            controlPanel
                .frame(minWidth: 310, idealWidth: 350, maxWidth: 420)
        }
        .frame(minWidth: 740, minHeight: 440)
        .sheet(isPresented: $appState.showSettings) {
            SettingsView(appState: appState)
        }
        .sheet(isPresented: $appState.showDiagnosis) {
            DiagnosisSheet(appState: appState)
        }
        .sheet(isPresented: $appState.showAbout) {
            AboutSheet()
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
        .alert(item: $appState.activeAlert) { alert in
            if let url = alert.linkURL, let linkTitle = alert.linkTitle {
                Alert(
                    title: Text(alert.title),
                    message: Text(alert.message),
                    primaryButton: .default(Text(linkTitle)) {
                        NSWorkspace.shared.open(url)
                    },
                    secondaryButton: .cancel(Text("关闭"))
                )
            } else {
                Alert(
                    title: Text(alert.title),
                    message: Text(alert.message),
                    dismissButton: .default(Text("确定"))
                )
            }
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
        .alert("设置静态路由", isPresented: Binding(
            get: { appState.pendingStaticRouteGateway != nil },
            set: { if !$0 { appState.pendingStaticRouteGateway = nil } }
        )) {
            Button("取消", role: .cancel) {
                appState.pendingStaticRouteGateway = nil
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
    }

    // MARK: - Left Log Panel

    private var logPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Label("运行日志", systemImage: "terminal")
                    .font(.headline)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(appState.logManager.fullLogText, forType: .string)
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help("复制全部日志")

                Button {
                    appState.exportLogs()
                } label: {
                    Label("导出日志", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("导出日志到文件")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(appState.logManager.entries) { entry in
                            Text(entry.text)
                                .font(.system(size: 11.5, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(entry.id)
                        }
                    }
                    .padding(10)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .onChange(of: appState.logManager.lastEntryID) { lastID in
                    if lastID > 0 {
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Right Control Panel

    private var controlPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.0, green: 0.25, blue: 0.55), Color(red: 0.04, green: 0.45, blue: 0.80)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 40, height: 40)
                        Image(systemName: "network.badge.shield.half.filled")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("ZJU Connect for Mac")
                            .font(.title3.weight(.semibold))
                        Text(appState.systemInfoLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                // Live status badge
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 8, height: 8)
                    Text(appState.statusSummary)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            }

            Divider()

            // Mode Picker
            VStack(alignment: .leading, spacing: 8) {
                Text("工作模式")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)

                Picker("工作模式", selection: Binding(
                    get: { appState.mode },
                    set: { newMode in
                        guard newMode != appState.mode else { return }
                        Task { await appState.switchMode(to: newMode) }
                    }
                )) {
                    ForEach(WorkMode.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(appState.modeSelectionDisabled)
            }

            // Mode-specific Controls
            Group {
                switch appState.mode {
                case .rvpn:
                    rvpnSection
                case .webLogin:
                    webLoginSection
                case .l2tp:
                    l2tpSection
                }
            }

            Spacer()

            Divider()

            // Action Buttons
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Button {
                        Task { await appState.performPrimaryAction() }
                    } label: {
                        HStack {
                            if appState.isBusy {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: primaryButtonIcon)
                            }
                            Text(primaryButtonTitle)
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isPrimaryActive ? .red : .accentColor)
                    .disabled(appState.isBusy)

                    if appState.mode == .rvpn && appState.isRvpnConnected && !appState.settings.tunMode {
                        Button {
                            Task { await appState.toggleSystemProxy() }
                        } label: {
                            Text(
                                appState.isSystemProxySet
                                    ? (appState.backedUpProxySummary != nil ? "恢复原代理" : "清除系统代理")
                                    : "设置系统代理"
                            )
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.bordered)
                        .disabled(appState.isBusy || appState.isUpdatingProxy)
                    }
                }

                // Utility footer
                HStack(spacing: 8) {
                    Button {
                        appState.showSettings = true
                    } label: {
                        Label("设置", systemImage: "gearshape")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        Task { await appState.runNetworkDiagnosis() }
                    } label: {
                        Label("网络诊断", systemImage: "stethoscope")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(16)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Mode Subsections

    private var rvpnSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(
                get: { appState.settings.tunMode },
                set: { newVal in
                    var updated = appState.settings
                    updated.tunMode = newVal
                    appState.settings = updated
                    appState.persistQuickState()
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("TUN 模式")
                        .font(.body)
                    Text("启用虚拟网卡全局代理（连接时将请求管理员权限）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(appState.isRvpnConnected || appState.isBusy)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("协议 / 服务器")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(appState.settings.rvpnProtocol.rawValue) · \(appState.settings.serverAddress):\(appState.settings.serverPort)")
                        .font(.caption.monospaced())
                }
                HStack {
                    Text("本地代理端口")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("SOCKS5 :\(appState.settings.socks5Port)  HTTP :\(appState.settings.httpPort)")
                        .font(.caption.monospaced())
                }
                if !appState.settings.resolvedDialDirectProxy.isEmpty {
                    HStack {
                        Text("非校网上游代理")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if appState.isRvpnConnected, let relayState = appState.upstreamRelayState {
                            switch relayState {
                            case .upstreamActive:
                                Text("\(appState.settings.resolvedDialDirectProxy) · 正常")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.green)
                            case .directFallback:
                                Text("已自动回退直连")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.orange)
                            }
                        } else {
                            Text(appState.settings.resolvedDialDirectProxy)
                                .font(.caption.monospaced())
                                .foregroundStyle(.blue)
                        }
                    }
                }
            }
            .padding(10)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var webLoginSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("网络接口")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    Task { await appState.refreshInterfaces() }
                } label: {
                    Label("刷新接口", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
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

            HStack {
                Text("认证地址")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(appState.settings.resolvedWebLoginURL)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(10)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var l2tpSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("系统 VPN 名称")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(appState.settings.l2tpName)
                        .font(.caption.monospaced())
                }
                HStack {
                    Text("l2tpnoipsec 状态")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    let ok = L2TPService.hasPPPNoIPSecOptions()
                    Text(ok ? "已配置" : "未配置")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ok ? .green : .orange)
                }
            }
            .padding(10)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))

            HStack(spacing: 8) {
                Button("创建 L2TP VPN") {
                    appState.showCreateL2tpConfirm = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(appState.isL2tpConnected || appState.isBusy)

                Button("设置静态路由") {
                    Task { await appState.requestSetStaticRoutes() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(appState.isBusy)
            }
        }
    }

    // MARK: - Helpers

    private var statusDotColor: Color {
        if appState.isBusy { return .orange }
        return isPrimaryActive ? .green : .secondary
    }

    private var isPrimaryActive: Bool {
        switch appState.mode {
        case .rvpn: return appState.isRvpnConnected
        case .webLogin: return appState.isWebLogged
        case .l2tp: return appState.isL2tpConnected
        }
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
