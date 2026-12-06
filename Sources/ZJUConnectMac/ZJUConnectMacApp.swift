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
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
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

    private let expandedMinSize = NSSize(width: 780, height: 539)
    private let expandedMaxSize = NSSize(width: 1440, height: 960)
    private let minLogDrawerWidth: CGFloat = 360

    private var lastDrawerWidth: CGFloat = 476
    private var shouldStartMinimized = false
    private var isQuitting = false
    private var isSecondaryInstance = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        shouldStartMinimized = ProcessInfo.processInfo.arguments.contains("-s")

        // Enforce single instance
        if let bundleID = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            let others = running.filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !others.isEmpty {
                isSecondaryInstance = true
                DistributedNotificationCenter.default().post(name: Self.reopenNotification, object: nil)
                if #available(macOS 14.0, *) {
                    others.first?.activate(options: [])
                } else {
                    others.first?.activate(options: [.activateIgnoringOtherApps])
                }
                NSApp.terminate(nil)
                return
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        ThemeManager.shared.captureDefaultBundleIconIfNeeded()
        ThemeManager.shared.apply(
            appearance: appState.settings.appearanceMode,
            accentMode: appState.settings.accentColorMode
        )
        setupMainMenu()
        setupMainWindow()
        setupStatusBarItem()

        appState.onStatusChanged = { [weak self] in
            self?.refreshStatusMenu()
        }
        appState.onRequestLogDrawerChange = { [weak self] open in
            self?.animateLogDrawer(open: open)
        }
        appState.onRequireVisibleWindow = { [weak self] in
            self?.showMainWindow()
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

    // MARK: - AppKit-Owned NSWindow (NSHostingView in Plain NSView Container — Immune to macOS 27 minSize Reset)

    private func setupMainWindow() {
        let hostingView = NSHostingView(rootView: MainView(appState: appState))
        // CRITICAL: Using NSHostingView inside a plain NSView container (instead of assigning
        // NSHostingController to window.contentViewController) prevents macOS 27 from resetting
        // window.contentMinSize back to (0, 0) on the first RunLoop cycle!
        hostingView.sizingOptions = []
        hostingView.translatesAutoresizingMaskIntoConstraints = true
        hostingView.autoresizingMask = [.width, .height]

        let container = NSView(frame: NSRect(origin: .zero, size: baseCompactSize))
        container.autoresizingMask = [.width, .height]
        hostingView.frame = container.bounds
        container.addSubview(hostingView)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: baseCompactSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.contentView = container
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

    private func leftColumnWidth(forContentHeight height: CGFloat) -> CGFloat {
        let clampedH = min(compactMaxSize.height, max(compactMinSize.height, height))
        return (baseCompactSize.width * (clampedH / baseCompactSize.height)).rounded()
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
            // Relax constraints cleanly during horizontal expansion; SwiftUI will NOT fight us (sizingOptions == []).
            window.contentResizeIncrements = NSSize(width: 1, height: 1)
            window.contentMinSize = compactMinSize
            window.contentMaxSize = expandedMaxSize
            appState.showLogDrawer = true

            // Strictly preserve current vertical height so drawer expansion is a seamless horizontal slide
            // while keeping the left control panel 1:1 pixel-identical to compact mode!
            let targetContentH = min(expandedMaxSize.height, max(expandedMinSize.height, currentContentSize.height))
            let leftW = leftColumnWidth(forContentHeight: targetContentH)
            let minExpandedW = max(expandedMinSize.width, leftW + 1 + minLogDrawerWidth)
            let desiredDrawerW = max(minLogDrawerWidth, lastDrawerWidth)
            var targetContentW = min(expandedMaxSize.width, max(minExpandedW, leftW + 1 + desiredDrawerW))
            var targetFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: NSSize(width: targetContentW, height: targetContentH)))

            var originX = currentFrame.origin.x
            if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
                if targetFrame.width > visible.width - 24 {
                    targetContentW = max(minExpandedW, visible.width - 24)
                    targetFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: NSSize(width: targetContentW, height: targetContentH)))
                }
                let overflowRight = (originX + targetFrame.width) - (visible.maxX - 12)
                if overflowRight > 0 {
                    originX = max(visible.minX + 12, originX - overflowRight)
                }
            }
            let originY = currentFrame.maxY - targetFrame.height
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
            let currentLeftW = leftColumnWidth(forContentHeight: currentContentSize.height)
            let currentDrawerW = currentContentSize.width - currentLeftW - 1
            if currentDrawerW >= minLogDrawerWidth {
                lastDrawerWidth = currentDrawerW
            }

            // Strictly preserve current vertical height (within compact bounds) and match exact 53:77 width!
            let exactH = min(compactMaxSize.height, max(compactMinSize.height, currentContentSize.height))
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

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard appState.showLogDrawer, !isAnimatingDrawer else { return frameSize }
        let proposedContent = sender.contentRect(forFrameRect: NSRect(origin: .zero, size: frameSize)).size
        let minContentW = max(expandedMinSize.width, leftColumnWidth(forContentHeight: proposedContent.height) + 1 + minLogDrawerWidth)
        if proposedContent.width < minContentW {
            let clampedFrame = sender.frameRect(forContentRect: NSRect(origin: .zero, size: NSSize(width: minContentW, height: proposedContent.height)))
            return clampedFrame.size
        }
        return frameSize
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
        // Never touch system proxy / backup / state if exiting as a duplicate secondary instance!
        guard !isSecondaryInstance else { return }
        isQuitting = true
        appState.cleanUpWhenQuit()
    }

    func showMainWindow() {
        let wasVisible = mainWindow?.isVisible ?? false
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
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        if !wasVisible && appState.hasCompletedInitialDetect {
            appState.scheduleNetworkDetect(delay: .zero, logOnlyOnChange: true)
        }
    }

    // MARK: - Native macOS Main Menu

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // 1. App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(makeMenuItem("关于 ZJU Connect for Mac", action: #selector(menuOpenAbout)))
        appMenu.addItem(makeMenuItem("检查更新...", action: #selector(menuCheckForUpdates)))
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
        helpMenu.addItem(makeMenuItem("关于 ZJU Connect for Mac", action: #selector(menuOpenAbout)))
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

    // MARK: - Menu Bar Status Item (7-State Eagle-Winged Shield Template Icons)

    private func setupStatusBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = StatusBarIconRenderer.makeIcon(for: .idle)
            button.imagePosition = .imageOnly
            button.toolTip = "ZJU Connect for Mac"
        }
        self.statusItem = item
        refreshStatusMenu()
    }

    private func currentStatusBarVisualState() -> StatusBarVisualState {
        if appState.isBusy || (appState.isRvpnConnected && !appState.isRvpnReady) {
            return .connecting
        }
        if appState.isRvpnConnected {
            if appState.isActiveRvpnTunMode {
                return .rvpnTun
            }
            if appState.isSystemProxySet {
                return .rvpnProxy
            }
            return .rvpnLocal
        }
        if appState.isWebLogged {
            return .webLogin
        }
        if appState.isL2tpConnected {
            return .l2tp
        }
        return .idle
    }

    private func refreshStatusMenu() {
        guard let item = statusItem else { return }

        let visualState = currentStatusBarVisualState()
        item.button?.image = StatusBarIconRenderer.makeIcon(for: visualState)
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

        if appState.mode == .rvpn && appState.isRvpnConnected && appState.isRvpnReady && !appState.isActiveRvpnTunMode {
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
        menu.addItem(makeMenuItem("检查更新...", action: #selector(menuCheckForUpdates)))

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

    @objc private func menuCheckForUpdates() {
        showMainWindow()
        Task { await appState.checkForUpdates(interactive: true) }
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

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(menuCreateL2tp):
            return !appState.isL2tpConnected && !appState.isBusy
        case #selector(menuSetStaticRoutes), #selector(menuDeleteStaticRoutes):
            return !appState.isBusy
        case #selector(menuClearSystemProxy):
            return !appState.isBusy && !appState.isUpdatingProxy
        case #selector(menuCopyTerminalProxy):
            return appState.mode == .rvpn
        case #selector(menuTogglePrimary):
            return !appState.isBusy
        case #selector(menuToggleProxy):
            return !appState.isUpdatingProxy
        default:
            return true
        }
    }

    @objc private func menuCreateL2tp() {
        guard !appState.isL2tpConnected && !appState.isBusy else { return }
        appState.presentAlertAfterDismissingSheets { $0.showCreateL2tpConfirm = true }
    }

    @objc private func menuSetStaticRoutes() {
        guard !appState.isBusy else { return }
        showMainWindow()
        Task { await appState.requestSetStaticRoutes() }
    }

    @objc private func menuDeleteStaticRoutes() {
        guard !appState.isBusy else { return }
        appState.presentAlertAfterDismissingSheets { $0.showDeleteRouteConfirm = true }
    }

    @objc private func menuClearSystemProxy() {
        guard !appState.isBusy && !appState.isUpdatingProxy else { return }
        appState.presentAlertAfterDismissingSheets { $0.showClearProxyConfirm = true }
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

/// Distinct menu bar visual states so users can identify the active connection mode at a single glance.
private enum StatusBarVisualState: Hashable {
    case idle
    case connecting
    case rvpnLocal
    case rvpnProxy
    case rvpnTun
    case webLogin
    case l2tp

    var iconWidth: CGFloat {
        switch self {
        case .idle: return 24
        case .rvpnLocal: return 27
        default: return 30
        }
    }
}

/// Renders crisp Retina-sharp Apple HIG template menu bar icons (24-30 x 18 pt) derived from the
/// eagle mascot app icon: a minimalist winged VPN shield with Wi-Fi/lock motif,
/// 4-point star accent, and distinct P / T / W / L mode badges.
@MainActor
private enum StatusBarIconRenderer {
    private static var cache: [StatusBarVisualState: NSImage] = [:]

    static func makeIcon(for state: StatusBarVisualState) -> NSImage {
        if let cached = cache[state] {
            return cached
        }

        let width = state.iconWidth
        let height: CGFloat = 18

        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            let isFilled = (state != .idle && state != .connecting)
            let cx: CGFloat = (state == .idle) ? (width / 2.0) : 9.2

            // 1. Sleek layered wings flanking the upper shield (2 curved tapered feathers per side)
            func makeWingPath(side: CGFloat) -> NSBezierPath {
                let wing = NSBezierPath()
                wing.move(to: NSPoint(x: cx + side * 4.5, y: 12.1))
                wing.curve(
                    to: NSPoint(x: cx + side * 9.0, y: 15.6),
                    controlPoint1: NSPoint(x: cx + side * 6.4, y: 13.4),
                    controlPoint2: NSPoint(x: cx + side * 8.1, y: 14.5)
                )
                wing.curve(
                    to: NSPoint(x: cx + side * 6.9, y: 11.4),
                    controlPoint1: NSPoint(x: cx + side * 8.9, y: 13.7),
                    controlPoint2: NSPoint(x: cx + side * 8.0, y: 12.2)
                )
                wing.curve(
                    to: NSPoint(x: cx + side * 8.2, y: 11.1),
                    controlPoint1: NSPoint(x: cx + side * 7.5, y: 11.4),
                    controlPoint2: NSPoint(x: cx + side * 7.9, y: 11.3)
                )
                wing.curve(
                    to: NSPoint(x: cx + side * 5.0, y: 8.6),
                    controlPoint1: NSPoint(x: cx + side * 7.6, y: 9.7),
                    controlPoint2: NSPoint(x: cx + side * 6.3, y: 8.9)
                )
                wing.line(to: NSPoint(x: cx + side * 4.5, y: 12.1))
                wing.close()
                wing.lineJoinStyle = .round
                wing.lineCapStyle = .round
                return wing
            }

            for side in [CGFloat(-1), CGFloat(1)] {
                let wing = makeWingPath(side: side)
                if isFilled {
                    NSColor.black.setFill()
                    wing.fill()
                } else {
                    NSColor.black.withAlphaComponent(0.85).setStroke()
                    wing.lineWidth = 1.05
                    wing.stroke()
                }
            }

            // 2. Crisp Flat VPN Shield in the center (echoing the flat shield in the app icon)
            let shield = NSBezierPath()
            shield.move(to: NSPoint(x: cx, y: 1.9))
            shield.curve(
                to: NSPoint(x: cx + 5.2, y: 9.2),
                controlPoint1: NSPoint(x: cx + 3.5, y: 3.1),
                controlPoint2: NSPoint(x: cx + 5.2, y: 5.9)
            )
            shield.line(to: NSPoint(x: cx + 5.2, y: 13.0))
            shield.curve(
                to: NSPoint(x: cx, y: 14.5),
                controlPoint1: NSPoint(x: cx + 3.4, y: 13.4),
                controlPoint2: NSPoint(x: cx + 1.5, y: 14.0)
            )
            shield.curve(
                to: NSPoint(x: cx - 5.2, y: 13.0),
                controlPoint1: NSPoint(x: cx - 1.5, y: 14.0),
                controlPoint2: NSPoint(x: cx - 3.4, y: 13.4)
            )
            shield.line(to: NSPoint(x: cx - 5.2, y: 9.2))
            shield.curve(
                to: NSPoint(x: cx, y: 1.9),
                controlPoint1: NSPoint(x: cx - 5.2, y: 5.9),
                controlPoint2: NSPoint(x: cx - 3.5, y: 3.1)
            )
            shield.close()
            shield.lineJoinStyle = .round
            shield.lineCapStyle = .round

            func drawSparkle(center: NSPoint, rOut: CGFloat, rIn: CGFloat) {
                let star = NSBezierPath()
                star.move(to: NSPoint(x: center.x, y: center.y + rOut))
                star.curve(to: NSPoint(x: center.x + rOut, y: center.y), controlPoint1: NSPoint(x: center.x + rIn, y: center.y + rIn), controlPoint2: NSPoint(x: center.x + rIn, y: center.y + rIn))
                star.curve(to: NSPoint(x: center.x, y: center.y - rOut), controlPoint1: NSPoint(x: center.x + rIn, y: center.y - rIn), controlPoint2: NSPoint(x: center.x + rIn, y: center.y - rIn))
                star.curve(to: NSPoint(x: center.x - rOut, y: center.y), controlPoint1: NSPoint(x: center.x - rIn, y: center.y - rIn), controlPoint2: NSPoint(x: center.x - rIn, y: center.y - rIn))
                star.curve(to: NSPoint(x: center.x, y: center.y + rOut), controlPoint1: NSPoint(x: center.x - rIn, y: center.y + rIn), controlPoint2: NSPoint(x: center.x - rIn, y: center.y + rIn))
                star.close()
                NSColor.black.setFill()
                star.fill()
            }

            func drawBadge(_ letter: String, rect: NSRect) {
                let pill = NSBezierPath(roundedRect: rect, xRadius: 2.3, yRadius: 2.3)
                NSColor.black.setFill()
                pill.fill()

                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                let font = NSFont.systemFont(ofSize: 7.4, weight: .heavy)
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
                let attributed = NSAttributedString(string: letter, attributes: attrs)
                let size = attributed.size()
                let origin = NSPoint(x: rect.midX - size.width / 2.0, y: rect.midY - size.height / 2.0 + 0.15)
                attributed.draw(at: origin)
                NSGraphicsContext.restoreGraphicsState()
            }

            if isFilled {
                // Clean hairline separation between wing roots and filled shield for razor-sharp 18pt legibility
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                NSColor.black.setStroke()
                shield.lineWidth = 1.7
                shield.stroke()
                NSGraphicsContext.restoreGraphicsState()

                NSColor.black.setFill()
                shield.fill()

                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                NSColor.black.setStroke()
                NSColor.black.setFill()

                switch state {
                case .webLogin:
                    // Campus Web Login: crisp multi-band Wi-Fi waves inside shield
                    let outerWave = NSBezierPath()
                    outerWave.appendArc(withCenter: NSPoint(x: cx, y: 5.5), radius: 3.9, startAngle: 44, endAngle: 136, clockwise: false)
                    outerWave.lineWidth = 1.25
                    outerWave.lineCapStyle = .round
                    outerWave.stroke()

                    let innerWave = NSBezierPath()
                    innerWave.appendArc(withCenter: NSPoint(x: cx, y: 5.5), radius: 2.15, startAngle: 44, endAngle: 136, clockwise: false)
                    innerWave.lineWidth = 1.25
                    innerWave.lineCapStyle = .round
                    innerWave.stroke()

                    NSBezierPath(ovalIn: NSRect(x: cx - 0.9, y: 4.5, width: 1.8, height: 1.8)).fill()

                case .l2tp:
                    // Wired L2TP: crisp Ethernet RJ45 connector silhouette inside shield
                    NSBezierPath(roundedRect: NSRect(x: cx - 2.3, y: 6.4, width: 4.6, height: 3.3), xRadius: 0.75, yRadius: 0.75).fill()
                    NSBezierPath(roundedRect: NSRect(x: cx - 1.35, y: 9.3, width: 2.7, height: 1.2), xRadius: 0.35, yRadius: 0.35).fill()
                    NSBezierPath(roundedRect: NSRect(x: cx - 0.75, y: 4.0, width: 1.5, height: 2.6), xRadius: 0.55, yRadius: 0.55).fill()

                default:
                    // RVPN / System Proxy / TUN: Wi-Fi arc + encrypted padlock (matching app icon shield)
                    let arc = NSBezierPath()
                    arc.appendArc(withCenter: NSPoint(x: cx, y: 8.1), radius: 2.95, startAngle: 40, endAngle: 140, clockwise: false)
                    arc.lineWidth = 1.3
                    arc.lineCapStyle = .round
                    arc.stroke()

                    NSBezierPath(roundedRect: NSRect(x: cx - 1.85, y: 5.0, width: 3.7, height: 2.5), xRadius: 0.7, yRadius: 0.7).fill()

                    let shackle = NSBezierPath()
                    shackle.appendArc(withCenter: NSPoint(x: cx, y: 7.45), radius: 1.05, startAngle: 0, endAngle: 180, clockwise: false)
                    shackle.lineWidth = 1.05
                    shackle.lineCapStyle = .round
                    shackle.stroke()
                }
                NSGraphicsContext.restoreGraphicsState()
            } else {
                // Clear wing root behind hollow shield interior so outline stays crisp
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                NSColor.black.setFill()
                shield.fill()
                NSGraphicsContext.restoreGraphicsState()

                // Idle / Connecting: hollow outline eagle-winged shield + Wi-Fi lock
                NSColor.black.setStroke()
                shield.lineWidth = 1.35
                shield.stroke()

                let arc = NSBezierPath()
                arc.appendArc(withCenter: NSPoint(x: cx, y: 8.1), radius: 2.65, startAngle: 40, endAngle: 140, clockwise: false)
                arc.lineWidth = 1.2
                arc.lineCapStyle = .round
                arc.stroke()

                NSColor.black.setFill()
                NSBezierPath(roundedRect: NSRect(x: cx - 1.6, y: 5.1, width: 3.2, height: 2.15), xRadius: 0.6, yRadius: 0.6).fill()

                let shackle = NSBezierPath()
                shackle.appendArc(withCenter: NSPoint(x: cx, y: 7.2), radius: 0.95, startAngle: 0, endAngle: 180, clockwise: false)
                shackle.lineWidth = 1.0
                shackle.lineCapStyle = .round
                shackle.stroke()
            }

            // 3. Right-side mode indicator (4-point star / compact mode badge with crisp breathing gap)
            switch state {
            case .idle:
                break
            case .connecting:
                NSColor.black.setFill()
                for idx in 0..<3 {
                    let y = 4.6 + CGFloat(idx) * 3.1
                    NSBezierPath(ovalIn: NSRect(x: 22.6, y: y, width: 2.0, height: 2.0)).fill()
                }
            case .rvpnLocal:
                drawSparkle(center: NSPoint(x: 22.4, y: 9.2), rOut: 2.9, rIn: 0.78)
            case .rvpnProxy:
                drawBadge("P", rect: NSRect(x: 20.3, y: 2.8, width: 8.5, height: 8.6))
                drawSparkle(center: NSPoint(x: 24.55, y: 14.2), rOut: 1.8, rIn: 0.48)
            case .rvpnTun:
                drawBadge("T", rect: NSRect(x: 20.3, y: 2.8, width: 8.5, height: 8.6))
                drawSparkle(center: NSPoint(x: 24.55, y: 14.2), rOut: 1.8, rIn: 0.48)
            case .webLogin:
                drawBadge("W", rect: NSRect(x: 20.0, y: 4.5, width: 9.0, height: 8.8))
            case .l2tp:
                drawBadge("L", rect: NSRect(x: 20.3, y: 4.5, width: 8.5, height: 8.8))
            }

            return true
        }
        image.isTemplate = true
        cache[state] = image
        return image
    }
}
