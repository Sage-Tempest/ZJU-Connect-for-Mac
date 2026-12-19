import Foundation
import SwiftUI
import AppKit
import UserNotifications
import ZJUConnectCore

public struct AlertMessage: Identifiable {
    public let id = UUID()
    public let title: String
    public let message: String
    public let isError: Bool
    public let linkURL: URL?
    public let linkTitle: String?

    public init(title: String, message: String, isError: Bool = false, linkURL: URL? = nil, linkTitle: String? = nil) {
        self.title = title
        self.message = message
        self.isError = isError
        self.linkURL = linkURL
        self.linkTitle = linkTitle
    }
}

public enum PendingChallenge: Identifiable {
    case sms(id: UUID = UUID())
    case graphClick(id: UUID = UUID(), imageData: Data)
    case randCode(id: UUID = UUID(), imageData: Data)

    public var id: UUID {
        switch self {
        case .sms(let id): return id
        case .graphClick(let id, _): return id
        case .randCode(let id, _): return id
        }
    }
}

@MainActor
public final class AppState: ObservableObject {
    public static let appVersion = "0.3.2-dev"

    @Published public var settings: AppSettings
    @Published public var password: String
    @Published public var mode: WorkMode

    @Published public var isRvpnConnected = false
    @Published public var isRvpnReady = false
    @Published public var assignedRvpnIP: String?
    @Published public var isSystemProxySet = false
    @Published public var isUpdatingProxy = false
    @Published public var backedUpProxySummary: String?
    @Published public var upstreamRelayState: UpstreamRelayState?
    @Published public var isWebLogged = false
    @Published public var isL2tpConnected = false
    @Published public var isBusy = false
    @Published public var showLogDrawer = false

    @Published public var interfaces: [NetworkInterfaceItem] = []
    @Published public var selectedInterfaceID: String = "默认"
    @Published public var lastDetectResult = NetworkDetectResult()
    @Published public var hasCompletedInitialDetect = false
    @Published public var isRefreshingNetwork = false

    @Published public var showSettings = false
    @Published public var showDiagnosis = false
    @Published public var isRunningDiagnosis = false
    @Published public var isCheckingUpdates = false
    @Published public var updateStatusText: String?
    @Published public var availableUpdate: ReleaseInfo?
    @Published public var presentedUpdateRelease: ReleaseInfo?
    @Published public var showGuide = false
    @Published public var showAbout = false
    @Published public var pendingChallenge: PendingChallenge?
    @Published public var activeAlert: AlertMessage?
    @Published public var showProxyOverwriteConfirm = false
    @Published public var showCreateL2tpConfirm = false
    @Published public var showDeleteRouteConfirm = false
    @Published public var showClearProxyConfirm = false
    @Published public var showSetStaticRoutesConfirm = false
    @Published public var showL2tpRxChecksumFixConfirm = false
    @Published public var pendingStaticRouteGateway: String?
    @Published public var pendingStaticRouteService: String?

    public let logManager = LogManager()

    private let settingsStore = SettingsStore()
    private let keychainService = KeychainService()
    private var zjuConnectController: ZjuConnectController?
    private var upstreamProxyRelay: UpstreamProxyRelay?
    private var activeRvpnSessionID: UUID?
    private var activeRvpnHttpPort: Int = 11081
    private var activeRvpnSocks5Port: Int = 11080
    private var activeRvpnTunMode: Bool = false
    private var activeRvpnHijackDns: Bool = false
    private var rvpnAutoReconnectAttempts: Int = 0
    private let maxRvpnAutoReconnectAttempts = 5

    private var isRvpnLoginError = false
    private var isRvpnAccessDenied = false
    private var isRvpnManualDisconnect = false
    private var rvpnReconnectTask: Task<Void, Never>?
    private var systemProxyGuardTask: Task<Void, Never>?
    private var proxyGuardRecoveryTimestamps: [Date] = []

    private var l2tpMonitorTask: Task<Void, Never>?
    private var isL2tpReconnecting = false
    private var isFirstModeSetup = true
    private var hasStarted = false
    private let networkPathWatcher = NetworkPathWatcher()
    private var networkDetectTask: Task<Void, Never>?
    private var networkDetectGeneration: UInt64 = 0
    private var hasCompletedAutoUpdateCheck = false
    private var webLoggedWasZjuWlan = false
    private var webLoggedAt: Date?

    public var onStatusChanged: (() -> Void)?
    public var onRequestLogDrawerChange: ((Bool) -> Void)?
    public var onRequireVisibleWindow: (() -> Void)?

    public func toggleLogDrawer() {
        setLogDrawer(!showLogDrawer)
    }

    public func setLogDrawer(_ open: Bool) {
        guard open != showLogDrawer else { return }
        if let handler = onRequestLogDrawerChange {
            handler(open)
        } else {
            showLogDrawer = open
        }
    }

    public init() {
        let loaded = settingsStore.load()
        self.settings = loaded
        self.password = keychainService.loadPassword()
        self.mode = loaded.lastMode
        self.selectedInterfaceID = loaded.lastInterface.isEmpty ? "默认" : loaded.lastInterface
    }

    public func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true
        ThemeManager.shared.apply(appearance: settings.appearanceMode, accentMode: settings.accentColorMode)
        requestNotificationPermissionIfBundled()
        let initialMode = settings.lastMode
        Task { [weak self] in
            guard let self else { return }
            let recovered = await SystemProxyService.recoverOrphanedProxyIfNeeded(
                ownHTTPPort: self.settings.httpPort,
                ownSocksPort: self.settings.socks5Port,
                restorePrevious: self.settings.restorePreviousProxy
            )
            await self.switchMode(to: initialMode, initial: true)
            if let recovered {
                self.logManager.append("检测到上次异常退出遗留的系统代理配置，已自动恢复（\(recovered)）")
            }
        }
        networkPathWatcher.start { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleNetworkDetect(delay: .seconds(1), logOnlyOnChange: true, refreshInterfacesIfWebLogin: true)
            }
        }
        if settings.autoCheckUpdates {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                await self?.checkForUpdates(interactive: false)
            }
        }
    }

    public var isAccountConfigured: Bool {
        !settings.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
    }

    public var isActiveRvpnTunMode: Bool {
        isRvpnConnected ? activeRvpnTunMode : settings.tunMode
    }

    public var activeHttpPort: Int {
        isRvpnConnected ? activeRvpnHttpPort : settings.httpPort
    }

    public var activeSocks5Port: Int {
        isRvpnConnected ? activeRvpnSocks5Port : settings.socks5Port
    }

    public var terminalProxyExportCommand: String {
        "export http_proxy=http://127.0.0.1:\(activeHttpPort) https_proxy=http://127.0.0.1:\(activeHttpPort) all_proxy=socks5://127.0.0.1:\(activeSocks5Port)"
    }

    public func copyTerminalProxyCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(terminalProxyExportCommand, forType: .string)
        logManager.append("已复制终端代理命令到剪贴板")
    }

    public var isAnyConnectionActive: Bool {
        isRvpnConnected || isWebLogged || isL2tpConnected
    }

    public var modeSelectionDisabled: Bool {
        isAnyConnectionActive || isBusy
    }

    public var systemInfoLine: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let arch = "Apple Silicon (arm64)"
        #else
        let arch = "Intel (x86_64)"
        #endif
        return "Version: \(Self.appVersion) · macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion) (\(arch))"
    }

    public var statusSummary: String {
        if isBusy {
            return "正在处理..."
        }
        switch mode {
        case .rvpn:
            if isRvpnConnected {
                if !isRvpnReady {
                    return "RVPN 登录中..."
                }
                if isActiveRvpnTunMode {
                    return "RVPN 已连接 (TUN 模式)"
                }
                return isSystemProxySet ? "RVPN 已连接 · 系统代理已开启" : "RVPN 已连接"
            }
            return "RVPN 未连接"
        case .webLogin:
            return isWebLogged ? "网页认证已登录" : "网页认证未登录"
        case .l2tp:
            return isL2tpConnected ? "L2TP 已连接 (\(settings.l2tpName))" : "L2TP 未连接"
        }
    }

    // MARK: - Settings Persistence

    public func saveSettings(_ newSettings: AppSettings, newPassword: String) {
        self.settings = newSettings
        self.password = newPassword
        settingsStore.save(newSettings)
        ThemeManager.shared.apply(appearance: newSettings.appearanceMode, accentMode: newSettings.accentColorMode)
        let savedToKeychain = keychainService.savePassword(newPassword)
        let autoStartWarning = AutoStartService.setEnabled(newSettings.autoStart)
        logManager.append("设置已保存")
        if !savedToKeychain && !newPassword.isEmpty {
            logManager.append("警告：密码未能写入 macOS 钥匙串（本次运行仍生效，重启后可能需要重新输入），请在钥匙串访问中允许本应用访问")
        }
        if let autoStartWarning {
            logManager.append(autoStartWarning)
        }
        if isRvpnConnected {
            logManager.append("提示：部分 RVPN 参数（如端口、上游代理、端口转发）将在断开并重新连接后生效")
        }
        onStatusChanged?()
    }

    public func persistQuickState() {
        var updated = settings
        updated.lastMode = mode
        updated.lastInterface = selectedInterfaceID
        settings = updated
        settingsStore.save(updated)
    }

    // MARK: - Mode Switching

    public func switchMode(to newMode: WorkMode, initial: Bool = false) async {
        guard !modeSelectionDisabled || initial else { return }

        mode = newMode
        persistQuickState()

        logManager.clear(header: "ZJU Connect for Mac v\(Self.appVersion)\n\(systemInfoLine)")

        if newMode != .rvpn && isSystemProxySet {
            await disableSystemProxy(forceClear: false, waitForInFlight: true)
        }

        logManager.append("工作模式设置为：\(newMode.rawValue)")
        onStatusChanged?()

        // Start serialized, generation-guarded async network detection
        scheduleNetworkDetect(delay: .zero, logOnlyOnChange: false)

        switch newMode {
        case .rvpn:
            break
        case .webLogin:
            await refreshInterfaces()
        case .l2tp:
            await checkL2tpConfiguration()
        }

        if isFirstModeSetup {
            isFirstModeSetup = false
            if settings.connectAfterStart {
                logManager.append("已启用启动后自动连接，正在执行连接...")
                await performPrimaryAction()
            }
        }
    }

    // MARK: - Primary & Secondary Actions

    public func performPrimaryAction() async {
        guard !isBusy else { return }
        switch mode {
        case .rvpn:
            if isRvpnConnected {
                disconnectRVPN(manual: true)
            } else {
                rvpnAutoReconnectAttempts = 0
                await connectRVPN()
            }
        case .webLogin:
            if isWebLogged {
                await performWebLogout()
            } else {
                await performWebLogin()
            }
        case .l2tp:
            if isL2tpConnected {
                await disconnectL2TP()
            } else {
                await connectL2TP()
            }
        }
    }

    // MARK: - RVPN (zju-connect)

    private func connectRVPN() async {
        let server = settings.serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !server.isEmpty else {
            showError("服务器地址不能为空")
            return
        }
        guard !settings.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showError("网络账号不能为空，请先在「设置 → 通用」中填写网络账号")
            return
        }
        guard !password.isEmpty else {
            showError("密码不能为空，请先在「设置 → 通用」中填写网络密码")
            return
        }
        guard let binaryURL = BinaryLocator.locateBinary(named: "zju-connect") else {
            showError("未找到内置的 zju-connect (arm64) 核心程序，请重新安装或构建应用。")
            return
        }

        rvpnReconnectTask?.cancel()
        rvpnReconnectTask = nil
        isRvpnLoginError = false
        isRvpnAccessDenied = false
        isRvpnManualDisconnect = false
        isBusy = true
        onStatusChanged?()

        let configuredUpstream = settings.resolvedDialDirectProxy
        var effectiveDialDirectProxy = ""
        var activeRelay: UpstreamProxyRelay?
        var initialRelayState: UpstreamRelayState?

        upstreamProxyRelay?.stop()
        upstreamProxyRelay = nil
        upstreamRelayState = nil

        if settings.tunMode && settings.proxyAll {
            if !configuredUpstream.isEmpty {
                logManager.append("提示：已同时开启 TUN 模式与「代理全部流量」，为避免上游代理路由回环，本次连接自动跳过上游代理转发")
            }
        } else if !configuredUpstream.isEmpty, let relay = UpstreamProxyRelay(upstreamURLString: configuredUpstream) {
            do {
                let state = try await relay.start()
                activeRelay = relay
                initialRelayState = state
                effectiveDialDirectProxy = relay.relayProxyURL
            } catch {
                logManager.append("启动智能中继失败，回退为直连上游参数：\(error.localizedDescription)")
                effectiveDialDirectProxy = configuredUpstream
            }
        }

        let underlayBypass = await NetworkInterfaceService.detectUnderlayBypassIfNeeded()
        if let bypass = underlayBypass {
            logManager.append("检测到活跃的虚拟网卡代理（\(bypass.detectedTunInterface)），已自动将 RVPN 底层连接绑定至物理网卡 \(bypass.bindInterface)（DNS：\(bypass.localDNSServer)）以绕过虚拟网卡劫持")
            if settings.tunMode && bypass.detectedTunUsesFakeIPRange {
                logManager.append("警告：检测到其他软件的虚拟网卡（\(bypass.detectedTunInterface)）正使用 Fake-IP 网段（198.18.0.0/16），与本软件 TUN 模式可能产生路由或 DNS 冲突；若出现异常，建议关闭其中一方的 TUN 模式并改用「代理共存」")
            }
        }

        if settings.tunMode,
           let externalProxy = SystemProxyService.activeExternalSystemProxySummary(
               excludingHTTPPort: settings.httpPort,
               excludingSocksPort: settings.socks5Port
           ) {
            logManager.append("提示：检测到当前系统代理已开启（\(externalProxy)），浏览器等遵守系统代理的应用将优先走该代理；若希望完全由 TUN 虚拟网卡接管，请先关闭其他软件的系统代理")
        }

        if !settings.tunMode {
            // Recover from root-owned state files left behind if a previous TUN session crashed
            BinaryLocator.ensureUserWritableFile(at: BinaryLocator.clientDataFileURL)
            BinaryLocator.ensureUserWritableFile(at: BinaryLocator.graphCodeFileURL)
        }

        let options = ZjuConnectLaunchOptions(
            protocolName: settings.rvpnProtocol.cliValue,
            username: settings.username,
            password: password,
            server: server,
            port: settings.serverPort,
            disableMultiLine: !settings.multiLine,
            proxyAll: settings.proxyAll,
            socksBind: "127.0.0.1:\(settings.socks5Port)",
            httpBind: "127.0.0.1:\(settings.httpPort)",
            tunMode: settings.tunMode,
            addRoute: settings.autoAddRoute,
            hijackDns: settings.hijackDns,
            debugDump: settings.debugMode,
            tcpPortForwarding: settings.tcpPortForwarding,
            udpPortForwarding: settings.udpPortForwarding,
            dialDirectProxy: effectiveDialDirectProxy,
            bindInterface: underlayBypass?.bindInterface ?? "",
            localDnsServer: underlayBypass?.localDNSServer ?? "",
            // Explicitly specify a concrete public secondary DNS server rather than upstream's
            // default "auto": in zju-connect v1.3.1, "auto" picks the campus secondary DNS
            // (10.10.2.21) but fails to register it in the TUN DNS-hijack exclusion list, causing
            // failed queries to loop back through utun with recursive ".local" amplification.
            secondaryDnsServer: NetworkInterfaceService.fallbackPublicDNSServer,
            clientDataFile: BinaryLocator.clientDataFileURL.path,
            graphCodeFile: BinaryLocator.graphCodeFileURL.path,
            loginDomain: settings.authAccountType.loginDomain
        )

        let controller = ZjuConnectController()
        let sid = controller.sessionID
        self.activeRvpnSessionID = sid
        self.activeRvpnHttpPort = settings.httpPort
        self.activeRvpnSocks5Port = settings.socks5Port
        self.activeRvpnTunMode = settings.tunMode
        self.activeRvpnHijackDns = settings.hijackDns
        self.isRvpnReady = false
        self.assignedRvpnIP = nil
        self.upstreamProxyRelay = activeRelay
        self.upstreamRelayState = initialRelayState

        if let relay = activeRelay {
            let upstreamAddr = relay.upstreamDisplayAddress
            relay.onStateChanged = { [weak self] newState in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleUpstreamRelayStateChanged(newState, upstreamAddress: upstreamAddr, sessionID: sid)
                    }
                }
            }
        }

        controller.onEvent = { [weak self] eventSessionID, event in
            // Use DispatchQueue.main.async instead of unstructured Task to guarantee strict FIFO event order
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.handleRvpnEvent(event, sessionID: eventSessionID)
                }
            }
        }
        self.zjuConnectController = controller

        let upstreamNote: String
        if let relay = activeRelay, let st = initialRelayState {
            switch st {
            case .upstreamActive:
                upstreamNote = "，非校网转发至 \(relay.upstreamDisplayAddress)（智能中继）"
            case .directFallback:
                upstreamNote = "，上游代理 \(relay.upstreamDisplayAddress) 未运行，已自动回退直连"
            }
        } else if !effectiveDialDirectProxy.isEmpty {
            upstreamNote = "，非校网转发至 \(effectiveDialDirectProxy)"
        } else {
            upstreamNote = ""
        }
        logManager.append("正在启动 RVPN（\(settings.rvpnProtocol.rawValue)，服务器：\(server):\(settings.serverPort)\(settings.tunMode ? "，TUN 模式" : "")\(upstreamNote)）...")

        do {
            try await controller.start(binaryURL: binaryURL, options: options)
            guard self.activeRvpnSessionID == sid else {
                activeRelay?.stop()
                return
            }
            isRvpnConnected = true
            isBusy = false
            persistQuickState()
            onStatusChanged?()

            if let relay = activeRelay, initialRelayState == .directFallback {
                let addr = relay.upstreamDisplayAddress
                logManager.append("提示：未检测到上游代理 \(addr)，非校网流量已自动切换为直连模式（开启上游代理后将自动切回）")
                postNotification(title: "上游代理未运行，已切为直连", body: "未检测到 \(addr)，非校网已自动直连；启动后将自动切回。")
            }
        } catch {
            guard self.activeRvpnSessionID == sid else {
                activeRelay?.stop()
                return
            }
            self.upstreamProxyRelay?.stop()
            self.upstreamProxyRelay = nil
            self.upstreamRelayState = nil
            self.zjuConnectController = nil
            self.activeRvpnSessionID = nil
            isRvpnConnected = false
            isRvpnReady = false
            isBusy = false
            onStatusChanged?()
            if isSystemProxySet || isUpdatingProxy {
                await disableSystemProxy(forceClear: false, waitForInFlight: true)
            }
            logManager.append("启动 RVPN 失败：\(error.localizedDescription)")
            showError("启动 RVPN 失败：\n\(error.localizedDescription)")
        }
    }

    private func handleUpstreamRelayStateChanged(_ newState: UpstreamRelayState, upstreamAddress: String, sessionID: UUID) {
        guard sessionID == activeRvpnSessionID, isRvpnConnected else { return }
        upstreamRelayState = newState
        onStatusChanged?()

        switch newState {
        case .directFallback:
            logManager.append("检测到上游代理 \(upstreamAddress) 已断开，非校网流量已自动切换为直连模式")
            postNotification(
                title: "上游代理已断开，已自动切为直连",
                body: "检测到 \(upstreamAddress) 不可用，非校网已自动直连；恢复后将自动切回。"
            )
        case .upstreamActive:
            logManager.append("检测到上游代理 \(upstreamAddress) 已恢复，非校网流量已自动切回上游代理")
            postNotification(
                title: "上游代理已恢复，已自动切回",
                body: "检测到 \(upstreamAddress) 已重新上线，非校网流量已自动切回上游代理。"
            )
        }
    }

    public func disconnectRVPN(manual: Bool) {
        guard isRvpnConnected else { return }
        let wasWaitingForReconnect = (rvpnReconnectTask != nil)
        let controller = zjuConnectController
        isRvpnManualDisconnect = manual
        rvpnReconnectTask?.cancel()
        rvpnReconnectTask = nil
        pendingChallenge = nil
        if manual {
            isBusy = true
            onStatusChanged?()
            logManager.append("正在断开 RVPN...")
        }
        if wasWaitingForReconnect || controller == nil {
            if let sid = activeRvpnSessionID {
                handleRvpnFinished(sessionID: sid)
            } else {
                isRvpnConnected = false
                isRvpnReady = false
                assignedRvpnIP = nil
                isBusy = false
                stopSystemProxyGuard()
                upstreamProxyRelay?.stop()
                upstreamProxyRelay = nil
                upstreamRelayState = nil
                onStatusChanged?()
                if isSystemProxySet || isUpdatingProxy {
                    Task { [weak self] in
                        await self?.disableSystemProxy(forceClear: false, waitForInFlight: true)
                    }
                }
            }
            return
        }
        controller?.stop(waitForExit: false)
    }

    private func handleRvpnEvent(_ event: ZjuConnectEvent, sessionID: UUID) {
        guard sessionID == activeRvpnSessionID else { return }

        switch event {
        case .output(let text):
            logManager.append(text, showTimestamp: false)
        case .virtualIPUpdated(let newIP):
            let previousIP = assignedRvpnIP
            assignedRvpnIP = newIP
            if activeRvpnTunMode && activeRvpnHijackDns,
               let oldIP = previousIP,
               oldIP != newIP {
                zjuConnectController?.syncTunDNS(from: oldIP, to: newIP)
                logManager.append("检测到 TUN 虚拟 IP 变更（\(oldIP) → \(newIP)），已自动同步刷新系统 DNS 配置")
                scheduleNetworkDetect(delay: .seconds(1), logOnlyOnChange: true)
            }
        case .ready:
            if !isRvpnReady {
                isRvpnReady = true
                rvpnAutoReconnectAttempts = 0
                isRvpnAccessDenied = false
                isRvpnLoginError = false
                onStatusChanged?()
                if settings.autoSetProxy && !activeRvpnTunMode && !isSystemProxySet {
                    Task { [weak self] in
                        await self?.enableSystemProxy(askOverwrite: true)
                    }
                }
                scheduleNetworkDetect(delay: .milliseconds(700), logOnlyOnChange: true)
            }
        case .loginFailed:
            isRvpnLoginError = true
        case .accessDenied:
            isRvpnAccessDenied = true
        case .smsCodeRequired:
            onRequireVisibleWindow?()
            pendingChallenge = .sms()
        case .graphCheckCodeRequired:
            onRequireVisibleWindow?()
            loadCaptchaImage(forGraphClick: true)
        case .randCodeRequired:
            onRequireVisibleWindow?()
            loadCaptchaImage(forGraphClick: false)
        case .finished:
            handleRvpnFinished(sessionID: sessionID)
        }
    }

    private func loadCaptchaImage(forGraphClick: Bool) {
        let path = BinaryLocator.graphCodeFileURL
        guard let data = try? Data(contentsOf: path), !data.isEmpty else {
            showError("无法打开验证码图片文件：\(path.path)")
            disconnectRVPN(manual: true)
            return
        }
        if forGraphClick {
            pendingChallenge = .graphClick(imageData: data)
        } else {
            pendingChallenge = .randCode(imageData: data)
        }
    }

    public func submitChallengeResponse(_ response: String) {
        pendingChallenge = nil
        zjuConnectController?.sendInput(response)
    }

    public func cancelChallenge() {
        pendingChallenge = nil
        disconnectRVPN(manual: true)
    }

    private func handleRvpnFinished(sessionID: UUID) {
        guard sessionID == activeRvpnSessionID else { return }

        let shouldAutoReconnect = !isRvpnManualDisconnect
            && !isRvpnLoginError
            && !isRvpnAccessDenied
            && settings.rvpnAutoReconnect
            && isRvpnConnected
            && rvpnAutoReconnectAttempts < maxRvpnAutoReconnectAttempts
            && !(activeRvpnTunMode && !isRvpnReady)

        if shouldAutoReconnect {
            rvpnAutoReconnectAttempts += 1
            let baseDelay = max(1, settings.rvpnReconnectTime)
            let backoffShift = min(rvpnAutoReconnectAttempts - 1, 4)
            let delaySeconds = min(30, baseDelay * (1 << backoffShift))
            logManager.append("RVPN 意外断开，将在 \(delaySeconds) 秒后自动重连（第 \(rvpnAutoReconnectAttempts)/\(maxRvpnAutoReconnectAttempts) 次）...")
            isRvpnReady = false
            pendingChallenge = nil
            stopSystemProxyGuard()
            upstreamProxyRelay?.stop()
            upstreamProxyRelay = nil
            upstreamRelayState = nil
            onStatusChanged?()
            if isSystemProxySet || isUpdatingProxy {
                Task { [weak self] in
                    await self?.disableSystemProxy(forceClear: false, waitForInFlight: true)
                }
            }
            rvpnReconnectTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delaySeconds))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.isRvpnConnected, !self.isRvpnManualDisconnect else { return }
                    self.isRvpnConnected = false
                    self.activeRvpnSessionID = nil
                    Task {
                        await self.connectRVPN()
                    }
                }
            }
            return
        }

        let wasConnected = isRvpnConnected
        isRvpnConnected = false
        isRvpnReady = false
        assignedRvpnIP = nil
        isBusy = false
        stopSystemProxyGuard()
        upstreamProxyRelay?.stop()
        upstreamProxyRelay = nil
        upstreamRelayState = nil
        zjuConnectController = nil
        activeRvpnSessionID = nil
        pendingChallenge = nil
        onStatusChanged?()

        if wasConnected {
            logManager.append("RVPN 断开！")
            postNotification(title: "RVPN", body: "RVPN 已断开")
            scheduleNetworkDetect(delay: .milliseconds(700), logOnlyOnChange: true)
        }

        if isSystemProxySet || isUpdatingProxy {
            Task { [weak self] in
                await self?.disableSystemProxy(forceClear: false, waitForInFlight: true)
            }
        }

        if isRvpnLoginError {
            isRvpnLoginError = false
            showError("登录失败！\n请检查设置中的网络账号、密码以及登录方式是否设置正确。")
        } else if isRvpnAccessDenied {
            isRvpnAccessDenied = false
            showError("权限不足！\n启用 TUN 模式需要管理员权限，请在系统弹窗中允许授权。")
        }
    }

    // MARK: - System Proxy

    public func toggleSystemProxy() async {
        if isSystemProxySet {
            await disableSystemProxy(forceClear: false, waitForInFlight: true)
        } else {
            guard !isUpdatingProxy else { return }
            await enableSystemProxy(askOverwrite: true)
        }
    }

    public func enableSystemProxy(askOverwrite: Bool) async {
        guard !isUpdatingProxy else { return }
        if settings.restorePreviousProxy {
            await applySystemProxyNow()
            return
        }

        if askOverwrite && SystemProxyService.isSystemProxyEnabled() {
            presentAlertAfterDismissingSheets { $0.showProxyOverwriteConfirm = true }
            return
        }
        await applySystemProxyNow()
    }

    public func applySystemProxyNow() async {
        guard !isUpdatingProxy, isRvpnConnected, !activeRvpnTunMode else { return }
        let httpPort = activeRvpnHttpPort
        let socksPort = activeRvpnSocks5Port
        isUpdatingProxy = true
        onStatusChanged?()
        defer {
            isUpdatingProxy = false
            onStatusChanged?()
        }

        if settings.restorePreviousProxy {
            if let snapshot = await SystemProxyService.backupCurrentProxyIfNeeded(
                ownHTTPPort: httpPort,
                ownSocksPort: socksPort
            ), let summary = snapshot.primarySummary {
                backedUpProxySummary = summary
                logManager.append("已备份原有系统代理（\(summary)），断开或退出时将自动恢复")
            }
        }

        let configured = await SystemProxyService.setSystemProxy(
            httpPort: httpPort,
            socks5Port: socksPort
        )

        // Guard against race: RVPN may have disconnected while `networksetup` was running.
        guard isRvpnConnected && !activeRvpnTunMode else {
            let outcome = await SystemProxyService.restoreOrClearSystemProxy(restorePrevious: settings.restorePreviousProxy)
            isSystemProxySet = false
            backedUpProxySummary = nil
            if let restored = outcome.restored {
                logManager.append("RVPN 已在设置代理期间断开，已自动回滚原有系统代理（\(restored)）")
            } else {
                logManager.append("RVPN 已在设置代理期间断开，已自动回滚并清除系统代理")
            }
            onStatusChanged?()
            return
        }

        guard !configured.isEmpty else {
            isSystemProxySet = false
            logManager.append("警告：未能为任何活跃网络服务设置系统代理，请检查网络接口连接状态或手动使用本地代理 127.0.0.1:\(httpPort)")
            onStatusChanged?()
            return
        }

        isSystemProxySet = true
        let list = configured.joined(separator: "、")
        logManager.append("已设置系统代理（HTTP 127.0.0.1:\(httpPort)，SOCKS5 127.0.0.1:\(socksPort)），服务：\(list)")
        startSystemProxyGuard()
        onStatusChanged?()
    }

    public func disableSystemProxy(forceClear: Bool = false, waitForInFlight: Bool = false) async {
        if waitForInFlight {
            var waited = 0
            while isUpdatingProxy && waited < 100 {
                try? await Task.sleep(for: .milliseconds(50))
                waited += 1
            }
        }
        guard !isUpdatingProxy else { return }
        if !forceClear && !isSystemProxySet && !SystemProxyService.isPointingToOwnProxy(
            ownHTTPPort: activeRvpnHttpPort,
            ownSocksPort: activeRvpnSocks5Port
        ) {
            return
        }

        isUpdatingProxy = true
        onStatusChanged?()
        defer {
            isUpdatingProxy = false
            onStatusChanged?()
        }

        stopSystemProxyGuard()

        let shouldRestore = !forceClear && settings.restorePreviousProxy
        let outcome = await SystemProxyService.restoreOrClearSystemProxy(restorePrevious: shouldRestore)
        isSystemProxySet = false
        backedUpProxySummary = nil
        if let restoredSummary = outcome.restored {
            logManager.append("已自动恢复原有系统代理（\(restoredSummary)）")
        } else if let deadSummary = outcome.skippedDead {
            logManager.append("原系统代理（\(deadSummary)）已停止运行，已直接清除系统代理")
        } else {
            logManager.append("已清除系统代理设置")
        }
        onStatusChanged?()
    }

    private func startSystemProxyGuard() {
        stopSystemProxyGuard()
        proxyGuardRecoveryTimestamps.removeAll()
        let guardedHttpPort = activeRvpnHttpPort
        let guardedSocksPort = activeRvpnSocks5Port

        systemProxyGuardTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { break }

                await MainActor.run {
                    guard let self else { return }
                    guard self.isRvpnConnected, self.isSystemProxySet, !self.isUpdatingProxy, !self.activeRvpnTunMode else {
                        return
                    }

                    let stillMine = SystemProxyService.isPointingToOwnProxy(
                        ownHTTPPort: guardedHttpPort,
                        ownSocksPort: guardedSocksPort
                    )
                    if stillMine { return }

                    // Anti-ping-pong protection (e.g. if another proxy app's System Proxy Guard keeps overwriting)
                    let now = Date()
                    self.proxyGuardRecoveryTimestamps = self.proxyGuardRecoveryTimestamps.filter {
                        now.timeIntervalSince($0) < 15.0
                    }
                    if self.proxyGuardRecoveryTimestamps.count >= 3 {
                        self.stopSystemProxyGuard()
                        self.isSystemProxySet = false
                        self.onStatusChanged?()
                        self.logManager.append("警告：检测到其他代理软件（如其「系统代理守卫」功能）正在反复抢占系统代理，已暂停自动守护并释放代理接管状态。请关闭对方的系统代理守卫后重新开启「接管系统代理」。")
                        if self.pendingChallenge == nil {
                            self.onRequireVisibleWindow?()
                            self.activeAlert = AlertMessage(
                                title: "检测到系统代理被反复抢占",
                                message: "其他代理软件正在持续覆盖 macOS 系统代理。\n已自动暂停守护以免互相冲突；建议在对方软件设置中关闭「系统代理守卫」，再重新开启「接管系统代理」。"
                            )
                        }
                        return
                    }
                    self.proxyGuardRecoveryTimestamps.append(now)

                    Task { [weak self] in
                        guard let self, self.isRvpnConnected, self.isSystemProxySet, !self.isUpdatingProxy else { return }
                        self.isUpdatingProxy = true
                        defer { self.isUpdatingProxy = false }
                        _ = await SystemProxyService.setSystemProxy(
                            httpPort: guardedHttpPort,
                            socks5Port: guardedSocksPort
                        )
                        if !self.isRvpnConnected || !self.isSystemProxySet {
                            _ = await SystemProxyService.restoreOrClearSystemProxy(restorePrevious: self.settings.restorePreviousProxy)
                            return
                        }
                        self.logManager.append("检测到系统代理配置变化（切换网络或被其他程序修改），已自动维持为 ZJU Connect（127.0.0.1:\(guardedHttpPort)）")
                    }
                }
            }
        }
    }

    private func stopSystemProxyGuard() {
        systemProxyGuardTask?.cancel()
        systemProxyGuardTask = nil
    }

    // MARK: - Web Login (zju-web-login)

    public func refreshInterfaces() async {
        let found = await NetworkInterfaceService.listSelectableInterfaces()
        interfaces = found
        if selectedInterfaceID != "默认",
           !found.contains(where: { $0.bsdName == selectedInterfaceID || $0.displayName == selectedInterfaceID }) {
            selectedInterfaceID = "默认"
        }
    }

    private func selectedInterfaceIP() -> String {
        if selectedInterfaceID == "默认" {
            return "default"
        }
        if let item = interfaces.first(where: { $0.bsdName == selectedInterfaceID || $0.displayName == selectedInterfaceID }) {
            return item.ipv4Address
        }
        return "default"
    }

    private func selectedInterfaceLabel() -> String {
        if selectedInterfaceID == "默认" {
            return "默认"
        }
        if let item = interfaces.first(where: { $0.bsdName == selectedInterfaceID || $0.displayName == selectedInterfaceID }) {
            return item.menuTitle
        }
        return selectedInterfaceID
    }

    private func performWebLogin() async {
        if !settings.enableCustomUrl && !settings.intlUrl {
            if !hasCompletedInitialDetect || !lastDetectResult.isZjuNet {
                isBusy = true
                onStatusChanged?()
                let detect = await NetworkDetectorService.detect()
                networkDetectGeneration &+= 1
                lastDetectResult = detect
                hasCompletedInitialDetect = true
                isBusy = false
                onStatusChanged?()
            }

            if !lastDetectResult.isZjuNet {
                await switchMode(to: .rvpn)
                logManager.append("当前不是校园网环境，请通过 RVPN 访问校园网（已自动切换至 RVPN 模式）")
                return
            }
        }

        guard !settings.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showError("网络账号不能为空，请先在「设置 → 通用」中填写网络账号")
            return
        }
        guard !password.isEmpty else {
            showError("密码不能为空，请先在「设置 → 通用」中填写网络密码")
            return
        }
        guard let binaryURL = BinaryLocator.locateBinary(named: "weblogin") else {
            showError("未找到内置的 weblogin (arm64) 核心程序，请重新安装或构建应用。")
            return
        }

        isBusy = true
        onStatusChanged?()
        persistQuickState()

        let ip = selectedInterfaceIP()
        let portalURL = settings.resolvedWebLoginURL
        logManager.append("正在进行网页认证登录，接口：\(selectedInterfaceLabel())，URL：\(portalURL)")

        let result = await WebLoginService.login(
            binaryURL: binaryURL,
            username: settings.username,
            password: password,
            sourceIP: ip,
            portalURL: portalURL,
            isInternetAvailable: lastDetectResult.isInternetAvailable,
            isZjuNet: lastDetectResult.isZjuNet,
            isZjuWlan: lastDetectResult.isZjuWlan
        )

        isBusy = false
        if result.success {
            isWebLogged = true
            webLoggedWasZjuWlan = lastDetectResult.isZjuWlan
            webLoggedAt = Date()
            logManager.append("登录成功！")
            postNotification(title: "网页认证登录", body: "登录成功！")
            refreshNetworkDetectionInBackground()
        } else {
            logManager.append("登录失败：\(result.friendlyMessage)")
            if !result.rawOutput.isEmpty && result.rawOutput != result.friendlyMessage {
                logManager.append(result.rawOutput)
            }
            showError(result.friendlyMessage)
        }
        onStatusChanged?()
    }

    private func performWebLogout() async {
        guard let binaryURL = BinaryLocator.locateBinary(named: "weblogin") else {
            showError("未找到内置的 weblogin (arm64) 核心程序。")
            return
        }

        isBusy = true
        onStatusChanged?()

        let ip = selectedInterfaceIP()
        let portalURL = settings.resolvedWebLoginURL
        logManager.append("正在注销网页认证，接口：\(selectedInterfaceLabel())")

        let result = await WebLoginService.logout(
            binaryURL: binaryURL,
            username: settings.username,
            sourceIP: ip,
            portalURL: portalURL
        )

        isBusy = false
        if result.success {
            isWebLogged = false
            webLoggedWasZjuWlan = false
            webLoggedAt = nil
            logManager.append(result.friendlyMessage)
            refreshNetworkDetectionInBackground()
        } else {
            if !lastDetectResult.isZjuNet {
                isWebLogged = false
                webLoggedWasZjuWlan = false
                webLoggedAt = nil
                logManager.append("当前已不在校园网环境，已自动重置网页认证登录状态。")
            } else {
                logManager.append(result.friendlyMessage)
                showError(result.friendlyMessage)
            }
        }
        if !result.rawOutput.isEmpty {
            logManager.append(result.rawOutput, showTimestamp: false)
        }
        onStatusChanged?()
    }

    private func refreshNetworkDetectionInBackground() {
        scheduleNetworkDetect(delay: .seconds(1), logOnlyOnChange: false)
    }

    /// Unified, serialized, generation-guarded network detection.
    /// Prevents stale slow probes from overwriting newer network states, and only writes to the log
    /// when `logOnlyOnChange == false` or the detected result genuinely changed.
    public func scheduleNetworkDetect(
        delay: Duration = .zero,
        logOnlyOnChange: Bool = false,
        manual: Bool = false,
        refreshInterfacesIfWebLogin: Bool = false
    ) {
        networkDetectTask?.cancel()
        networkDetectGeneration &+= 1
        let gen = networkDetectGeneration
        if manual {
            isRefreshingNetwork = true
        }

        networkDetectTask = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled else { return }
            let detectResult = await NetworkDetectorService.detect()
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, gen == self.networkDetectGeneration else { return }
                let previous = self.lastDetectResult
                let hadInitial = self.hasCompletedInitialDetect
                self.lastDetectResult = detectResult
                self.hasCompletedInitialDetect = true
                self.isRefreshingNetwork = false

                self.reconcileSessionStates(with: detectResult)

                if !logOnlyOnChange || !hadInitial || detectResult != previous {
                    self.logManager.append(detectResult.formattedLogLine, showTimestamp: false)
                }
                if refreshInterfacesIfWebLogin && self.mode == .webLogin {
                    Task { await self.refreshInterfaces() }
                }
                self.onStatusChanged?()

                // If startup silent update check failed while offline (e.g. unauthenticated ZJUWLAN),
                // automatically catch up once internet connectivity becomes available.
                if detectResult.isInternetAvailable && self.settings.autoCheckUpdates && !self.hasCompletedAutoUpdateCheck && !self.isCheckingUpdates {
                    Task { [weak self] in
                        await self?.checkForUpdates(interactive: false)
                    }
                }
            }
        }
    }

    /// Reconciles `isWebLogged` and `isL2tpConnected` against live network changes
    /// (e.g. switching away from ZJUWLAN to another Wi-Fi/hotspot, or disconnecting L2TP externally).
    private func reconcileSessionStates(with detect: NetworkDetectResult) {
        if isWebLogged && !isBusy {
            let leftCampus = !detect.isZjuNet
            let switchedOffZjuWlan = detect.isZjuWlanSecure || (webLoggedWasZjuWlan && !detect.isZjuWlan)
            let pastGracePeriod = webLoggedAt.map { Date().timeIntervalSince($0) > 6.0 } ?? true
            let kickedOfflineOnPortal = pastGracePeriod && !detect.isInternetAvailable

            if leftCampus || switchedOffZjuWlan || kickedOfflineOnPortal {
                isWebLogged = false
                webLoggedWasZjuWlan = false
                webLoggedAt = nil
                if leftCampus {
                    logManager.append("检测到已离开校园网环境，网页认证状态已自动重置为未登录。")
                } else if switchedOffZjuWlan {
                    logManager.append("检测到已从 ZJUWLAN 切换至其他网络，网页认证状态已自动重置为未登录。")
                } else {
                    logManager.append("检测到当前网络已离线，网页认证状态已自动重置为未登录。")
                }
            }
        }

        if (isL2tpConnected || mode == .l2tp) && !isBusy {
            let l2tpName = settings.l2tpName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !l2tpName.isEmpty else { return }
            Task { [weak self] in
                let state = await L2TPService.connectionState(vpnName: l2tpName)
                await MainActor.run {
                    guard let self, !self.isBusy else { return }
                    if self.isL2tpConnected && (state == .disconnected || state == .unknown) {
                        self.isL2tpConnected = false
                        self.l2tpMonitorTask?.cancel()
                        self.l2tpMonitorTask = nil
                        self.logManager.append("检测到系统 L2TP VPN「\(l2tpName)」已断开，状态已同步更新。")
                        self.onStatusChanged?()
                    } else if !self.isL2tpConnected && self.mode == .l2tp && state == .connected {
                        self.isL2tpConnected = true
                        self.logManager.append("检测到系统 L2TP VPN「\(l2tpName)」已连接，状态已同步更新。")
                        self.onStatusChanged?()
                    }
                }
            }
        }
    }

    // MARK: - L2TP Mode

    private func checkL2tpConfiguration() async {
        let services = await L2TPService.listConfiguredVPNServices()
        if services.isEmpty {
            logManager.append("警告：在系统中未发现 VPN 配置！请点击主界面「创建 VPN」（或顶部菜单「高级 → 创建 L2TP VPN」）创建并导入配置。")
        } else if !services.contains(settings.l2tpName) {
            logManager.append("警告：在系统中未发现名称为「\(settings.l2tpName)」的 VPN（当前已有：\(services.joined(separator: "、"))），请在设置中修改 VPN 名称或点击主界面「创建 VPN」创建。")
        } else {
            let state = await L2TPService.connectionState(vpnName: settings.l2tpName)
            if state == .connected {
                isL2tpConnected = true
                logManager.append("检测到系统 L2TP VPN「\(settings.l2tpName)」当前已连接。")
            }
        }

        if !L2TPService.hasPPPNoIPSecOptions() {
            logManager.append("提示：尚未在 /etc/ppp/options 检测到 l2tpnoipsec 配置，浙大有线网 L2TP 拨号前请点击主界面「创建 VPN」自动配置。")
        }
        onStatusChanged?()
    }

    private func connectL2TP() async {
        let l2tpName = settings.l2tpName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !l2tpName.isEmpty else {
            showError("L2TP VPN 名称不能为空")
            return
        }
        guard !settings.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showError("网络账号不能为空，请先在「设置 → 通用」中填写网络账号")
            return
        }
        guard !password.isEmpty else {
            showError("密码不能为空，请先在「设置 → 通用」中填写网络密码")
            return
        }

        isBusy = true
        onStatusChanged?()
        let wasProxyEnabledBefore = SystemProxyService.isSystemProxyEnabled()
        logManager.append("正在连接 L2TP VPN: \(l2tpName)")

        let (ok, message) = await L2TPService.connect(
            vpnName: l2tpName,
            username: settings.username,
            password: password
        )

        isBusy = false
        if ok {
            isL2tpConnected = true
            logManager.append("连接成功！")
            if !wasProxyEnabledBefore && SystemProxyService.isSystemProxyEnabled() {
                let stale = SystemProxyService.activeExternalSystemProxySummary(excludingHTTPPort: -1, excludingSocksPort: -1) ?? "旧代理"
                await SystemProxyService.clearProxy(forService: l2tpName)
                logManager.append("检测到 L2TP 服务「\(l2tpName)」残留了旧的系统代理配置（\(stale)），已自动清理以免影响上网。")
            } else if SystemProxyService.isSystemProxyEnabled() {
                let summary = SystemProxyService.activeExternalSystemProxySummary(excludingHTTPPort: -1, excludingSocksPort: -1)
                let suffix = summary.map { "（\($0)）" } ?? ""
                logManager.append("提示：检测到当前 macOS 系统代理已开启\(suffix)，若网页打不开请检查本地代理工具或通过顶部菜单「帮助 → 清除系统代理」关闭。")
            }
            postNotification(title: "有线网 L2TP", body: "连接成功！")
            startL2tpMonitorIfNeeded()
            refreshNetworkDetectionInBackground()
            checkL2tpRxChecksumIssueInBackground()
        } else {
            logManager.append("连接失败！\n\(message)")
            showError(message)
        }
        onStatusChanged?()
    }

    private func disconnectL2TP() async {
        l2tpMonitorTask?.cancel()
        l2tpMonitorTask = nil

        let l2tpName = settings.l2tpName.trimmingCharacters(in: .whitespacesAndNewlines)
        isBusy = true
        onStatusChanged?()
        logManager.append("正在断开 L2TP VPN: \(l2tpName)")

        let (ok, message) = await L2TPService.disconnect(vpnName: l2tpName)
        isBusy = false
        if ok {
            isL2tpConnected = false
            logManager.append("断开成功！")
            refreshNetworkDetectionInBackground()
        } else {
            isL2tpConnected = false
            logManager.append("断开时返回提示：\(message)")
        }
        onStatusChanged?()

        if isL2tpReconnecting {
            isL2tpReconnecting = false
            await connectL2TP()
        }
    }

    private func startL2tpMonitorIfNeeded() {
        l2tpMonitorTask?.cancel()
        l2tpMonitorTask = nil
        guard settings.l2tpAutoReconnect else { return }

        let interval = max(5, settings.l2tpCheckTime)
        let checkIP = settings.l2tpCheckIp

        l2tpMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled else { break }
                let reachable = await ShellRunner.sendIcmpEcho(targetIP: checkIP, timeoutMs: 1200)
                await MainActor.run {
                    guard !Task.isCancelled, let self, self.isL2tpConnected, !self.isBusy else { return }
                    if reachable {
                        self.logManager.append("自动检测结果：L2TP VPN 连接正常")
                    } else {
                        self.logManager.append("自动检测结果：L2TP VPN 连接异常，正在重连...")
                        self.postNotification(title: "有线网 L2TP", body: "L2TP VPN 连接异常，正在重连...")
                        self.isL2tpReconnecting = true
                        Task {
                            await self.disconnectL2TP()
                        }
                    }
                }
            }
        }
    }

    // MARK: - Advanced Actions (Create L2TP, Static Routes, Diagnosis)

    public func executeCreateL2tpVPN() async {
        guard !isBusy else { return }
        let name = settings.l2tpName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            showError("L2TP VPN 名称不能为空")
            return
        }

        isBusy = true
        onStatusChanged?()
        logManager.append("正在配置 /etc/ppp/options (l2tpnoipsec) 并生成 L2TP 描述文件...")

        let pppRes = await L2TPService.configurePPPNoIPSecOptions()
        if pppRes.exitCode != 0 {
            isBusy = false
            onStatusChanged?()
            let msg = pppRes.stderr.isEmpty ? "用户取消了管理员授权" : pppRes.stderr
            logManager.append("写入 /etc/ppp/options 失败：\(msg)")
            showError("写入 /etc/ppp/options 失败：\n\(msg)")
            return
        }
        logManager.append("已成功配置 /etc/ppp/options（plugin L2TP.ppp + l2tpnoipsec）")

        do {
            let profileURL = try L2TPService.generateL2TPMobileConfig(vpnName: name, username: settings.username)
            NSWorkspace.shared.open(profileURL)
            isBusy = false
            onStatusChanged?()
            logManager.append("已生成 L2TP 描述文件：\(profileURL.lastPathComponent)")
            activeAlert = AlertMessage(
                title: "最后一步：在系统设置中安装描述文件",
                message: """
                已完成以下准备：
                • 写入 /etc/ppp/options（开启无 IPsec L2TP 支持）
                • 生成描述文件「\(profileURL.lastPathComponent)」并发送到系统设置

                请按下面 3 步完成安装（仅首次需要）：
                1. 点下方「打开设备管理设置」（或手动打开：系统设置 → 通用 → 设备管理）
                2. 在「已下载」中双击「ZJU L2TP VPN (\(name))」
                3. 点「安装...」并输入 Mac 开机密码完成导入

                安装完成后回到本软件，点击「连接 L2TP」即可拨号。
                """,
                linkURL: URL(string: "x-apple.systempreferences:com.apple.Profiles-Settings.extension"),
                linkTitle: "打开设备管理设置"
            )
        } catch {
            isBusy = false
            onStatusChanged?()
            logManager.append("生成 L2TP 描述文件失败：\(error.localizedDescription)")
            showError("生成 L2TP 描述文件失败：\(error.localizedDescription)")
        }
    }

    public func requestSetStaticRoutes() async {
        guard !isBusy else { return }
        isBusy = true
        onStatusChanged?()
        logManager.append("正在检测浙大有线网网关...")
        let detect = await NetworkDetectorService.detect()
        networkDetectGeneration &+= 1
        lastDetectResult = detect
        hasCompletedInitialDetect = true
        reconcileSessionStates(with: detect)
        isBusy = false
        onStatusChanged?()

        guard detect.isZjuLan, !detect.zjuLanGateway.isEmpty else {
            showError("未检测到 ZJU 有线网，无法设置静态路由！\n如果你正在使用路由器，请在路由器端设置静态路由。")
            return
        }

        pendingStaticRouteGateway = detect.zjuLanGateway
        pendingStaticRouteService = detect.zjuLanServiceName
        presentAlertAfterDismissingSheets { $0.showSetStaticRoutesConfirm = true }
    }

    public func confirmSetStaticRoutes() async {
        showSetStaticRoutesConfirm = false
        guard !isBusy, let gateway = pendingStaticRouteGateway else { return }
        let service = pendingStaticRouteService
        pendingStaticRouteGateway = nil
        pendingStaticRouteService = nil

        isBusy = true
        onStatusChanged?()
        logManager.append("正在设置网关为 \(gateway) 的 11 条静态路由...")
        let res = await L2TPService.setStaticRoutes(gateway: gateway, ethernetServiceName: service)
        isBusy = false
        onStatusChanged?()

        if res.exitCode == 0 {
            logManager.append("设置静态路由成功！（网关：\(gateway)）")
            activeAlert = AlertMessage(
                title: "静态路由设置成功",
                message: "已成功添加 11 条浙大校网静态路由（网关：\(gateway)）。\n请打开 http://speedtest.zju.edu.cn 测速，若显示的 IP 地址为 10.x.x.x，说明静态路由已生效！",
                linkURL: URL(string: "http://speedtest.zju.edu.cn"),
                linkTitle: "打开 speedtest.zju.edu.cn"
            )
        } else {
            logManager.append("设置静态路由失败：\(res.combined)")
            showError("设置静态路由失败！\n这可能是您拒绝了权限请求导致的。\n\(res.stderr)")
        }
    }

    public func executeDeleteStaticRoutes() async {
        guard !isBusy else { return }
        isBusy = true
        onStatusChanged?()
        let service = lastDetectResult.zjuLanServiceName.isEmpty ? nil : lastDetectResult.zjuLanServiceName
        let res = await L2TPService.deleteStaticRoutes(ethernetServiceName: service)
        isBusy = false
        onStatusChanged?()

        if res.exitCode == 0 {
            logManager.append("删除静态路由成功！")
            activeAlert = AlertMessage(title: "提示", message: "删除静态路由成功！")
        } else {
            logManager.append("删除静态路由失败：\(res.combined)")
            showError("删除静态路由失败！\n这可能是您拒绝了权限请求导致的。")
        }
    }

    private func checkL2tpRxChecksumIssueInBackground() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            let stillConnected = await MainActor.run { self?.isL2tpConnected ?? false }
            guard stillConnected else { return }
            let hasBug = await L2TPService.detectRxChecksumBugAfterConnect()
            guard hasBug else { return }
            await MainActor.run {
                guard let self, self.isL2tpConnected else { return }
                self.logManager.append("检测到当前有线网卡的 RX 硬件校验和卸载导致 L2TP 下 TCP 丢包（ICMP 正常但网页打不开），可临时关闭以修复。")
                self.presentAlertAfterDismissingSheets { $0.showL2tpRxChecksumFixConfirm = true }
            }
        }
    }

    public func executeDisableRxChecksumFix() async {
        showL2tpRxChecksumFixConfirm = false
        guard !isBusy else { return }
        isBusy = true
        onStatusChanged?()
        let res = await L2TPService.disableRxHardwareChecksum()
        isBusy = false
        onStatusChanged?()

        if res.exitCode == 0 {
            logManager.append("已临时关闭 RX 硬件校验和卸载（hwcksum_rx=0），L2TP 网页连接已恢复（重启后自动还原）。")
            activeAlert = AlertMessage(
                title: "已修复 L2TP 网卡兼容问题",
                message: "已临时关闭 RX 硬件校验和卸载（重启 Mac 后自动恢复默认）。\n现在可以直接打开网页测试。"
            )
            refreshNetworkDetectionInBackground()
        } else {
            let msg = res.stderr.isEmpty ? "用户取消了管理员授权" : res.stderr
            logManager.append("关闭 RX 硬件校验和卸载失败：\(msg)")
        }
    }

    @discardableResult
    private func dismissAuxiliarySheets() -> Bool {
        let hadOther = showSettings || showDiagnosis || showGuide || showAbout || presentedUpdateRelease != nil
        showSettings = false
        showDiagnosis = false
        showGuide = false
        showAbout = false
        presentedUpdateRelease = nil
        return hadOther
    }

    private func presentAuxiliarySheet(_ open: @escaping @MainActor (AppState) -> Void) {
        guard pendingChallenge == nil else {
            onRequireVisibleWindow?()
            return
        }
        onRequireVisibleWindow?()
        if dismissAuxiliarySheets() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
                guard let self, self.pendingChallenge == nil else { return }
                open(self)
            }
        } else {
            open(self)
        }
    }

    public func presentAlertAfterDismissingSheets(_ trigger: @escaping @MainActor (AppState) -> Void) {
        onRequireVisibleWindow?()
        guard pendingChallenge == nil else { return }
        if dismissAuxiliarySheets() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
                guard let self, self.pendingChallenge == nil else { return }
                trigger(self)
            }
        } else {
            trigger(self)
        }
    }

    public func presentUpdateSheet(_ release: ReleaseInfo) {
        presentAuxiliarySheet { $0.presentedUpdateRelease = release }
    }

    public func presentSettings() {
        presentAuxiliarySheet { $0.showSettings = true }
    }

    public func presentGuide() {
        presentAuxiliarySheet { $0.showGuide = true }
    }

    public func presentAbout() {
        presentAuxiliarySheet { $0.showAbout = true }
    }

    public func handleSystemDidWake() {
        logManager.append("检测到 Mac 从休眠唤醒，正在刷新网络环境状态...")
        scheduleNetworkDetect(delay: .milliseconds(1500), logOnlyOnChange: false, refreshInterfacesIfWebLogin: true)
    }

    public func checkForUpdates(interactive: Bool = true) async {
        guard !isCheckingUpdates else { return }
        isCheckingUpdates = true
        if interactive {
            updateStatusText = "正在检查 GitHub 最新版本..."
        }
        defer { isCheckingUpdates = false }

        let outcome = await UpdateCheckService.checkLatestRelease(currentVersion: Self.appVersion)
        switch outcome {
        case .updateAvailable(let current, let latest):
            hasCompletedAutoUpdateCheck = true
            availableUpdate = latest
            updateStatusText = "发现新版本 \(latest.tagName)"
            logManager.append("检查更新：发现新版本 \(latest.tagName)（当前 v\(current)）")
            if interactive {
                presentUpdateSheet(latest)
            }
        case .upToDate(let current, let latest):
            hasCompletedAutoUpdateCheck = true
            availableUpdate = nil
            updateStatusText = "已是最新版本（v\(current)）"
            logManager.append("检查更新：当前 v\(current) 已是最新版本（GitHub 最新为 \(latest.tagName)）")
            if interactive {
                presentNativeModalAlert(
                    title: "已是最新版本",
                    message: "当前运行的 ZJU Connect for Mac v\(current) 已是 GitHub Releases 上的最新版本（\(latest.tagName)）。"
                )
            }
        case .failed(let reason):
            if interactive {
                updateStatusText = "检查失败，请稍后重试"
                logManager.append("检查更新失败：\(reason)")
                presentNativeModalAlert(
                    title: "检查更新失败",
                    message: "\(reason)\n\n你也可以直接打开 GitHub Releases 页面手动查看。",
                    isError: true,
                    linkURL: UpdateCheckService.releasesPageURL,
                    linkTitle: "打开 Releases 页面"
                )
            } else {
                logManager.append("启动静默检查更新未完成：\(reason)")
            }
        }
    }

    private func presentNativeModalAlert(
        title: String,
        message: String,
        isError: Bool = false,
        linkURL: URL? = nil,
        linkTitle: String? = nil
    ) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = isError ? .warning : .informational
        if let linkTitle, linkURL != nil {
            alert.addButton(withTitle: linkTitle)
            alert.addButton(withTitle: "关闭")
        } else {
            alert.addButton(withTitle: "好")
        }

        if let targetWindow = NSApp.keyWindow ?? NSApp.mainWindow {
            alert.beginSheetModal(for: targetWindow) { response in
                if let linkURL, response == .alertFirstButtonReturn {
                    NSWorkspace.shared.open(linkURL)
                }
            }
        } else {
            let response = alert.runModal()
            if let linkURL, response == .alertFirstButtonReturn {
                NSWorkspace.shared.open(linkURL)
            }
        }
    }

    public func runNetworkDiagnosis() async {
        if !showDiagnosis {
            presentAuxiliarySheet { $0.showDiagnosis = true }
        }
        guard !isRunningDiagnosis else { return }
        isRunningDiagnosis = true
        let result = await NetworkDetectorService.detect()
        networkDetectGeneration &+= 1
        lastDetectResult = result
        hasCompletedInitialDetect = true
        reconcileSessionStates(with: result)
        logManager.append(result.formattedLogLine, showTimestamp: false)
        isRunningDiagnosis = false
    }

    public func exportLogs() {
        let panel = NSSavePanel()
        panel.title = "导出日志"
        panel.nameFieldStringValue = logManager.logFileURL.lastPathComponent
        panel.allowedContentTypes = [.log, .plainText]
        panel.canCreateDirectories = true

        if panel.runModal() == .OK, let dest = panel.url {
            do {
                try logManager.export(to: dest)
                activeAlert = AlertMessage(title: "导出日志", message: "日志已导出到：\n\(dest.path)")
            } catch {
                showError("导出失败，请检查目标路径是否可写。\n\(error.localizedDescription)")
            }
        }
    }

    // MARK: - Shutdown Cleanup

    public func cleanUpWhenQuit() {
        guard hasStarted else { return }
        persistQuickState()
        networkPathWatcher.stop()
        networkDetectTask?.cancel()
        rvpnReconnectTask?.cancel()
        stopSystemProxyGuard()
        l2tpMonitorTask?.cancel()
        activeRvpnSessionID = nil
        upstreamProxyRelay?.stop()
        upstreamProxyRelay = nil
        upstreamRelayState = nil
        zjuConnectController?.stop(waitForExit: true)
        if isSystemProxySet || SystemProxyService.isPointingToOwnProxy(
            ownHTTPPort: activeRvpnHttpPort,
            ownSocksPort: activeRvpnSocks5Port
        ) {
            SystemProxyService.restoreOrClearSystemProxySynchronously(restorePrevious: settings.restorePreviousProxy)
            isSystemProxySet = false
            backedUpProxySummary = nil
        }
    }

    // MARK: - Helpers

    private func showError(_ message: String) {
        presentAlertAfterDismissingSheets {
            $0.activeAlert = AlertMessage(title: "错误", message: message, isError: true)
        }
    }

    private func requestNotificationPermissionIfBundled() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func postNotification(title: String, body: String) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
