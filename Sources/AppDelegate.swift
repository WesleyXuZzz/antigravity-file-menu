import AppKit
import Foundation

extension Notification.Name {
    static let antigravityFileMenuReopen = Notification.Name("io.github.wesleyxuzzz.antigravity-file-menu.reopen")
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let port: Int
    let launchOnStart: Bool

    private static let suppressEmptyPrefKey = "suppressEmptyContextMenu"
    private static let statusItemAutosaveName = "AntigravityFileMenuStatusItem"
    private static let statusItemAccessibilityLabel = "Antigravity File Menu"

    private var statusItem: NSStatusItem?
    private var statusMenuItem: NSMenuItem?
    private var suppressEmptyMenuItem: NSMenuItem?
    private var bridge: CDPBridge!
    private var currentStatus: BridgeStatus
    private var promptedRestartThisSession = false
    private var suppressEmptyContextMenu: Bool

    init(port: Int, launchOnStart: Bool) {
        self.port = port
        self.launchOnStart = launchOnStart
        if UserDefaults.standard.object(forKey: Self.suppressEmptyPrefKey) == nil {
            self.suppressEmptyContextMenu = true
        } else {
            self.suppressEmptyContextMenu = UserDefaults.standard.bool(forKey: Self.suppressEmptyPrefKey)
        }
        self.currentStatus = BridgeStatus(
            cdpReachable: false,
            attachedTargetCount: 0,
            antigravityRunning: AntigravityLauncher.isRunning(),
            port: port
        )
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusBar()

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleDistributedReopen),
            name: .antigravityFileMenuReopen,
            object: nil
        )

        bridge = CDPBridge(port: port, suppressEmptyMenu: suppressEmptyContextMenu)
        bridge.onStatusChange = { [weak self] status in
            guard let self else { return }
            self.currentStatus = status
            if status.cdpReachable {
                self.promptedRestartThisSession = false
            }
            self.updateStatusBarUI()
        }
        bridge.start()

        if launchOnStart {
            ensureAntigravityReady(allowPromptRestart: true)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        promptedRestartThisSession = false
        ensureAntigravityReady(allowPromptRestart: true)
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        DistributedNotificationCenter.default().removeObserver(self)
        bridge?.stop()
    }

    func menuWillOpen(_ menu: NSMenu) {
        updateStatusBarUI()
    }

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = Self.statusItemAutosaveName
        if let button = item.button {
            let image = MenuBarIcon.makeImage(state: .waiting)
            image.accessibilityDescription = Self.statusItemAccessibilityLabel
            button.image = image
            button.appearsDisabled = true
            button.toolTip = "Antigravity File Menu"
        }

        let menu = NSMenu()
        menu.delegate = self

        let statusLine = NSMenuItem(title: "状态：初始化中…", action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        self.statusMenuItem = statusLine

        menu.addItem(.separator())

        let launchItem = NSMenuItem(title: "启动 / 聚焦 Antigravity", action: #selector(handleLaunchOrFocus), keyEquivalent: "")
        launchItem.target = self
        menu.addItem(launchItem)

        let restartItem = NSMenuItem(title: "以调试模式重启 Antigravity", action: #selector(handleRestartWithCDP), keyEquivalent: "")
        restartItem.target = self
        menu.addItem(restartItem)

        menu.addItem(.separator())

        let suppressItem = NSMenuItem(
            title: "屏蔽空白区无效右键菜单",
            action: #selector(handleToggleSuppressEmpty),
            keyEquivalent: ""
        )
        suppressItem.target = self
        suppressItem.state = suppressEmptyContextMenu ? .on : .off
        menu.addItem(suppressItem)
        self.suppressEmptyMenuItem = suppressItem

        menu.addItem(.separator())

        let reinjectItem = NSMenuItem(title: "重新注入当前窗口", action: #selector(handleReinject), keyEquivalent: "")
        reinjectItem.target = self
        menu.addItem(reinjectItem)

        let openLogItem = NSMenuItem(title: "在 Finder 中查看日志", action: #selector(handleOpenLogs), keyEquivalent: "")
        openLogItem.target = self
        menu.addItem(openLogItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 AntigravityFileMenu", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
        updateStatusBarUI()
    }

    private func updateStatusBarUI() {
        let running = AntigravityLauncher.isRunning()
        let title: String
        let iconState: MenuBarIconState

        if currentStatus.cdpReachable && currentStatus.attachedTargetCount > 0 {
            title = "状态：已连接（\(currentStatus.attachedTargetCount) 个窗口，端口 \(port)）"
            iconState = .connected
        } else if currentStatus.cdpReachable {
            title = "状态：端口 \(port) 就绪，等待窗口…"
            iconState = .connected
        } else if running {
            title = "状态：Antigravity 运行中（未开端口 \(port)）"
            iconState = .warning
        } else {
            title = "状态：等待 Antigravity 启动（端口 \(port)）"
            iconState = .waiting
        }

        statusMenuItem?.title = title
        if let button = statusItem?.button {
            let image = MenuBarIcon.makeImage(state: iconState)
            image.accessibilityDescription = Self.statusItemAccessibilityLabel
            button.image = image
            button.appearsDisabled = (iconState == .waiting)
            button.toolTip = "Antigravity File Menu — \(title)"
        }
    }

    private func ensureAntigravityReady(allowPromptRestart: Bool) {
        if !AntigravityLauncher.isRunning() {
            AntigravityLauncher.launchWithDebugPort(port) { error in
                if let error {
                    self.showErrorAlert(title: "启动 Antigravity 失败", message: error.localizedDescription)
                }
            }
            return
        }

        bridge.checkReachable { [weak self] reachable in
            DispatchQueue.main.async {
                guard let self else { return }
                if reachable {
                    AntigravityLauncher.activateRunningApp()
                    self.bridge.reinjectAll()
                    return
                }

                self.updateStatusBarUI()
                if allowPromptRestart && !self.promptedRestartThisSession {
                    self.promptedRestartThisSession = true
                    self.promptRestartAntigravity()
                }
            }
        }
    }

    private func promptRestartAntigravity() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "需要以调试端口重启 Antigravity"
        alert.informativeText = "检测到 Antigravity 已在运行，但未启用本地调试端口 \(port)（例如直接通过原图标启动或自动更新后重启）。\n\n是否现在重启 Antigravity 以启用本机文件右键菜单？"
        alert.addButton(withTitle: "立即重启")
        alert.addButton(withTitle: "暂不重启")

        if alert.runModal() == .alertFirstButtonReturn {
            AntigravityLauncher.restartWithDebugPort(port) { error in
                if let error {
                    self.showErrorAlert(title: "重启 Antigravity 失败", message: error.localizedDescription)
                }
            }
        }
    }

    private func showErrorAlert(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    @objc private func handleDistributedReopen() {
        DispatchQueue.main.async {
            self.promptedRestartThisSession = false
            self.ensureAntigravityReady(allowPromptRestart: true)
        }
    }

    @objc private func handleLaunchOrFocus() {
        promptedRestartThisSession = false
        ensureAntigravityReady(allowPromptRestart: true)
    }

    @objc private func handleRestartWithCDP() {
        AntigravityLauncher.restartWithDebugPort(port) { error in
            if let error {
                self.showErrorAlert(title: "重启 Antigravity 失败", message: error.localizedDescription)
            }
        }
    }

    @objc private func handleToggleSuppressEmpty() {
        suppressEmptyContextMenu.toggle()
        UserDefaults.standard.set(suppressEmptyContextMenu, forKey: Self.suppressEmptyPrefKey)
        suppressEmptyMenuItem?.state = suppressEmptyContextMenu ? .on : .off
        bridge.setSuppressEmptyMenu(suppressEmptyContextMenu)
    }

    @objc private func handleReinject() {
        bridge.reinjectAll()
    }

    @objc private func handleOpenLogs() {
        AppLogger.log("User opened log directory")
        let logURL = AppLogger.logFileURL
        if FileManager.default.fileExists(atPath: logURL.path) {
            FileActions.perform(action: "reveal-in-finder", path: logURL.path, appPath: nil)
        } else {
            try? FileManager.default.createDirectory(at: AppLogger.logDirectoryURL, withIntermediateDirectories: true)
            FileActions.perform(action: "open-in-finder", path: AppLogger.logDirectoryURL.path, appPath: nil)
        }
    }

    @objc private func handleQuit() {
        NSApp.terminate(nil)
    }
}
