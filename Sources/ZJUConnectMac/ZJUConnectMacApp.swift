import SwiftUI
import AppKit
import QuartzCore
import Darwin
import ZJUConnectCore

@main
@MainActor
enum ZJUConnectMacLauncher {
    // Strong retention so NSApplication.delegate (which is weak) stays alive for the entire app lifetime.
    private static let appDelegate = AppDelegate()

    static func main() {
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        app.delegate = appDelegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let reopenNotification = Notification.Name("com.zjuconnect.mac.reopen")

    let appState = AppState()
    private var statusItem: NSStatusItem?
    private var mainWindow: NSWindow?
    private var isAnimatingDrawer = false

    // Exact integer multiples of 53 : 77 (zero floating-point rounding drift at min/max!)
    private let aspectUnitW: CGFloat = 53
    private let aspectUnitH: CGFloat = 77
    private let baseCompactSize = NSSize(width: 424, height: 616)   // 8x
    private let compactMinSize = NSSize(width: 371, height: 539)    // 7x
    private let compactMaxSize = NSSize(width: 583, height: 847)    // 11x

    private let expandedMinSize = NSSize(width: 780, height: 616)
    private let expandedMaxSize = NSSize(width: 1440, height: 960)

    private var lastCompactSize = NSSize(width: 424, height: 616)
    private var lastExpandedSize = NSSize(width: 900, height: 616)
    private var shouldStartMinimized = false
    private var isQuitting = false

    func applicationWillFinishLaunching(_ notification: Notification) {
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
        setupMainMenu()
        setupMainWindow()
        setupStatusBarItem()

        appState.onStatusChanged = { [weak self] in
            self?.refreshStatusMenu()
        }
        appState.onRequestLogDrawerChange = { [weak self] open in
            self?.animateLogDrawer(open: open)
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

        if !shouldStartMinimized {
            showMainWindow()
        }
    }

    // MARK: - AppKit-Owned NSWindow (Single Source of Truth — Zero SwiftUI Tug-of-War)

    private func setupMainWindow() {
        let hostingController = NSHostingController(rootView: MainView(appState: appState))
        // CRITICAL: Disable SwiftUI -> NSWindow sizing feedback so SwiftUI NEVER overwrites
        // contentMinSize / contentMaxSize / contentAspectRatio or fights NSAnimationContext!
        hostingController.sizingOptions = []

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: baseCompactSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hostingController
        window.delegate = self
        window.title = "ZJU Connect for Mac v\(AppState.appVersion)"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .windowBackgroundColor
        window.collectionBehavior = [.fullScreenNone, .moveToActiveSpace]
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false

        applyWindowConstraints(expanded: appState.showLogDrawer, window: window)
        window.setContentSize(baseCompactSize)
        window.center()

        self.mainWindow = window
    }

    private func applyWindowConstraints(expanded: Bool, window: NSWindow) {
        window.collectionBehavior = [.fullScreenNone, .moveToActiveSpace]
        window.standardWindowButton(.zoomButton)?.isEnabled = false

        if expanded {
            window.contentResizeIncrements = NSSize(width: 1, height: 1)
            window.contentMinSize = expandedMinSize
            window.contentMaxSize = expandedMaxSize
        } else {
            window.contentMinSize = compactMinSize
            window.contentMaxSize = compactMaxSize
            window.contentAspectRatio = NSSize(width: aspectUnitW, height: aspectUnitH)
        }
    }

    func animateLogDrawer(open: Bool) {
        guard !isAnimatingDrawer else { return }
        guard let window = mainWindow else {
            appState.showLogDrawer = open
            return
        }

        let currentFrame = window.frame
        let currentContentSize = window.contentRect(forFrameRect: currentFrame).size
        isAnimatingDrawer = true

        if open {
            if currentContentSize.width < expandedMinSize.width {
                lastCompactSize = currentContentSize
            }

            // Relax constraints cleanly during animation; SwiftUI will NOT fight us because sizingOptions == []!
            window.contentResizeIncrements = NSSize(width: 1, height: 1)
            window.contentMinSize = compactMinSize
            window.contentMaxSize = expandedMaxSize
            appState.showLogDrawer = true

            var targetContentW = min(expandedMaxSize.width, max(expandedMinSize.width, lastExpandedSize.width))
            var targetContentH = min(expandedMaxSize.height, max(expandedMinSize.height, lastExpandedSize.height))
            var targetFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: NSSize(width: targetContentW, height: targetContentH)))

            var originX = currentFrame.origin.x
            var originY = currentFrame.maxY - targetFrame.height
            if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
                if targetFrame.width > visible.width - 24 {
                    targetContentW = max(expandedMinSize.width, visible.width - 24)
                }
                if targetFrame.height > visible.height - 24 {
                    targetContentH = max(expandedMinSize.height, visible.height - 24)
                }
                targetFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: NSSize(width: targetContentW, height: targetContentH)))
                let overflowRight = (originX + targetFrame.width) - (visible.maxX - 12)
                if overflowRight > 0 {
                    originX = max(visible.minX + 12, originX - overflowRight)
                }
                originY = currentFrame.maxY - targetFrame.height
                if originY < visible.minY + 12 {
                    originY = visible.minY + 12
                }
            }
            let finalFrame = NSRect(x: originX, y: originY, width: targetFrame.width, height: targetFrame.height)

            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                window.animator().setFrame(finalFrame, display: true)
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.applyWindowConstraints(expanded: true, window: window)
                    self.isAnimatingDrawer = false
                }
            })
        } else {
            if currentContentSize.width >= expandedMinSize.width {
                lastExpandedSize = currentContentSize
            }

            let clampedW = min(compactMaxSize.width, max(compactMinSize.width, lastCompactSize.width))
            let exactH = min(compactMaxSize.height, max(compactMinSize.height, (clampedW * aspectUnitH / aspectUnitW).rounded()))
            let exactW = min(compactMaxSize.width, max(compactMinSize.width, (exactH * aspectUnitW / aspectUnitH).rounded()))
            let targetFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: NSSize(width: exactW, height: exactH)))

            var originY = currentFrame.maxY - targetFrame.height
            if let visible = (window.screen ?? NSScreen.main)?.visibleFrame, originY < visible.minY + 12 {
                originY = visible.minY + 12
            }
            let finalFrame = NSRect(x: currentFrame.origin.x, y: originY, width: targetFrame.width, height: targetFrame.height)

            window.contentResizeIncrements = NSSize(width: 1, height: 1)
            window.contentMinSize = compactMinSize
            window.contentMaxSize = expandedMaxSize

            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                window.animator().setFrame(finalFrame, display: true)
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.appState.showLogDrawer = false
                    self.applyWindowConstraints(expanded: false, window: window)
                    self.isAnimatingDrawer = false
                }
            })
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
        if mainWindow == nil {
            setupMainWindow()
        }
        if let window = mainWindow {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Native macOS Main Menu

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // 1. App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(makeMenuItem("关于 ZJU Connect for Mac", action: #selector(menuOpenAbout)))
        appMenu.addItem(.separator())
        appMenu.addItem(makeMenuItem("设置...", action: #selector(menuOpenSettings), key: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "隐藏 ZJU Connect", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        let hideOthers = NSMenuItem(title: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(NSMenuItem(title: "显示全部", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: ""))
        appMenu.addItem(.separator())
        appMenu.addItem(makeMenuItem("退出 ZJU Connect", action: #selector(menuQuit), key: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 2. File / Actions Menu
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "操作")
        fileMenu.addItem(makeMenuItem("切换运行日志面板", action: #selector(menuToggleLogDrawer), key: "l"))
        fileMenu.addItem(makeMenuItem("复制终端代理命令", action: #selector(menuCopyTerminalProxy), key: "c", modifiers: [.command, .shift]))
        fileMenu.addItem(.separator())
        fileMenu.addItem(makeMenuItem("导出日志...", action: #selector(menuExportLogs), key: "e", modifiers: [.command, .shift]))
        fileMenu.addItem(.separator())
        fileMenu.addItem(NSMenuItem(title: "隐藏主窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // 3. Standard Edit Menu (ensures Cmd+C / Cmd+V / Cmd+A / Cmd+Z work in all text inputs)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(NSMenuItem(title: "撤销", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 4. Advanced Menu
        let advMenuItem = NSMenuItem()
        let advMenu = NSMenu(title: "高级")
        advMenu.addItem(makeMenuItem("创建 L2TP VPN...", action: #selector(menuCreateL2tp)))
        let routeSubItem = NSMenuItem(title: "静态路由", action: nil, keyEquivalent: "")
        let routeMenu = NSMenu(title: "静态路由")
        routeMenu.addItem(makeMenuItem("设置静态路由...", action: #selector(menuSetStaticRoutes)))
        routeMenu.addItem(makeMenuItem("删除静态路由...", action: #selector(menuDeleteStaticRoutes)))
        routeSubItem.submenu = routeMenu
        advMenu.addItem(routeSubItem)
        advMenuItem.submenu = advMenu
        mainMenu.addItem(advMenuItem)

        // 5. Help Menu
        let helpMenuItem = NSMenuItem()
        let helpMenu = NSMenu(title: "帮助")
        helpMenu.addItem(makeMenuItem("使用指南...", action: #selector(menuOpenGuide), key: "/", modifiers: [.command, .shift]))
        helpMenu.addItem(makeMenuItem("网络诊断", action: #selector(menuOpenDiagnosis)))
        helpMenu.addItem(makeMenuItem("清除系统代理", action: #selector(menuClearSystemProxy)))
        helpMenu.addItem(.separator())
        helpMenu.addItem(makeMenuItem("关于本软件", action: #selector(menuOpenAbout)))
        helpMenuItem.submenu = helpMenu
        mainMenu.addItem(helpMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.helpMenu = helpMenu
    }

    private func makeMenuItem(
        _ title: String,
        action: Selector,
        key: String = "",
        modifiers: NSEvent.ModifierFlags = [.command]
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        if !key.isEmpty {
            item.keyEquivalentModifierMask = modifiers
        }
        return item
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

        menu.addItem(makeMenuItem("显示主窗口", action: #selector(menuShowWindow)))
        menu.addItem(makeMenuItem("设置...", action: #selector(menuOpenSettings)))
        menu.addItem(makeMenuItem("使用指南...", action: #selector(menuOpenGuide)))
        menu.addItem(makeMenuItem("网络诊断", action: #selector(menuOpenDiagnosis)))

        menu.addItem(.separator())

        menu.addItem(makeMenuItem("退出 ZJU Connect", action: #selector(menuQuit), key: "q"))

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

    @objc private func menuOpenAbout() {
        showMainWindow()
        appState.presentAbout()
    }

    @objc private func menuOpenDiagnosis() {
        showMainWindow()
        Task { await appState.runNetworkDiagnosis() }
    }

    @objc private func menuToggleLogDrawer() {
        showMainWindow()
        appState.toggleLogDrawer()
    }

    @objc private func menuExportLogs() {
        showMainWindow()
        appState.exportLogs()
    }

    @objc private func menuCreateL2tp() {
        guard !appState.isL2tpConnected && !appState.isBusy else { return }
        showMainWindow()
        appState.showCreateL2tpConfirm = true
    }

    @objc private func menuSetStaticRoutes() {
        guard !appState.isBusy else { return }
        showMainWindow()
        Task { await appState.requestSetStaticRoutes() }
    }

    @objc private func menuDeleteStaticRoutes() {
        guard !appState.isBusy else { return }
        showMainWindow()
        appState.showDeleteRouteConfirm = true
    }

    @objc private func menuClearSystemProxy() {
        showMainWindow()
        appState.showClearProxyConfirm = true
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
