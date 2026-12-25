import Foundation
import Carbon
import AppKit

/// 全局热键管理器（支持 Carbon 组合键与双击 ⌘/⌥/⌃/⇧ 修饰键）
public final class HotKeyManager {
    public var onMainHotKey: (() -> Void)?
    public var onClipboardHotKey: (() -> Void)?

    private var mainHotKeyRef: EventHotKeyRef?
    private var clipHotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    // 双击修饰键状态监控
    private var mainConfig: HotKeyConfig = .defaultMain
    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var lastModifierDownAt: Date?
    private var lastModifierUpAt: Date?
    private var lastModifierKeyCode: UInt16?
    private var modifierIsDown = false
    private var keyPressedDuringModifier = false

    public init() {
        installHandler()
    }

    deinit {
        unregisterAll()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }

    @discardableResult
    public func register(main: HotKeyConfig, clipboard: HotKeyConfig) -> String? {
        unregisterAll()
        mainConfig = main
        var errorMessage: String?

        if main.isDoubleTapModifier {
            if !ClipboardManager.isAccessibilityTrusted {
                // 无辅助功能权限时收不到按键事件，双击 ⌘ 会误触发，直接拒绝注册
                errorMessage = "双击 ⌘ 需要辅助功能权限，请先在系统设置中授权 Velo"
            } else {
                installDoubleTapMonitors()
            }
        } else {
            let mainID = EventHotKeyID(signature: fourCharCode("VELO"), id: 1)
            let status = RegisterEventHotKey(main.keyCode, main.modifiers, mainID, GetApplicationEventTarget(), 0, &mainHotKeyRef)
            if status != noErr {
                errorMessage = "主面板快捷键注册失败，可能已被系统或其他应用占用"
            }
        }

        if clipboard.isDoubleTapModifier {
            if errorMessage == nil {
                errorMessage = "剪贴板快捷键不支持双击修饰键，请改用组合键"
            }
        } else {
            let clipID = EventHotKeyID(signature: fourCharCode("VELO"), id: 2)
            let status = RegisterEventHotKey(clipboard.keyCode, clipboard.modifiers, clipID, GetApplicationEventTarget(), 0, &clipHotKeyRef)
            if status != noErr, errorMessage == nil {
                errorMessage = "剪贴板快捷键注册失败，可能已被系统或其他应用占用"
            }
        }
        return errorMessage
    }

    public func unregisterAll() {
        if let ref = mainHotKeyRef {
            UnregisterEventHotKey(ref)
            mainHotKeyRef = nil
        }
        if let ref = clipHotKeyRef {
            UnregisterEventHotKey(ref)
            clipHotKeyRef = nil
        }
        for monitor in [globalFlagsMonitor, localFlagsMonitor, globalKeyMonitor, localKeyMonitor, globalMouseMonitor, localMouseMonitor] {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
        globalFlagsMonitor = nil
        localFlagsMonitor = nil
        globalKeyMonitor = nil
        localKeyMonitor = nil
        globalMouseMonitor = nil
        localMouseMonitor = nil
        lastModifierDownAt = nil
        lastModifierUpAt = nil
        lastModifierKeyCode = nil
        modifierIsDown = false
        keyPressedDuringModifier = false
    }

    private func installDoubleTapMonitors() {
        let targetFlag = targetModifierFlag(for: mainConfig.modifiers)

        let handleFlags: (NSEvent) -> Void = { [weak self] event in
            guard let self else { return }
            let relevant = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let isOnlyTargetDown = relevant == targetFlag
            let isAllUp = relevant.isEmpty
            let now = Date()

            if isOnlyTargetDown && !self.modifierIsDown {
                self.modifierIsDown = true
                self.keyPressedDuringModifier = false
                self.lastModifierDownAt = now
                // 要求左右同一侧修饰键完成双击
                if let prevKey = self.lastModifierKeyCode, prevKey != event.keyCode {
                    self.lastModifierUpAt = nil
                }
                self.lastModifierKeyCode = event.keyCode
            } else if !isOnlyTargetDown && !isAllUp {
                self.modifierIsDown = false
                self.lastModifierUpAt = nil
                self.keyPressedDuringModifier = true
            } else if isAllUp && self.modifierIsDown {
                self.modifierIsDown = false
                let heldShort = now.timeIntervalSince(self.lastModifierDownAt ?? .distantPast) < 0.35
                if !self.keyPressedDuringModifier && heldShort {
                    if let prevUp = self.lastModifierUpAt, now.timeIntervalSince(prevUp) < 0.42 {
                        self.lastModifierUpAt = nil
                        self.lastModifierKeyCode = nil
                        DispatchQueue.main.async {
                            self.onMainHotKey?()
                        }
                    } else {
                        self.lastModifierUpAt = now
                    }
                } else {
                    self.lastModifierUpAt = nil
                }
            }
        }

        let interrupt: (NSEvent) -> Void = { [weak self] _ in
            self?.keyPressedDuringModifier = true
            self?.lastModifierUpAt = nil
        }

        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handleFlags)
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            handleFlags(event)
            return event
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: interrupt)
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            interrupt(event)
            return event
        }
        // 拦截 ⌘+点击/滚轮，避免浏览器连续开新标签页误触发双击 ⌘
        let mouseMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseMask, handler: interrupt)
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseMask) { event in
            interrupt(event)
            return event
        }
    }

    private func targetModifierFlag(for carbonMods: UInt32) -> NSEvent.ModifierFlags {
        if (carbonMods & UInt32(cmdKey)) != 0 { return .command }
        if (carbonMods & UInt32(optionKey)) != 0 { return .option }
        if (carbonMods & UInt32(controlKey)) != 0 { return .control }
        if (carbonMods & UInt32(shiftKey)) != 0 { return .shift }
        return .command
    }

    private func installHandler() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, userData in
            guard let userData else { return noErr }
            let target = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            if status == noErr {
                DispatchQueue.main.async {
                    if hotKeyID.id == 1 {
                        target.onMainHotKey?()
                    } else if hotKeyID.id == 2 {
                        target.onClipboardHotKey?()
                    }
                }
            }
            return noErr
        }
        let userData = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), callback, 1, &eventType, userData, &eventHandlerRef)
    }

    private func fourCharCode(_ string: String) -> OSType {
        var result: OSType = 0
        for byte in string.utf8.prefix(4) {
            result = (result << 8) + OSType(byte)
        }
        return result
    }

    /// 常见危险系统快捷键，避免全局劫持
    public static func isReservedSystemHotKey(_ config: HotKeyConfig) -> Bool {
        guard !config.isDoubleTapModifier else { return false }
        let cmdOnly = config.modifiers == UInt32(cmdKey)
        if cmdOnly {
            let reservedKeys: Set<UInt32> = [8, 9, 7, 12, 13, 0, 6, 43, 4] // C, V, X, Q, W, A, Z, ,, H
            return reservedKeys.contains(config.keyCode)
        }
        return false
    }

    /// 将 NSEvent 转换为 HotKeyConfig（用于设置页录制快捷键）
    public static func hotKeyConfig(from event: NSEvent) -> HotKeyConfig? {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard !flags.isEmpty else { return nil }
        var carbonMods: UInt32 = 0
        var display = ""
        if flags.contains(.control) { carbonMods |= UInt32(controlKey); display += "⌃" }
        if flags.contains(.option) { carbonMods |= UInt32(optionKey); display += "⌥" }
        if flags.contains(.shift) { carbonMods |= UInt32(shiftKey); display += "⇧" }
        if flags.contains(.command) { carbonMods |= UInt32(cmdKey); display += "⌘" }

        let keyName = keyDisplayName(for: event.keyCode, characters: event.charactersIgnoringModifiers)
        guard !keyName.isEmpty else { return nil }
        return HotKeyConfig(keyCode: UInt32(event.keyCode), modifiers: carbonMods, displayText: display + keyName)
    }

    private static func keyDisplayName(for keyCode: UInt16, characters: String?) -> String {
        switch keyCode {
        case 49: return "Space"
        case 36, 76: return "↩"
        case 53: return "Esc"
        case 48: return "Tab"
        case 51: return "⌫"
        case 117: return "⌦"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        case 115: return "Home"
        case 119: return "End"
        case 116: return "PgUp"
        case 121: return "PgDn"
        case 122: return "F1"
        case 120: return "F2"
        case 99: return "F3"
        case 118: return "F4"
        case 96: return "F5"
        case 97: return "F6"
        case 98: return "F7"
        case 100: return "F8"
        case 101: return "F9"
        case 109: return "F10"
        case 103: return "F11"
        case 111: return "F12"
        default:
            guard let chars = characters, !chars.isEmpty,
                  let scalar = chars.unicodeScalars.first, scalar.value >= 0x20 && scalar.value < 0xF700 else {
                return ""
            }
            return chars.uppercased()
        }
    }
}
