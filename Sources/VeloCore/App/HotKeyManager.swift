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
    private var lastModifierDownAt: Date?
    private var lastModifierUpAt: Date?
    private var modifierIsDown = false
    private var keyPressedDuringModifier = false

    private static var sharedCallbackTarget: HotKeyManager?

    public init() {
        HotKeyManager.sharedCallbackTarget = self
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
            installDoubleTapMonitors()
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
        for monitor in [globalFlagsMonitor, localFlagsMonitor, globalKeyMonitor, localKeyMonitor] {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
        globalFlagsMonitor = nil
        localFlagsMonitor = nil
        globalKeyMonitor = nil
        localKeyMonitor = nil
        lastModifierDownAt = nil
        lastModifierUpAt = nil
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
            } else if !isOnlyTargetDown && !isAllUp {
                // 按下了其他修饰键，取消双击判定
                self.modifierIsDown = false
                self.lastModifierUpAt = nil
                self.keyPressedDuringModifier = true
            } else if isAllUp && self.modifierIsDown {
                self.modifierIsDown = false
                let heldShort = now.timeIntervalSince(self.lastModifierDownAt ?? .distantPast) < 0.35
                if !self.keyPressedDuringModifier && heldShort {
                    if let prevUp = self.lastModifierUpAt, now.timeIntervalSince(prevUp) < 0.42 {
                        self.lastModifierUpAt = nil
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

        let handleKey: (NSEvent) -> Void = { [weak self] _ in
            self?.keyPressedDuringModifier = true
            self?.lastModifierUpAt = nil
        }

        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handleFlags)
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            handleFlags(event)
            return event
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: handleKey)
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleKey(event)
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
        let callback: EventHandlerUPP = { _, event, _ in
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
            if status == noErr, let target = HotKeyManager.sharedCallbackTarget {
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
        InstallEventHandler(GetApplicationEventTarget(), callback, 1, &eventType, nil, &eventHandlerRef)
    }

    private func fourCharCode(_ string: String) -> OSType {
        var result: OSType = 0
        for byte in string.utf8.prefix(4) {
            result = (result << 8) + OSType(byte)
        }
        return result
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
        case 36: return "↩"
        case 53: return "Esc"
        case 48: return "Tab"
        case 51: return "⌫"
        default:
            return characters?.uppercased() ?? ""
        }
    }
}
