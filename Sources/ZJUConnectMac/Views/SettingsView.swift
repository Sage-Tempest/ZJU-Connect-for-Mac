import SwiftUI
import ZJUConnectCore

private enum SettingsCategory: String, CaseIterable, Identifiable {
    case common = "通用"
    case rvpn = "RVPN"
    case proxyCoexistence = "代理共存"
    case webLogin = "网页认证"
    case l2tp = "有线 L2TP"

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

    var badgeColor: Color {
        switch self {
        case .common: return AppDesign.accentBlue
        case .rvpn: return AppDesign.brandBrightBlue
        case .proxyCoexistence: return AppDesign.proxyViolet
        case .webLogin: return AppDesign.successGreen
        case .l2tp: return AppDesign.warningAmber
        }
    }
}

@MainActor
private final class SettingsDraftModel: ObservableObject {
    @Published var draft: AppSettings
    @Published var draftPassword: String
    @Published var showPassword = false
    @Published var selectedCategory: SettingsCategory = .common
    @Published var showPortForwarding = false
    @Published var validationMessage: String?
    @Published var isApplied = false

    init(settings: AppSettings, password: String) {
        self.draft = settings
        self.draftPassword = password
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
    @Environment(\.dismiss) private var dismiss

    @StateObject private var model: SettingsDraftModel
    @Namespace private var sidebarNamespace

    public init(appState: AppState) {
        self.appState = appState
        _model = StateObject(wrappedValue: SettingsDraftModel(settings: appState.settings, password: appState.password))
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // macOS System Settings style Sidebar with Smooth Sliding Highlight
                VStack(alignment: .leading, spacing: 6) {
                    Text("设置")
                        .font(AppTypography.sheetTitle)
                        .padding(.horizontal, 12)
                        .padding(.top, 16)
                        .padding(.bottom, 8)

                    ForEach(SettingsCategory.allCases) { category in
                        let selected = model.selectedCategory == category
                        Button {
                            withAnimation(AppMotion.tabSwitch) {
                                model.selectedCategory = category
                            }
                        } label: {
                            HStack(spacing: 10) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(category.badgeColor.gradient)
                                        .frame(width: 24, height: 24)
                                    Image(systemName: category.icon)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.white)
                                }
                                Text(category.rawValue)
                                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .primary : .secondary)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(AppDesign.accentBlue.opacity(0.16))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .strokeBorder(AppDesign.accentBlue.opacity(0.25), lineWidth: 0.8)
                                        )
                                        .matchedGeometryEffect(id: "activeSettingsRow", in: sidebarNamespace)
                                }
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()
                }
                .padding(.horizontal, 10)
                .frame(width: 172)
                .background(.ultraThinMaterial)

                Divider().opacity(0.45)

                // Detail Content with Lightweight Cross-Fade
                ZStack {
                    Group {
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
                    .id(model.selectedCategory)
                    .transition(AppMotion.subtleRise)
                }
                .animation(AppMotion.contentFade, value: model.selectedCategory)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider().opacity(0.45)

            // Bottom Action Bar
            HStack(spacing: 10) {
                Group {
                    if let validationMessage = model.validationMessage {
                        Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(AppTypography.caption)
                            .foregroundStyle(AppDesign.dangerRed)
                            .lineLimit(2)
                            .transition(.opacity)
                    } else if model.isApplied {
                        Label("设置已保存", systemImage: "checkmark.circle.fill")
                            .font(AppTypography.captionMedium)
                            .foregroundStyle(AppDesign.successGreen)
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
                        .font(AppTypography.buttonLabel)
                }
                .liquidGlassButton()
                .controlSize(.regular)
                .keyboardShortcut(.cancelAction)

                Button {
                    applySettings()
                } label: {
                    Text("应用")
                        .font(AppTypography.buttonLabel)
                }
                .liquidGlassProminentButton(tint: AppDesign.accentBlue)
                .controlSize(.regular)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial)
        }
        .frame(width: 700, height: 500)
        .sheet(isPresented: $model.showPortForwarding) {
            PortForwardingSheet(
                tcpPortForwarding: $model.draft.tcpPortForwarding,
                udpPortForwarding: $model.draft.udpPortForwarding
            )
        }
    }

    // MARK: - Detail Forms

    private var commonTab: some View {
        Form {
            Section("浙大网络账号（密码安全保存于 macOS 钥匙串）") {
                TextField("网络账号", text: $model.draft.username)
                    .textFieldStyle(.roundedBorder)

                HStack {
                    if model.showPassword {
                        TextField("网络密码", text: $model.draftPassword)
                            .textFieldStyle(.roundedBorder)
                    } else {
                        SecureField("网络密码", text: $model.draftPassword)
                            .textFieldStyle(.roundedBorder)
                    }
                    Button {
                        model.showPassword.toggle()
                    } label: {
                        Label(model.showPassword ? "隐藏" : "显示", systemImage: model.showPassword ? "eye.slash" : "eye")
                            .font(AppTypography.captionMedium)
                    }
                    .liquidGlassButton()
                    .controlSize(.small)
                    .help(model.showPassword ? "隐藏密码" : "显示密码")
                }
                Text("注意：网络密码和浙大通行证密码可能不同。")
                    .font(AppTypography.caption)
                    .foregroundStyle(.secondary)
            }

            Section("启动行为") {
                Toggle("开机启动（静默驻留菜单栏）", isOn: $model.draft.autoStart)
                Toggle("启动后自动连接", isOn: $model.draft.connectAfterStart)
            }
        }
        .formStyle(.grouped)
    }

    private var rvpnTab: some View {
        Form {
            Section("服务器与认证") {
                Picker("RVPN 协议", selection: $model.draft.rvpnProtocol) {
                    ForEach(RVPNProtocol.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                Picker("登录方式", selection: $model.draft.authAccountType) {
                    ForEach(AuthAccountType.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                TextField("服务器地址", text: $model.draft.serverAddress)
                    .textFieldStyle(.roundedBorder)

                HStack(spacing: 16) {
                    LabeledContent("服务器端口") {
                        TextField("", value: $model.draft.serverPort, format: .number.grouping(.never))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 80)
                    }
                    LabeledContent("SOCKS5 端口") {
                        TextField("", value: $model.draft.socks5Port, format: .number.grouping(.never))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 80)
                    }
                }

                HStack(spacing: 16) {
                    LabeledContent("HTTP 端口") {
                        TextField("", value: $model.draft.httpPort, format: .number.grouping(.never))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 80)
                    }
                    LabeledContent("重连等待 (s)") {
                        TextField("", value: $model.draft.rvpnReconnectTime, format: .number.grouping(.never))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 80)
                    }
                }
            }

            Section("连接与高级选项") {
                Toggle("连接就绪后自动接管系统代理", isOn: $model.draft.autoSetProxy)
                Toggle("自动选择最佳线路", isOn: $model.draft.multiLine)
                Toggle("断线自动重连", isOn: $model.draft.rvpnAutoReconnect)
                Toggle("代理全部流量（仅调试用）", isOn: $model.draft.proxyAll)
                Toggle("自动设置路由（TUN 模式）", isOn: $model.draft.autoAddRoute)
                Toggle("DNS 劫持（TUN 模式）", isOn: $model.draft.hijackDns)
                Toggle("调试模式", isOn: $model.draft.debugMode)

                HStack {
                    Text("TCP / UDP 端口转发")
                    Spacer()
                    Button("编辑规则...") {
                        model.showPortForwarding = true
                    }
                    .liquidGlassButton()
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var proxyCoexistenceTab: some View {
        Form {
            Section("与 Clash 等代理工具智能共存") {
                Toggle("非校网流量转发给上游 HTTP 代理", isOn: $model.draft.enableDialDirectProxy)

                HStack(spacing: 8) {
                    TextField("例如 http://127.0.0.1:7897", text: $model.draft.dialDirectProxy)
                        .textFieldStyle(.roundedBorder)
                        .disabled(!model.draft.enableDialDirectProxy)

                    Button("自动检测") {
                        if let detected = SystemProxyService.detectExternalHTTPProxyURL(
                            excludingHTTPPort: model.draft.httpPort,
                            excludingSocksPort: model.draft.socks5Port
                        ) {
                            model.draft.dialDirectProxy = detected
                            model.draft.enableDialDirectProxy = true
                            model.validationMessage = nil
                        } else {
                            model.validationMessage = "未检测到正在运行的其他系统 HTTP 代理，请手动填写（如 http://127.0.0.1:7897）"
                        }
                    }
                    .liquidGlassButton()
                    .controlSize(.small)
                }

                Text("未命中校内网与学术数据库的流量自动转发给上游代理（目前仅支持 HTTP 代理，如 Clash 混合端口）。\n若上游代理未启动或中途退出，客户端内置中继会自动无缝切为直连并弹窗提醒；重新启动后自动切回，全程无需重连 RVPN。")
                    .font(AppTypography.caption)
                    .lineSpacing(2.5)
                    .foregroundStyle(.secondary)
            }

            Section("系统代理保护") {
                Toggle("断开或退出时自动恢复原系统代理", isOn: $model.draft.restorePreviousProxy)
                Text("连接 RVPN 接管系统代理时会自动备份原有代理配置；断开时若原代理仍在运行则自动还原，若已关闭则自动清空系统代理。")
                    .font(AppTypography.caption)
                    .lineSpacing(2.5)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var webLoginTab: some View {
        Form {
            Section("网页认证门户") {
                Toggle("是否为海宁校区（zjuwlan.intl.zju.edu.cn）", isOn: $model.draft.intlUrl)
                Toggle("是否自定义登录 URL", isOn: $model.draft.enableCustomUrl)
                TextField("自定义登录 URL", text: $model.draft.customUrl)
                    .textFieldStyle(.roundedBorder)
                    .disabled(!model.draft.enableCustomUrl)
            }
        }
        .formStyle(.grouped)
    }

    private var l2tpTab: some View {
        Form {
            Section("系统 L2TP 配置") {
                TextField("L2TP VPN 名称", text: $model.draft.l2tpName)
                    .textFieldStyle(.roundedBorder)
                Text("建议仅使用英文字母（默认 ZJUVPN），需与 macOS 系统设置中的 VPN 名称一致。")
                    .font(AppTypography.caption)
                    .foregroundStyle(.secondary)
            }

            Section("断线检测与自动重连") {
                Toggle("自动检测互联网连接并重连", isOn: $model.draft.l2tpAutoReconnect)
                TextField("检测使用的公网 IP", text: $model.draft.l2tpCheckIp)
                    .textFieldStyle(.roundedBorder)
                    .help("可以 ping 的公网 IP，用于检测是否有互联网连接（默认 223.5.5.5）")
                LabeledContent("检测时间间隔 (s)") {
                    TextField("", value: $model.draft.l2tpCheckTime, format: .number.grouping(.never))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Validation & Save

    private func applySettings() {
        model.validationMessage = nil

        if model.draft.serverPort < 1 || model.draft.serverPort > 65535
            || model.draft.socks5Port < 1 || model.draft.socks5Port > 65535
            || model.draft.httpPort < 1 || model.draft.httpPort > 65535 {
            model.selectedCategory = .rvpn
            model.validationMessage = "端口号必须在 1 - 65535 之间"
            return
        }

        if model.draft.socks5Port == model.draft.httpPort {
            model.selectedCategory = .rvpn
            model.validationMessage = "SOCKS5 端口与 HTTP 端口不能相同"
            return
        }

        if model.draft.enableDialDirectProxy {
            let normalized = AppSettings.normalizeHTTPProxyURL(model.draft.dialDirectProxy)
            guard AppSettings.isValidHTTPProxyURL(normalized) else {
                model.selectedCategory = .proxyCoexistence
                model.validationMessage = "上游代理格式无效，请填写 HTTP 代理地址（例如 http://127.0.0.1:7897）"
                return
            }
            if let url = URL(string: normalized),
               let host = url.host?.lowercased(),
               (host == "127.0.0.1" || host == "localhost"),
               url.port == model.draft.httpPort || url.port == model.draft.socks5Port {
                model.selectedCategory = .proxyCoexistence
                model.validationMessage = "上游代理端口不能与 ZJU Connect 自身端口相同，避免代理死循环"
                return
            }
            model.draft.dialDirectProxy = normalized
        }

        if model.draft.rvpnReconnectTime < 1 || model.draft.rvpnReconnectTime > 86400 {
            model.selectedCategory = .rvpn
            model.validationMessage = "自动重连时间必须在 1 - 86400 秒之间"
            return
        }

        let checkIp = model.draft.l2tpCheckIp.trimmingCharacters(in: .whitespacesAndNewlines)
        if model.draft.l2tpAutoReconnect && checkIp.isEmpty {
            model.selectedCategory = .l2tp
            model.validationMessage = "检测使用的 IP 不能为空"
            return
        }
        if !AppSettings.isValidIPv4(checkIp) {
            model.selectedCategory = .l2tp
            model.validationMessage = "请填写有效的 IPv4 地址（例如 223.5.5.5）"
            return
        }
        model.draft.l2tpCheckIp = checkIp

        if model.draft.l2tpCheckTime < 1 || model.draft.l2tpCheckTime > 86400 {
            model.selectedCategory = .l2tp
            model.validationMessage = "检测时间间隔必须在 1 - 86400 秒之间"
            return
        }

        let lettersOnly = model.draft.l2tpName.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil
        if !lettersOnly {
            model.validationMessage = "提示：建议 L2TP VPN 名称仅使用英文字母或数字以避免系统调用异常"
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

            TextEditor(text: $model.rulesText)
                .font(AppTypography.mono)
                .frame(minHeight: 160)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
                )

            HStack {
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Text("取消")
                        .font(AppTypography.buttonLabel)
                }
                .liquidGlassButton()
                .controlSize(.regular)
                .keyboardShortcut(.cancelAction)

                Button {
                    let parsed = PortForwardingParser.parse(text: model.rulesText)
                    tcpPortForwarding = parsed.tcp
                    udpPortForwarding = parsed.udp
                    dismiss()
                } label: {
                    Text("确定")
                        .font(AppTypography.buttonLabel)
                }
                .liquidGlassProminentButton(tint: AppDesign.accentBlue)
                .controlSize(.regular)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520, height: 350)
    }
}
