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
    private var lastCompactSize = NSSize(width: 424, height: 616)
    private var lastExpandedWidth: CGFloat = 900
    private var lastExpandedHeight: CGFloat = 616
    private let baseCompactWidth: CGFloat = 424
    private let baseCompactHeight: CGFloat = 616
    private let compactMinWidth: CGFloat = 374
    private let compactMinHeight: CGFloat = 543
    private let compactMaxWidth: CGFloat = 615
    private let compactMaxHeight: CGFloat = 893
    private let expandedMinWidth: CGFloat = 780
    private let expandedMinHeight: CGFloat = 616
    private let expandedMaxWidth: CGFloat = 1440
    private let expandedMaxHeight: CGFloat = 960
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
            window.styleMask.insert([.fullSizeContentView, .resizable])
            // Disable Full-Screen and green-button Zoom/Tiling permanently for this utility app
            window.collectionBehavior = [.fullScreenNone, .moveToActiveSpace]
            window.standardWindowButton(.zoomButton)?.isEnabled = false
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

        // Keep Full-Screen & Zoom disabled in both modes
        window.collectionBehavior = [.fullScreenNone, .moveToActiveSpace]
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.styleMask.insert(.resizable)

        if expanded {
            // Save current compact proportional size before expanding
            if currentFrame.width < expandedMinWidth {
                lastCompactSize = currentFrame.size
            }

            // Switch to free resize (clears aspectRatio cleanly in AppKit) with strict readable minSize
            window.resizeIncrements = NSSize(width: 1, height: 1)
            window.minSize = NSSize(width: expandedMinWidth, height: expandedMinHeight)
            window.maxSize = NSSize(width: expandedMaxWidth, height: expandedMaxHeight)

            let targetWidth = min(expandedMaxWidth, max(expandedMinWidth, lastExpandedWidth))
            let targetHeight = min(expandedMaxHeight, max(expandedMinHeight, lastExpandedHeight))

            var newOriginX = currentFrame.origin.x
            var newOriginY = currentFrame.maxY - targetHeight
            var finalWidth = targetWidth
            var finalHeight = targetHeight

            if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
                finalWidth = min(finalWidth, visible.width - 24)
                finalHeight = min(finalHeight, visible.height - 24)
                let overflowRight = (newOriginX + finalWidth) - (visible.maxX - 12)
                if overflowRight > 0 {
                    newOriginX = max(visible.minX + 12, newOriginX - overflowRight)
                }
                newOriginY = currentFrame.maxY - finalHeight
                if newOriginY < visible.minY + 12 {
                    newOriginY = visible.minY + 12
                }
            }

            let targetFrame = NSRect(x: newOriginX, y: newOriginY, width: finalWidth, height: finalHeight)
            window.setFrame(targetFrame, display: true, animate: animated)
        } else {
            // Save current expanded log window size before collapsing
            if currentFrame.width >= expandedMinWidth {
                lastExpandedWidth = currentFrame.width
                lastExpandedHeight = currentFrame.height
            }

            // Lock to native proportional aspect ratio (424 : 616) — zero twitch, zero bounce!
            window.minSize = NSSize(width: compactMinWidth, height: compactMinHeight)
            window.maxSize = NSSize(width: compactMaxWidth, height: compactMaxHeight)
            window.aspectRatio = NSSize(width: baseCompactWidth, height: baseCompactHeight)

            let targetWidth = min(compactMaxWidth, max(compactMinWidth, lastCompactSize.width))
            let targetHeight = (targetWidth * (baseCompactHeight / baseCompactWidth)).rounded()
            let clampedHeight = min(compactMaxHeight, max(compactMinHeight, targetHeight))

            var newOriginY = currentFrame.maxY - clampedHeight
            if let visible = (window.screen ?? NSScreen.main)?.visibleFrame, newOriginY < visible.minY + 12 {
                newOriginY = visible.minY + 12
            }

            let targetFrame = NSRect(x: currentFrame.origin.x, y: newOriginY, width: targetWidth, height: clampedHeight)
            window.setFrame(targetFrame, display: true, animate: animated)
        }
    }

    func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
        false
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
        if let window = mainWindow ?? NSApp.windows.first(where: { $0.canBecomeKey && !($0 is NSPanel) }) {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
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
