import SwiftUI
import AppKit
import ZJUConnectCore

private enum SettingsCategory: String, CaseIterable, Identifiable {
    case common = "通用"
    case rvpn = "RVPN"
    case proxyCoexistence = "代理共存"
    case webLogin = "网页认证"
    case l2tp = "有线网 L2TP"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .common: return "person.crop.circle.fill"
        case .rvpn: return "lock.shield.fill"
        case .proxyCoexistence: return "arrow.triangle.branch"
        case .webLogin: return "globe"
        case .l2tp: return "cable.connector"
        }
    }
}

@MainActor
private final class SettingsDraftModel: ObservableObject {
    @Published var draft: AppSettings {
        didSet {
            if isApplied && draft != oldValue {
                isApplied = false
            }
        }
    }
    @Published var draftPassword: String {
        didSet {
            if isApplied && draftPassword != oldValue {
                isApplied = false
            }
        }
    }
    @Published var showPassword = false
    @Published var selectedCategory: SettingsCategory = .common
    @Published var movingForward = true
    @Published var showPortForwarding = false
    @Published var validationMessage: String?
    @Published var advisoryMessage: String?
    @Published var isApplied = false

    init(settings: AppSettings, password: String) {
        self.draft = settings
        self.draftPassword = password
    }

    func select(_ next: SettingsCategory) {
        let all = SettingsCategory.allCases
        let oldIdx = all.firstIndex(of: selectedCategory) ?? 0
        let newIdx = all.firstIndex(of: next) ?? 0
        guard oldIdx != newIdx else { return }
        movingForward = newIdx > oldIdx
        selectedCategory = next
    }
}

@MainActor
private final class PortForwardingDraftModel: ObservableObject {
    @Published var rulesText: String

    init(tcp: String, udp: String) {
        self.rulesText = PortForwardingParser.format(tcp: tcp, udp: udp)
    }
}

public struct SettingsView: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var theme = ThemeManager.shared
    @Environment(\.dismiss) private var dismiss

    @StateObject private var model: SettingsDraftModel
    @Namespace private var categoryPillNamespace

    public init(appState: AppState) {
        self.appState = appState
        _model = StateObject(wrappedValue: SettingsDraftModel(settings: appState.settings, password: appState.password))
    }

    public var body: some View {
        ZStack {
            AmbientGlassBackdrop(tone: .idle)

            VStack(alignment: .leading, spacing: 14) {
                UnifiedSheetHeader(
                    icon: "gearshape.fill",
                    title: "应用设置",
                    subtitle: "配置浙大网络账号、RVPN 参数、上游代理共存与校园网选项"
                )

                // Floating Liquid Glass Capsule Switcher (matches MainView & GuideSheet)
                HStack(spacing: 4) {
                    ForEach(SettingsCategory.allCases) { category in
                        let selected = model.selectedCategory == category
                        Button {
                            withAnimation(AppMotion.tabSwitch) {
                                model.select(category)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: category.icon)
                                    .font(.system(size: 11, weight: .semibold))
                                Text(category.rawValue)
                                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .foregroundStyle(selected ? .white : .secondary)
                            .background {
                                if selected {
                                    Capsule()
                                        .fill(AppDesign.accentBlue)
                                        .shadow(color: AppDesign.accentBlue.opacity(0.28), radius: 4, y: 1)
                                        .matchedGeometryEffect(id: "activeSettingsTab", in: categoryPillNamespace)
                                }
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
                .liquidGlassCapsule()

                // Adaptive Card Content with Direction-Aware Slide Transition
                ZStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            switch model.selectedCategory {
                            case .common:
                                commonTab
                            case .rvpn:
                                rvpnTab
                            case .proxyCoexistence:
                                proxyCoexistenceTab
                            case .webLogin:
                                webLoginTab
                            case .l2tp:
                                l2tpTab
                            }
                        }
                        .padding(.vertical, 2)
                        .padding(.horizontal, 1)
                    }
                    .id(model.selectedCategory)
                    .transition(AppMotion.directionalSlide(forward: model.movingForward))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .animation(AppMotion.tabSwitch, value: model.selectedCategory)

                // Unified Bottom Action Bar
                HStack(spacing: 10) {
                    Group {
                        if let validationMessage = model.validationMessage {
                            Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(AppTypography.caption)
                                .foregroundStyle(AppDesign.dangerRed)
                                .lineLimit(2)
                                .transition(.opacity)
                        } else if model.isApplied {
                            HStack(spacing: 6) {
                                Label("设置已保存", systemImage: "checkmark.circle.fill")
                                    .font(AppTypography.captionMedium)
                                    .foregroundStyle(AppDesign.successGreen)
                                if let advisory = model.advisoryMessage {
                                    Text("· \(advisory)")
                                        .font(AppTypography.caption)
                                        .foregroundStyle(AppDesign.warningAmber)
                                        .lineLimit(1)
                                }
                            }
                            .transition(.opacity)
                        }
                    }
                    .animation(AppMotion.quickFeedback, value: model.validationMessage)
                    .animation(AppMotion.quickFeedback, value: model.isApplied)

                    Spacer()

                    Button {
                        dismiss()
                    } label: {
                        Text(model.isApplied ? "关闭" : "取消")
                    }
                    .liquidGlassButton()
                    .keyboardShortcut(.cancelAction)

                    Button {
                        applySettings()
                    } label: {
                        Text("应用")
                    }
                    .liquidGlassProminentButton()
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(
            minWidth: 600, idealWidth: 620, maxWidth: 740,
            minHeight: 480, idealHeight: 530, maxHeight: 740
        )
        .sheet(isPresented: $model.showPortForwarding) {
            PortForwardingSheet(
                tcpPortForwarding: $model.draft.tcpPortForwarding,
                udpPortForwarding: $model.draft.udpPortForwarding
            )
        }
    }

    // MARK: - Unified Setting Cards

    private func settingsCard<Content: View>(
        title: String,
        subtitle: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AppTypography.sectionTitle)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                }
            }

            SubtleDivider()

            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .adaptiveSurfaceCard(cornerRadius: 14)
    }

    private func toggleRow(_ title: String, subtitle: String? = nil, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AppTypography.controlLabel)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
    }

    private func labeledFieldRow<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(AppTypography.controlLabel)
                .frame(width: 112, alignment: .leading)
            control()
        }
    }

    // MARK: - Tabs

    private var commonTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            settingsCard(
                title: "浙大网络账号",
                subtitle: "密码通过 macOS 钥匙串加密存储，不会以明文保存在配置中"
            ) {
                labeledFieldRow("网络账号") {
                    TextField("请输入学号 / 工号", text: $model.draft.username)
                        .font(AppTypography.body)
                        .textFieldStyle(.roundedBorder)
                }

                labeledFieldRow("网络密码") {
                    HStack(spacing: 8) {
                        if model.showPassword {
                            TextField("请输入网络密码", text: $model.draftPassword)
                                .font(AppTypography.body)
                                .textFieldStyle(.roundedBorder)
                        } else {
                            SecureField("请输入网络密码", text: $model.draftPassword)
                                .font(AppTypography.body)
                                .textFieldStyle(.roundedBorder)
                        }
                        Button {
                            model.showPassword.toggle()
                        } label: {
                            Label(model.showPassword ? "隐藏" : "显示", systemImage: model.showPassword ? "eye.slash" : "eye")
                        }
                        .buttonStyle(UniformCompactPillButtonStyle(isActive: model.showPassword))
                        .help(model.showPassword ? "隐藏密码" : "显示密码")
                    }
                }

                Text("提示：部分同学的校园网络密码与浙大统一身份认证密码不同，请填写上网专用密码。")
                    .font(AppTypography.caption)
                    .lineSpacing(2)
                    .foregroundStyle(.secondary)
            }

            settingsCard(
                title: "外观与主题",
                subtitle: "支持深浅外观切换，以及跟随 macOS 系统强调色（同步调整界面与应用图标色调）"
            ) {
                labeledFieldRow("外观模式") {
                    Picker("", selection: $model.draft.appearanceMode) {
                        ForEach(AppearanceMode.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                }

                SubtleDivider()

                labeledFieldRow("主题色") {
                    Picker("", selection: $model.draft.accentColorMode) {
                        ForEach(AccentColorMode.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                }

                let sysAccentName = ThemeManager.systemAccentDisplayName(for: ThemeManager.currentSystemAccentPreferenceCode())
                Text("当前 macOS 强调色：\(sysAccentName)。当系统为默认多色时保持默认蓝色，选定其他强调色时界面与应用图标同步跟随。")
                    .font(AppTypography.caption)
                    .lineSpacing(2)
                    .foregroundStyle(.secondary)
            }

            settingsCard(title: "启动行为") {
                toggleRow(
                    "开机启动（静默驻留菜单栏）",
                    subtitle: "登录 macOS 时自动在菜单栏后台启动",
                    isOn: $model.draft.autoStart
                )
                SubtleDivider()
                toggleRow(
                    "启动后自动连接",
                    subtitle: "打开应用时自动按上次模式建立连接",
                    isOn: $model.draft.connectAfterStart
                )
            }

            settingsCard(title: "软件版本与更新") {
                toggleRow(
                    "启动时自动检查更新",
                    subtitle: "打开应用时静默检查 GitHub 新版本，仅发现更新时在主界面轻提示",
                    isOn: $model.draft.autoCheckUpdates
                )
                SubtleDivider()
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("当前版本 v\(AppState.appVersion)")
                            .font(AppTypography.controlLabel)
                        Text(appState.updateStatusText ?? "联动 GitHub Releases 检测新版本")
                            .font(AppTypography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if let available = appState.availableUpdate {
                        Button {
                            appState.presentUpdateSheet(available)
                        } label: {
                            Label("查看 \(available.tagName)", systemImage: "arrow.down.circle")
                        }
                        .buttonStyle(UniformCompactPillButtonStyle(isActive: true))
                    }
                    Button {
                        Task { await appState.checkForUpdates(interactive: true) }
                    } label: {
                        HStack(spacing: 5) {
                            if appState.isCheckingUpdates {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                            Text(appState.isCheckingUpdates ? "检查中..." : "检查更新")
                        }
                    }
                    .buttonStyle(UniformCompactPillButtonStyle())
                    .disabled(appState.isCheckingUpdates)
                }
            }
        }
    }

    private var rvpnTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            settingsCard(title: "服务器与认证") {
                labeledFieldRow("RVPN 协议") {
                    Picker("", selection: $model.draft.rvpnProtocol) {
                        ForEach(RVPNProtocol.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                }

                labeledFieldRow("登录方式") {
                    Picker("", selection: $model.draft.authAccountType) {
                        ForEach(AuthAccountType.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                labeledFieldRow("服务器地址") {
                    TextField("rvpn.zju.edu.cn", text: $model.draft.serverAddress)
                        .font(AppTypography.mono)
                        .textFieldStyle(.roundedBorder)
                }

                SubtleDivider()

                HStack(spacing: 16) {
                    portInputField(label: "服务器端口", value: $model.draft.serverPort)
                    portInputField(label: "SOCKS5 端口", value: $model.draft.socks5Port)
                }

                HStack(spacing: 16) {
                    portInputField(label: "HTTP 端口", value: $model.draft.httpPort)
                    portInputField(label: "重连等待 (s)", value: $model.draft.rvpnReconnectTime)
                }
            }

            settingsCard(title: "连接与高级选项") {
                toggleRow("连接就绪后自动接管系统代理", isOn: $model.draft.autoSetProxy)
                SubtleDivider()
                toggleRow("自动选择最佳线路", isOn: $model.draft.multiLine)
                SubtleDivider()
                toggleRow("断线自动重连", isOn: $model.draft.rvpnAutoReconnect)
                SubtleDivider()
                toggleRow("自动设置路由（TUN 模式）", isOn: $model.draft.autoAddRoute)
                SubtleDivider()
                toggleRow("DNS 劫持（TUN 模式）", isOn: $model.draft.hijackDns)
                SubtleDivider()
                toggleRow("代理全部流量（仅调试用）", isOn: $model.draft.proxyAll)
                SubtleDivider()
                toggleRow("调试模式", isOn: $model.draft.debugMode)
                SubtleDivider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("TCP / UDP 端口转发")
                            .font(AppTypography.controlLabel)
                        let ruleCount = PortForwardingParser.format(
                            tcp: model.draft.tcpPortForwarding,
                            udp: model.draft.udpPortForwarding
                        ).split(separator: "\n").count
                        Text(ruleCount > 0 ? "已配置 \(ruleCount) 条转发规则" : "支持映射校内 RDP / SSH 等服务到本地端口")
                            .font(AppTypography.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        model.showPortForwarding = true
                    } label: {
                        Label("编辑规则...", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(UniformCompactPillButtonStyle())
                }
            }
        }
    }

    private func portInputField(label: String, value: Binding<Int>) -> some View {
        HStack {
            Text(label)
                .font(AppTypography.caption)
                .foregroundStyle(.secondary)
            Spacer()
            TextField("", value: value, format: .number.grouping(.never))
                .font(AppTypography.mono)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 82)
        }
    }

    private var proxyCoexistenceTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            settingsCard(
                title: "与其他本地代理工具智能共存",
                subtitle: "校内网与学术数据库走 RVPN，其余流量自动串联上游代理"
            ) {
                toggleRow(
                    "非校网流量转发给上游 HTTP 代理",
                    isOn: $model.draft.enableDialDirectProxy
                )

                HStack(spacing: 8) {
                    TextField("例如 http://127.0.0.1:7890", text: $model.draft.dialDirectProxy)
                        .font(AppTypography.mono)
                        .textFieldStyle(.roundedBorder)
                        .disabled(!model.draft.enableDialDirectProxy)

                    Button {
                        let excludedHTTP = model.draft.httpPort
                        let excludedSocks = model.draft.socks5Port
                        Task {
                            let detected = await Task.detached(priority: .userInitiated) {
                                SystemProxyService.detectExternalHTTPProxyURL(
                                    excludingHTTPPort: excludedHTTP,
                                    excludingSocksPort: excludedSocks
                                )
                            }.value
                            if let detected {
                                model.draft.dialDirectProxy = detected
                                model.draft.enableDialDirectProxy = true
                                model.validationMessage = nil
                            } else {
                                model.validationMessage = "未检测到正在运行的其他系统 HTTP 代理，请手动填写（如 http://127.0.0.1:7890）"
                            }
                        }
                    } label: {
                        Label("自动检测", systemImage: "sparkle.magnifyingglass")
                    }
                    .buttonStyle(UniformCompactPillButtonStyle())
                }

                Text("目前仅支持 HTTP 代理（如本地代理工具的混合端口）。若上游代理未启动或中途退出，内置智能中继会自动无缝回退直连并提醒；重新启动后自动切回，全程无需重连 RVPN。")
                    .font(AppTypography.caption)
                    .lineSpacing(2.5)
                    .foregroundStyle(.secondary)
            }

            settingsCard(title: "系统代理保护") {
                toggleRow(
                    "断开或退出时自动恢复原系统代理",
                    subtitle: "接管系统代理前自动备份原配置；断开时若原代理仍在运行则还原，否则清空系统代理",
                    isOn: $model.draft.restorePreviousProxy
                )
            }
        }
    }

    private var webLoginTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            settingsCard(
                title: "网页认证门户",
                subtitle: "适用于 ZJUWLAN 与宿舍有线网 Web 认证"
            ) {
                toggleRow(
                    "海宁国际校区（zjuwlan.intl.zju.edu.cn）",
                    isOn: $model.draft.intlUrl
                )
                SubtleDivider()
                toggleRow(
                    "自定义认证登录 URL",
                    isOn: $model.draft.enableCustomUrl
                )

                labeledFieldRow("自定义 URL") {
                    TextField("https://net.zju.edu.cn", text: $model.draft.customUrl)
                        .font(AppTypography.mono)
                        .textFieldStyle(.roundedBorder)
                        .disabled(!model.draft.enableCustomUrl)
                }
            }
        }
    }

    private var l2tpTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            settingsCard(
                title: "系统 L2TP 配置",
                subtitle: "需与 macOS「系统设置 → VPN」中的 L2TP 名称一致"
            ) {
                labeledFieldRow("L2TP VPN 名称") {
                    TextField("ZJUVPN", text: $model.draft.l2tpName)
                        .font(AppTypography.mono)
                        .textFieldStyle(.roundedBorder)
                }
                Text("建议仅使用英文字母或数字（默认 ZJUVPN），避免系统命令行调用异常。")
                    .font(AppTypography.caption)
                    .foregroundStyle(.secondary)
            }

            settingsCard(title: "断线检测与自动重连") {
                toggleRow(
                    "自动检测互联网连接并重连",
                    isOn: $model.draft.l2tpAutoReconnect
                )
                SubtleDivider()
                labeledFieldRow("检测公网 IP") {
                    TextField("223.5.5.5", text: $model.draft.l2tpCheckIp)
                        .font(AppTypography.mono)
                        .textFieldStyle(.roundedBorder)
                        .disabled(!model.draft.l2tpAutoReconnect)
                        .help("可以 ping 的公网 IP，用于检测是否有互联网连接（默认 223.5.5.5）")
                }
                labeledFieldRow("检测间隔 (秒)") {
                    HStack {
                        TextField("", value: $model.draft.l2tpCheckTime, format: .number.grouping(.never))
                            .font(AppTypography.mono)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 82)
                            .disabled(!model.draft.l2tpAutoReconnect)
                        Spacer()
                    }
                }
            }
        }
    }

    // MARK: - Validation & Save

    private func applySettings() {
        // Flush any uncommitted numeric TextField edits on macOS before reading `model.draft`.
        NSApp.keyWindow?.makeFirstResponder(nil)
        model.validationMessage = nil
        model.advisoryMessage = nil

        let trimmedServer = model.draft.serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedServer.isEmpty else {
            withAnimation(AppMotion.tabSwitch) { model.select(.rvpn) }
            model.validationMessage = "RVPN 服务器地址不能为空"
            return
        }
        model.draft.serverAddress = trimmedServer

        if model.draft.serverPort < 1 || model.draft.serverPort > 65535
            || model.draft.socks5Port < 1 || model.draft.socks5Port > 65535
            || model.draft.httpPort < 1 || model.draft.httpPort > 65535 {
            withAnimation(AppMotion.tabSwitch) { model.select(.rvpn) }
            model.validationMessage = "端口号必须在 1 - 65535 之间"
            return
        }

        if model.draft.socks5Port == model.draft.httpPort {
            withAnimation(AppMotion.tabSwitch) { model.select(.rvpn) }
            model.validationMessage = "SOCKS5 端口与 HTTP 端口不能相同"
            return
        }

        if model.draft.enableDialDirectProxy {
            let normalized = AppSettings.normalizeHTTPProxyURL(model.draft.dialDirectProxy)
            guard AppSettings.isValidHTTPProxyURL(normalized) else {
                withAnimation(AppMotion.tabSwitch) { model.select(.proxyCoexistence) }
                model.validationMessage = "上游代理格式无效，请填写 HTTP 代理地址（例如 http://127.0.0.1:7890）"
                return
            }
            if let url = URL(string: normalized),
               let host = url.host?.lowercased(),
               (host == "127.0.0.1" || host == "localhost" || host == "::1"),
               url.port == model.draft.httpPort || url.port == model.draft.socks5Port {
                withAnimation(AppMotion.tabSwitch) { model.select(.proxyCoexistence) }
                model.validationMessage = "上游代理端口不能与 ZJU Connect 自身端口相同，避免代理死循环"
                return
            }
            model.draft.dialDirectProxy = normalized
        }

        if model.draft.rvpnReconnectTime < 1 || model.draft.rvpnReconnectTime > 86400 {
            withAnimation(AppMotion.tabSwitch) { model.select(.rvpn) }
            model.validationMessage = "自动重连时间必须在 1 - 86400 秒之间"
            return
        }

        if model.draft.enableCustomUrl {
            let custom = model.draft.customUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: custom),
                  let scheme = url.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https"),
                  let host = url.host, !host.isEmpty else {
                withAnimation(AppMotion.tabSwitch) { model.select(.webLogin) }
                model.validationMessage = "自定义认证门户地址无效，请填写 http:// 或 https:// 开头的网址"
                return
            }
            model.draft.customUrl = custom
        }

        let trimmedL2tpName = model.draft.l2tpName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedL2tpName.isEmpty else {
            withAnimation(AppMotion.tabSwitch) { model.select(.l2tp) }
            model.validationMessage = "L2TP VPN 名称不能为空"
            return
        }
        model.draft.l2tpName = trimmedL2tpName

        let checkIp = model.draft.l2tpCheckIp.trimmingCharacters(in: .whitespacesAndNewlines)
        if model.draft.l2tpAutoReconnect {
            if checkIp.isEmpty {
                withAnimation(AppMotion.tabSwitch) { model.select(.l2tp) }
                model.validationMessage = "检测使用的 IP 不能为空"
                return
            }
            if !AppSettings.isValidIPv4(checkIp) {
                withAnimation(AppMotion.tabSwitch) { model.select(.l2tp) }
                model.validationMessage = "请填写有效的 IPv4 地址（例如 223.5.5.5）"
                return
            }
        } else if !checkIp.isEmpty && !AppSettings.isValidIPv4(checkIp) {
            withAnimation(AppMotion.tabSwitch) { model.select(.l2tp) }
            model.validationMessage = "请填写有效的 IPv4 地址（例如 223.5.5.5）"
            return
        }
        model.draft.l2tpCheckIp = checkIp.isEmpty ? "223.5.5.5" : checkIp

        if model.draft.l2tpCheckTime < 5 || model.draft.l2tpCheckTime > 86400 {
            withAnimation(AppMotion.tabSwitch) { model.select(.l2tp) }
            model.validationMessage = "检测时间间隔必须在 5 - 86400 秒之间"
            return
        }

        let lettersOnly = trimmedL2tpName.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil
        if !lettersOnly {
            model.advisoryMessage = "建议 L2TP 名称仅使用英文字母或数字"
        }

        appState.saveSettings(model.draft, newPassword: model.draftPassword)
        model.isApplied = true
    }
}

public struct PortForwardingSheet: View {
    @Binding var tcpPortForwarding: String
    @Binding var udpPortForwarding: String
    @Environment(\.dismiss) private var dismiss

    @StateObject private var model: PortForwardingDraftModel

    public init(tcpPortForwarding: Binding<String>, udpPortForwarding: Binding<String>) {
        self._tcpPortForwarding = tcpPortForwarding
        self._udpPortForwarding = udpPortForwarding
        _model = StateObject(
            wrappedValue: PortForwardingDraftModel(
                tcp: tcpPortForwarding.wrappedValue,
                udp: udpPortForwarding.wrappedValue
            )
        )
    }

    public var body: some View {
        ZStack {
            AmbientGlassBackdrop(tone: .idle)

            VStack(alignment: .leading, spacing: 14) {
                UnifiedSheetHeader(
                    icon: "arrow.left.arrow.right.circle.fill",
                    title: "端口转发规则",
                    subtitle: "一行一条（支持 TCP / UDP），保存并重连 RVPN 后生效"
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text("• RDP 示例：TCP,127.0.0.1:9850,10.10.98.98:13389")
                        .font(AppTypography.mono)
                        .foregroundStyle(.secondary)
                    Text("• SSH 示例：TCP,0.0.0.0:9852,10.10.98.98:2222")
                        .font(AppTypography.mono)
                        .foregroundStyle(.secondary)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .adaptiveSurfaceCard(cornerRadius: 12)

                TextEditor(text: $model.rulesText)
                    .font(AppTypography.mono)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 150, maxHeight: .infinity)
                    .padding(8)
                    .adaptiveSurfaceCard(cornerRadius: 12)

                HStack {
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Text("取消")
                    }
                    .liquidGlassButton()
                    .keyboardShortcut(.cancelAction)

                    Button {
                        let parsed = PortForwardingParser.parse(text: model.rulesText)
                        tcpPortForwarding = parsed.tcp
                        udpPortForwarding = parsed.udp
                        dismiss()
                    } label: {
                        Text("确定")
                    }
                    .liquidGlassProminentButton()
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(
            minWidth: 520, idealWidth: 520, maxWidth: 680,
            minHeight: 380, idealHeight: 400, maxHeight: 620
        )
    }
}
