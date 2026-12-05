import SwiftUI
import AppKit
import Combine
import Darwin
import ZJUConnectCore

@main
struct ZJUConnectMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Window("ZJU Connect for Mac", id: "main") {
            MainView(appState: appDelegate.appState)
                .onAppear {
                    appDelegate.configureMainWindowIfNeeded()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 424, height: 616)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("关于 ZJU Connect for Mac") {
                    appDelegate.showMainWindow()
                    appDelegate.appState.presentAbout()
                }
            }
            CommandGroup(replacing: .appSettings) {
                Button("设置...") {
                    appDelegate.showMainWindow()
                    appDelegate.appState.presentSettings()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(after: .newItem) {
                Button("切换运行日志面板") {
                    appDelegate.showMainWindow()
                    withAnimation(AppMotion.contentFade) {
                        appDelegate.appState.showLogDrawer.toggle()
                    }
                }
                .keyboardShortcut("l", modifiers: .command)

                Button("复制终端代理命令") {
                    appDelegate.appState.copyTerminalProxyCommand()
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])

                Divider()

                Button("导出日志...") {
                    appDelegate.showMainWindow()
                    appDelegate.appState.exportLogs()
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
            }
            CommandMenu("高级") {
                Button("创建 L2TP VPN...") {
                    appDelegate.showMainWindow()
                    appDelegate.appState.showCreateL2tpConfirm = true
                }
                .disabled(appDelegate.appState.isL2tpConnected || appDelegate.appState.isBusy)

                Menu("静态路由") {
                    Button("设置静态路由...") {
                        appDelegate.showMainWindow()
                        Task { await appDelegate.appState.requestSetStaticRoutes() }
                    }
                    .disabled(appDelegate.appState.isBusy)

                    Button("删除静态路由...") {
                        appDelegate.showMainWindow()
                        appDelegate.appState.showDeleteRouteConfirm = true
                    }
                    .disabled(appDelegate.appState.isBusy)
                }
            }
            CommandGroup(replacing: .help) {
                Button("使用指南...") {
                    appDelegate.showMainWindow()
                    appDelegate.appState.presentGuide()
                }
                .keyboardShortcut("/", modifiers: [.command, .shift])

                Button("网络诊断") {
                    appDelegate.showMainWindow()
                    Task { await appDelegate.appState.runNetworkDiagnosis() }
                }
                Button("清除系统代理") {
                    appDelegate.showMainWindow()
                    appDelegate.appState.showClearProxyConfirm = true
                }
                Divider()
                Button("关于本软件") {
                    appDelegate.showMainWindow()
                    appDelegate.appState.presentAbout()
                }
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let reopenNotification = Notification.Name("com.zjuconnect.mac.reopen")

    let appState = AppState()
    private var statusItem: NSStatusItem?
    private weak var mainWindow: NSWindow?
    private var logDrawerCancellable: AnyCancellable?
    private var lastExpandedWidth: CGFloat = 900
    private var lastExpandedHeight: CGFloat = 616
    private let collapsedWidth: CGFloat = 424
    private let defaultHeight: CGFloat = 616
    private let expandedMinWidth: CGFloat = 760
    private var shouldStartMinimized = false
    private var isQuitting = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Ignore SIGPIPE globally on macOS so writing to a closed subprocess pipe/FIFO
        // (e.g. during rapid disconnect or challenge cancel) never terminates the GUI app.
        signal(SIGPIPE, SIG_IGN)
        shouldStartMinimized = ProcessInfo.processInfo.arguments.contains("-s")

        // Enforce single instance
        if let bundleID = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            let others = running.filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !others.isEmpty {
                DistributedNotificationCenter.default().post(name: Self.reopenNotification, object: nil)
                others.first?.activate(options: [.activateIgnoringOtherApps])
                NSApp.terminate(nil)
                return
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupStatusBarItem()

        appState.onStatusChanged = { [weak self] in
            self?.refreshStatusMenu()
        }
        logDrawerCancellable = appState.$showLogDrawer
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] expanded in
                self?.updateMainWindowSize(expanded: expanded, animated: true)
            }
        appState.startIfNeeded()

        DistributedNotificationCenter.default().addObserver(
            forName: Self.reopenNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.showMainWindow()
            }
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.appState.handleSystemDidWake()
            }
        }

        if shouldStartMinimized {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                for window in NSApp.windows where window.title.contains("ZJU Connect") {
                    window.orderOut(nil)
                }
            }
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func configureMainWindowIfNeeded() {
        guard mainWindow == nil else { return }
        if let window = NSApp.windows.first(where: { $0.canBecomeKey && !($0 is NSPanel) }) {
            mainWindow = window
            window.delegate = self
            window.title = "ZJU Connect for Mac v\(AppState.appVersion)"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.backgroundColor = .windowBackgroundColor
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = true
            updateMainWindowSize(expanded: appState.showLogDrawer, animated: false)
            if shouldStartMinimized {
                window.orderOut(nil)
            }
        }
    }

    func updateMainWindowSize(expanded: Bool, animated: Bool) {
        guard let window = mainWindow ?? NSApp.windows.first(where: { $0.canBecomeKey && !($0 is NSPanel) }) else {
            return
        }
        let currentFrame = window.frame

        if expanded {
            // Expanded log dashboard: strictly enforces readable minimum (760x616),
            // unlimited maximum so Half-Screen Tiling & Full-Screen NEVER get black borders or gaps.
            window.styleMask.insert(.resizable)
            window.collectionBehavior = [.fullScreenPrimary, .moveToActiveSpace]
            window.standardWindowButton(.zoomButton)?.isEnabled = true
            window.minSize = NSSize(width: expandedMinWidth, height: defaultHeight)
            window.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

            if window.styleMask.contains(.fullScreen) || currentFrame.width >= expandedMinWidth {
                return
            }

            let targetWidth = max(900, lastExpandedWidth)
            let targetHeight = max(defaultHeight, lastExpandedHeight)

            var newOriginX = currentFrame.origin.x
            var newOriginY = currentFrame.maxY - targetHeight
            if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
                let clampedWidth = min(targetWidth, visible.width - 24)
                let clampedHeight = min(targetHeight, visible.height - 24)
                let overflowRight = (newOriginX + clampedWidth) - (visible.maxX - 12)
                if overflowRight > 0 {
                    newOriginX = max(visible.minX + 12, newOriginX - overflowRight)
                }
                if newOriginY < visible.minY + 12 {
                    newOriginY = visible.minY + 12
                }
                let targetFrame = NSRect(x: newOriginX, y: newOriginY, width: clampedWidth, height: clampedHeight)
                window.setFrame(targetFrame, display: true, animate: animated)
                return
            }
            let targetFrame = NSRect(x: newOriginX, y: newOriginY, width: targetWidth, height: targetHeight)
            window.setFrame(targetFrame, display: true, animate: animated)
        } else {
            // If closing logs while in macOS Full-Screen, exit Full-Screen first;
            // windowDidExitFullScreen will then snap cleanly back to locked compact size.
            if window.styleMask.contains(.fullScreen) {
                window.toggleFullScreen(nil)
                return
            }

            if currentFrame.width >= expandedMinWidth {
                lastExpandedWidth = currentFrame.width
                lastExpandedHeight = currentFrame.height
            }

            // Compact panel: strictly locked at 424x616 (no shrinking to hide info, no blank stretching, no tiling).
            window.minSize = NSSize(width: collapsedWidth, height: defaultHeight)
            window.maxSize = NSSize(width: collapsedWidth, height: defaultHeight)
            window.styleMask.remove(.resizable)
            window.collectionBehavior = [.fullScreenNone, .moveToActiveSpace]
            window.standardWindowButton(.zoomButton)?.isEnabled = false

            let newOriginY = currentFrame.maxY - defaultHeight
            let targetFrame = NSRect(x: currentFrame.origin.x, y: newOriginY, width: collapsedWidth, height: defaultHeight)
            window.setFrame(targetFrame, display: true, animate: animated)
        }
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard sender === mainWindow else { return frameSize }
        if !appState.showLogDrawer {
            return NSSize(width: collapsedWidth, height: defaultHeight)
        }
        return NSSize(
            width: max(expandedMinWidth, frameSize.width),
            height: max(defaultHeight, frameSize.height)
        )
    }

    func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
        guard window === mainWindow else { return true }
        return appState.showLogDrawer
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        if !appState.showLogDrawer {
            updateMainWindowSize(expanded: false, animated: true)
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if isQuitting { return true }
        // Match Windows tray behavior: hide to menu bar instead of terminating
        sender.orderOut(nil)
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        isQuitting = true
        appState.cleanUpWhenQuit()
    }

    func showMainWindow() {
        configureMainWindowIfNeeded()
        if let window = mainWindow ?? NSApp.windows.first(where: { $0.canBecomeKey }) {
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Menu Bar Status Item

    private func setupStatusBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "network", accessibilityDescription: "ZJU Connect")
            button.toolTip = "ZJU Connect for Mac"
        }
        self.statusItem = item
        refreshStatusMenu()
    }

    private func refreshStatusMenu() {
        guard let item = statusItem else { return }

        let symbolName = appState.isAnyConnectionActive ? "network.badge.shield.half.filled" : "network"
        item.button?.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "ZJU Connect")
        item.button?.toolTip = "ZJU Connect for Mac - \(appState.statusSummary)"

        let menu = NSMenu()

        let statusLine = NSMenuItem(title: appState.statusSummary, action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)

        menu.addItem(.separator())

        let toggleTitle: String
        switch appState.mode {
        case .rvpn:
            toggleTitle = appState.isRvpnConnected ? "断开 RVPN" : "连接 RVPN"
        case .webLogin:
            toggleTitle = appState.isWebLogged ? "注销网页认证" : "登录网页认证"
        case .l2tp:
            toggleTitle = appState.isL2tpConnected ? "断开 L2TP" : "连接 L2TP"
        }
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(menuTogglePrimary), keyEquivalent: "")
        toggleItem.target = self
        toggleItem.isEnabled = !appState.isBusy
        menu.addItem(toggleItem)

        if appState.mode == .rvpn && appState.isRvpnConnected && appState.isRvpnReady && !appState.settings.tunMode {
            let proxyTitle = appState.isSystemProxySet
                ? (appState.backedUpProxySummary != nil ? "恢复原系统代理" : "清除系统代理")
                : "设置系统代理"
            let proxyItem = NSMenuItem(title: proxyTitle, action: #selector(menuToggleProxy), keyEquivalent: "")
            proxyItem.target = self
            proxyItem.isEnabled = !appState.isUpdatingProxy
            menu.addItem(proxyItem)
        }

        if appState.mode == .rvpn {
            let copyCmdItem = NSMenuItem(title: "复制终端代理命令", action: #selector(menuCopyTerminalProxy), keyEquivalent: "")
            copyCmdItem.target = self
            menu.addItem(copyCmdItem)
        }

        menu.addItem(.separator())

        let showItem = NSMenuItem(title: "显示主窗口", action: #selector(menuShowWindow), keyEquivalent: "")
        showItem.target = self
        menu.addItem(showItem)

        let settingsItem = NSMenuItem(title: "设置...", action: #selector(menuOpenSettings), keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let guideItem = NSMenuItem(title: "使用指南...", action: #selector(menuOpenGuide), keyEquivalent: "")
        guideItem.target = self
        menu.addItem(guideItem)

        let diagItem = NSMenuItem(title: "网络诊断", action: #selector(menuOpenDiagnosis), keyEquivalent: "")
        diagItem.target = self
        menu.addItem(diagItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 ZJU Connect", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
    }

    @objc private func menuShowWindow() {
        showMainWindow()
    }

    @objc private func menuOpenSettings() {
        showMainWindow()
        appState.presentSettings()
    }

    @objc private func menuOpenGuide() {
        showMainWindow()
        appState.presentGuide()
    }

    @objc private func menuOpenDiagnosis() {
        showMainWindow()
        Task { await appState.runNetworkDiagnosis() }
    }

    @objc private func menuTogglePrimary() {
        Task { await appState.performPrimaryAction() }
    }

    @objc private func menuToggleProxy() {
        Task { await appState.toggleSystemProxy() }
    }

    @objc private func menuCopyTerminalProxy() {
        appState.copyTerminalProxyCommand()
    }

    @objc private func menuQuit() {
        isQuitting = true
        NSApp.terminate(nil)
    }
}
