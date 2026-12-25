import AppKit
import SwiftUI

/// 应用生命周期管理：菜单栏图标、全局热键、浮动面板、键盘路由与设置窗口
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var panel: LauncherPanel?
    private var settingsWindow: NSWindow?
    private var keyMonitor: Any?
    private var indexRefreshTimer: Timer?
    private var isHidingPanel = false

    public let state = LauncherState()
    public let hotKeyManager = HotKeyManager()

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupStatusBar()
        setupPanel()
        setupHotKeys()
        setupKeyMonitor()

        // 定期轻量刷新索引，及时发现新安装的应用与 Skill
        indexRefreshTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            self?.state.refreshIndexesIfNeeded(maxAge: 240)
        }

        // 首次启动主动展示面板让用户立刻体验
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            self.showPanel(mode: .all)
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        indexRefreshTimer?.invalidate()
        indexRefreshTimer = nil
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        hotKeyManager.unregisterAll()
        state.shutdown()
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel(mode: .all)
        return true
    }

    private func setupStatusBar() {
        if let existing = statusItem {
            NSStatusBar.system.removeStatusItem(existing)
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "bolt.circle.fill", accessibilityDescription: "Velo")
            button.image?.isTemplate = true
        }

        let menu = NSMenu()
        menu.addItem(withTitle: "唤起 Velo (\(state.store.settings.mainHotKey.displayText))", action: #selector(menuShowMain), keyEquivalent: "")
        menu.addItem(withTitle: "打开 Skills 中心 (/)", action: #selector(menuShowSkills), keyEquivalent: "")
        menu.addItem(withTitle: "剪贴板历史 (\(state.store.settings.clipboardHotKey.displayText))", action: #selector(menuShowClipboard), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "重新索引应用与 Skills", action: #selector(menuRefresh), keyEquivalent: "r")
        menu.addItem(withTitle: "设置...", action: #selector(menuOpenSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 Velo", action: #selector(menuQuit), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }
        item.menu = menu
        statusItem = item
    }

    private func setupPanel() {
        let rootView = LauncherView(state: state)
        let launcherPanel = LauncherPanel(rootView: rootView)
        launcherPanel.onHideRequested = { [weak self] in
            self?.hidePanel()
        }
        state.onHidePanel = { [weak self] in
            self?.hidePanel()
        }
        state.onHidePanelForPaste = { [weak self] in
            self?.hidePanel(restorePrevious: true)
        }
        state.onOpenSettings = { [weak self] in
            self?.openSettings()
        }
        panel = launcherPanel
    }

    private func setupHotKeys() {
        hotKeyManager.onMainHotKey = { [weak self] in
            self?.togglePanel(mode: .all)
        }
        hotKeyManager.onClipboardHotKey = { [weak self] in
            self?.togglePanel(mode: .clipboard)
        }
        if let error = hotKeyManager.register(
            main: state.store.settings.mainHotKey,
            clipboard: state.store.settings.clipboardHotKey
        ) {
            // 注册失败不静默丢弃，启动后显式提示用户
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                ToastHUD.shared.show("全局热键注册失败：\(error)", duration: 4)
            }
        }
    }

    private func setupKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = self.panel, panel.isVisible, panel.isKeyWindow else {
                return event
            }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])

            // 输入法组词状态优先交给输入法处理
            if let input = panel.firstResponder as? NSTextInputClient, input.hasMarkedText() {
                return event
            }

            let editor = panel.firstResponder as? NSTextView
            let hasTextSelection = (editor?.selectedRange().length ?? 0) > 0
            let detailTextContext = editor != nil && editor?.isFieldEditor == false
            let menuOverlay = self.state.showActionMenu || self.state.pendingConfirmItem != nil
            let drawerOpen = self.state.showOutputDrawer && !menuOverlay

            // 输出抽屉打开时作为独立模式，避免误触发底层结果
            if drawerOpen {
                if event.keyCode == 53 {
                    self.state.handleEscape()
                    return nil
                }
                if flags == .command && event.keyCode == 43 { // ⌘,
                    self.openSettings()
                    return nil
                }
                if flags == .command && event.keyCode == 12 { // ⌘Q
                    NSApp.terminate(nil)
                    return nil
                }
                // 允许系统与文本编辑快捷键（⌘C/⌘A 等）透传
                return flags.contains(.command) ? event : nil
            }

            let searchFocused = self.state.searchFieldFocused
            let searchContext = menuOverlay || (searchFocused && !hasTextSelection && !detailTextContext)
            let enterContext = menuOverlay || (searchFocused && !detailTextContext)

            // 右侧参数框/详情获得焦点时：Esc 先回到搜索框，避免误清搜索或关面板
            if !searchContext && !menuOverlay {
                if event.keyCode == 53 {
                    if searchFocused {
                        self.state.handleEscape()
                    } else {
                        self.state.onFocusSearch?()
                    }
                    return nil
                }
                return event
            }

            if self.state.pendingConfirmItem != nil {
                switch event.keyCode {
                case 125, 126, 45, 35:
                    return nil
                default:
                    break
                }
            }

            switch event.keyCode {
            case 125: // ↓
                guard searchContext else { return event }
                self.state.moveSelection(delta: 1)
                return nil
            case 126: // ↑
                guard searchContext else { return event }
                self.state.moveSelection(delta: -1)
                return nil
            case 45 where flags == .control: // ⌃N
                guard searchContext else { return event }
                self.state.moveSelection(delta: 1)
                return nil
            case 35 where flags == .control: // ⌃P
                guard searchContext else { return event }
                self.state.moveSelection(delta: -1)
                return nil
            case 53: // Esc
                if !searchContext && !menuOverlay { return event }
                self.state.handleEscape()
                return nil
            case 36 where flags.isEmpty, 76 where flags.isEmpty: // ⏎
                guard enterContext else { return event }
                self.state.activateSelected(secondary: false)
                return nil
            case 36 where flags == .option: // ⌥⏎ 播放工作流结果读音
                if !menuOverlay && searchContext && self.state.playSelectedWorkflowPronunciation() {
                    return nil
                }
                return event
            case 36 where flags.contains(.command): // ⌘⏎
                guard enterContext else { return event }
                self.state.activateSelected(secondary: true)
                return nil
            case 48: // Tab
                if menuOverlay { return nil }
                guard searchContext else { return event }
                self.state.handleTab()
                return nil
            case 40 where flags == .command: // ⌘K
                guard searchContext || menuOverlay else { return event }
                if self.state.pendingConfirmItem == nil && !self.state.showOutputDrawer {
                    self.state.toggleActionMenu()
                }
                return nil
            case 43 where flags == .command: // ⌘,
                self.openSettings()
                return nil
            case 51 where flags == .command: // ⌘⌫ 删除剪贴板条目
                if !menuOverlay && searchContext && self.state.deleteSelectedClipboardEntry() {
                    return nil
                }
                return event
            case 35 where flags == .command: // ⌘P 置顶/取消置顶剪贴板条目
                if !menuOverlay && searchContext && self.state.togglePinSelectedClipboardEntry() {
                    return nil
                }
                return event
            case 8 where flags == .command: // ⌘C 复制工作流翻译等结果
                if !menuOverlay && searchContext && self.state.copySelectedWorkflowResult() {
                    return nil
                }
                return event
            default:
                break
            }

            // 浮层打开时吞掉其余按键，避免输入穿透改变底层 query 与结果
            if menuOverlay {
                return nil
            }
            if !searchContext {
                return event
            }

            // ⌘1 ~ ⌘9 直达前 9 条结果
            if flags == .command, let chars = event.charactersIgnoringModifiers,
               let num = Int(chars), num >= 1, num <= 9 {
                let idx = num - 1
                if idx < self.state.results.count {
                    self.state.activateItemAt(idx, secondary: false)
                    return nil
                }
            }

            return event
        }
    }

    public func togglePanel(mode: SearchMode) {
        if let panel, panel.isVisible && state.forcedMode == mode {
            hidePanel()
        } else {
            showPanel(mode: mode)
        }
    }

    public func showPanel(mode: SearchMode = .all) {
        guard let panel else { return }
        let frontmost = NSWorkspace.shared.frontmostApplication
        if let frontmost, frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            state.pasteTargetApplication = frontmost
        }
        state.refreshIndexesIfNeeded()
        state.prepareForShow(mode: mode)
        panel.syncContentSize(showRightPane: state.store.settings.showPreviewPane || state.showOutputDrawer)
        panel.positionOnActiveScreen()
        NSApp.unhide(nil)
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        state.onFocusSearch?()
    }

    public func hidePanel() {
        hidePanel(restorePrevious: false)
    }

    private func hidePanel(restorePrevious: Bool) {
        // 防止 orderOut 触发 resignKey 重入
        guard !isHidingPanel else { return }
        isHidingPanel = true
        defer { isHidingPanel = false }
        state.prepareForHide()
        panel?.orderOut(nil)
        if let window = settingsWindow, window.isVisible {
            // 设置窗口仍打开时保持应用活跃
        } else {
            NSApp.hide(nil)
        }
        if restorePrevious,
           let target = state.pasteTargetApplication,
           !target.isTerminated,
           target.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                _ = target.activate(options: [.activateAllWindows])
            }
        }
    }

    public func openSettings() {
        hidePanel()
        if let window = settingsWindow {
            NSApp.unhide(nil)
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }
        let view = SettingsView(state: state) { [weak self] in
            guard let self else { return nil }
            let error = self.hotKeyManager.register(
                main: self.state.store.settings.mainHotKey,
                clipboard: self.state.store.settings.clipboardHotKey
            )
            self.setupStatusBar()
            return error
        }
        let host = NSHostingView(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 470),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Velo 设置"
        window.contentView = host
        window.center()
        window.isReleasedWhenClosed = false
        settingsWindow = window
        NSApp.unhide(nil)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func menuShowMain() { showPanel(mode: .all) }
    @objc private func menuShowSkills() { showPanel(mode: .skills) }
    @objc private func menuShowClipboard() { showPanel(mode: .clipboard) }
    @objc private func menuRefresh() { state.refreshIndexes() }
    @objc private func menuOpenSettings() { openSettings() }
    @objc private func menuQuit() { NSApp.terminate(nil) }
}
