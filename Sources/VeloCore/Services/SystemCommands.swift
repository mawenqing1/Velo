import Foundation
import AppKit

/// 系统命令定义
public struct SystemCommandDef: Identifiable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let keywords: [String]
    public let symbolName: String
    public let requiresConfirm: Bool
}

/// 进程信息
public struct ProcessEntry: Identifiable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let name: String
    public let cpu: String
    public let memory: String
}

/// macOS 系统命令与进程管理
public enum SystemCommands {
    public static let all: [SystemCommandDef] = [
        SystemCommandDef(id: "lock", title: "锁定屏幕", subtitle: "立即锁定屏幕（⌃⌘Q / 休眠显示）", keywords: ["lock", "suoping", "锁屏", "锁定"], symbolName: "lock.fill", requiresConfirm: false),
        SystemCommandDef(id: "sleep", title: "进入睡眠", subtitle: "让 Mac 进入睡眠状态", keywords: ["sleep", "shuimian", "睡眠", "休眠"], symbolName: "moon.fill", requiresConfirm: false),
        SystemCommandDef(id: "darkmode", title: "切换深浅色模式", subtitle: "Toggle Dark / Light Mode", keywords: ["dark", "light", "theme", "appearance", "shense", "深色", "暗黑", "外观"], symbolName: "circle.lefthalf.filled", requiresConfirm: false),
        SystemCommandDef(id: "trash", title: "清空废纸篓", subtitle: "Empty Trash（不可恢复）", keywords: ["empty trash", "trash", "feizhilou", "清空", "废纸篓", "垃圾桶"], symbolName: "trash.fill", requiresConfirm: true),
        SystemCommandDef(id: "mute", title: "切换静音", subtitle: "Mute / Unmute System Audio", keywords: ["mute", "audio", "sound", "jingyin", "静音", "声音"], symbolName: "speaker.slash.fill", requiresConfirm: false),
        SystemCommandDef(id: "screenshot", title: "交互式截图", subtitle: "启动系统选区截图并复制到剪贴板", keywords: ["screenshot", "capture", "jietu", "截图", "截屏"], symbolName: "camera.viewfinder", requiresConfirm: false),
        SystemCommandDef(id: "hideall", title: "隐藏所有应用", subtitle: "只保留当前桌面视图", keywords: ["hide", "desktop", "yincang", "隐藏", "桌面"], symbolName: "eye.slash.fill", requiresConfirm: false),
        SystemCommandDef(id: "restart_finder", title: "重启访达 (Finder)", subtitle: "killall Finder", keywords: ["finder", "restart finder", "重启访达"], symbolName: "arrow.clockwise.circle", requiresConfirm: false),
        SystemCommandDef(id: "restart_dock", title: "重启程序坞 (Dock)", subtitle: "killall Dock", keywords: ["dock", "restart dock", "重启程序坞"], symbolName: "dock.rectangle", requiresConfirm: false),
        SystemCommandDef(id: "ip", title: "复制本机局域网 IP", subtitle: "获取并复制当前 IPv4 地址", keywords: ["ip", "network", "address", "网络", "局域网"], symbolName: "network", requiresConfirm: false),
        SystemCommandDef(id: "logout", title: "注销当前用户", subtitle: "Log Out（需要确认）", keywords: ["logout", "log out", "zhuxiao", "注销", "退出登录"], symbolName: "rectangle.portrait.and.arrow.right", requiresConfirm: true),
        SystemCommandDef(id: "restart", title: "重新启动", subtitle: "Restart Mac（需要确认）", keywords: ["restart", "reboot", "chongqi", "重启"], symbolName: "arrow.clockwise", requiresConfirm: true),
        SystemCommandDef(id: "shutdown", title: "关机", subtitle: "Shut Down Mac（需要确认）", keywords: ["shutdown", "poweroff", "guanji", "关机"], symbolName: "power", requiresConfirm: true),
        SystemCommandDef(id: "settings", title: "打开 Velo 设置", subtitle: "管理快捷键、Skills、主题与工作流", keywords: ["preferences", "settings", "config", "shezhi", "设置", "偏好"], symbolName: "slider.horizontal.3", requiresConfirm: false)
    ]

    public static func execute(commandId: String, onOpenSettings: () -> Void, onMessage: @escaping (String) -> Void) {
        switch commandId {
        case "lock":
            // 优先使用 CGEvent 触发系统 ⌃⌘Q 锁屏，未授辅助功能时退回熄屏命令
            if ClipboardManager.isAccessibilityTrusted {
                let src = CGEventSource(stateID: .hidSystemState)
                let down = CGEvent(keyboardEventSource: src, virtualKey: 12, keyDown: true)
                down?.flags = [.maskControl, .maskCommand]
                let up = CGEvent(keyboardEventSource: src, virtualKey: 12, keyDown: false)
                up?.flags = [.maskControl, .maskCommand]
                down?.post(tap: .cghidEventTap)
                up?.post(tap: .cghidEventTap)
            } else {
                runDirect("/usr/bin/pmset", arguments: ["displaysleepnow"]) { code in
                    if code != 0 {
                        onMessage("锁屏失败，请检查系统权限")
                    } else {
                        onMessage("已关闭显示器（授权辅助功能可触发立即锁屏）")
                    }
                }
            }
        case "sleep":
            runAppleScript("tell application \"System Events\" to sleep") { ok in
                if !ok { onMessage("进入睡眠失败，请检查自动化权限") }
            }
        case "darkmode":
            runAppleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode") { ok in
                onMessage(ok ? "已切换深浅色模式" : "切换深浅色模式失败，请检查自动化权限")
            }
        case "trash":
            runAppleScript("tell application \"Finder\" to empty the trash") { ok in
                onMessage(ok ? "已清空废纸篓" : "清空废纸篓失败，请检查自动化权限")
            }
        case "mute":
            runAppleScript("set volume output muted not (output muted of (get volume settings))") { ok in
                onMessage(ok ? "已切换静音状态" : "切换静音状态失败，请检查自动化权限")
            }
        case "screenshot":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                runDirect("/usr/sbin/screencapture", arguments: ["-i", "-c"])
            }
        case "hideall":
            runAppleScript("tell application \"System Events\" to set visible of every process whose visible is true and frontmost is false to false") { ok in
                if !ok { onMessage("隐藏应用失败，请检查自动化权限") }
            }
        case "restart_finder":
            runDirect("/usr/bin/killall", arguments: ["Finder"]) { code in
                onMessage(code == 0 ? "已重启 Finder" : "重启 Finder 失败")
            }
        case "restart_dock":
            runDirect("/usr/bin/killall", arguments: ["Dock"]) { code in
                onMessage(code == 0 ? "已重启 Dock" : "重启 Dock 失败")
            }
        case "ip":
            if let ip = localIPv4() {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(ip, forType: .string)
                onMessage("已复制局域网 IP：\(ip)")
            } else {
                onMessage("未获取到局域网 IPv4 地址")
            }
        case "logout":
            runAppleScript("tell application \"System Events\" to log out") { ok in
                if !ok { onMessage("注销失败，请检查自动化权限") }
            }
        case "restart":
            runAppleScript("tell application \"System Events\" to restart") { ok in
                if !ok { onMessage("重启失败，请检查自动化权限") }
            }
        case "shutdown":
            runAppleScript("tell application \"System Events\" to shut down") { ok in
                if !ok { onMessage("关机失败，请检查自动化权限") }
            }
        case "settings":
            onOpenSettings()
        default:
            break
        }
    }

    public static func listProcesses(filter: String) -> [ProcessEntry] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-ax", "-o", "pid=,%cpu=,%mem=,comm="]
        proc.standardInput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        proc.standardOutput = pipe

        do {
            try proc.run()
        } catch {
            return []
        }

        let timeoutItem = DispatchWorkItem {
            if proc.isRunning { proc.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2, execute: timeoutItem)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        timeoutItem.cancel()

        let output = String(decoding: data, as: UTF8.self)
        let q = filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let currentPID = ProcessInfo.processInfo.processIdentifier
        var entries: [ProcessEntry] = []
        for line in output.split(separator: "\n") {
            let parts = line.trimmingCharacters(in: .whitespaces).split(maxSplits: 3, whereSeparator: { $0.isWhitespace })
            guard parts.count == 4, let pid = Int32(parts[0]), pid > 1, pid != currentPID else { continue }
            let path = String(parts[3])
            let name = (path as NSString).lastPathComponent
            if !q.isEmpty && !name.lowercased().contains(q) && !path.lowercased().contains(q) {
                continue
            }
            entries.append(ProcessEntry(pid: pid, name: name, cpu: String(parts[1]), memory: String(parts[2])))
        }
        return entries.sorted { (Double($0.cpu) ?? 0) > (Double($1.cpu) ?? 0) }.prefix(20).map { $0 }
    }

    public static func killProcess(pid: Int32, expectedName: String? = nil) -> Bool {
        guard pid > 1, pid != ProcessInfo.processInfo.processIdentifier else { return false }
        if let expectedName, !expectedName.isEmpty {
            guard let actualName = processName(for: pid),
                  actualName == expectedName else {
                return false
            }
        }
        return kill(pid, SIGTERM) == 0
    }

    private static func processName(for pid: Int32) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-p", "\(pid)", "-o", "comm="]
        proc.standardInput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        proc.standardOutput = pipe
        do {
            try proc.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        return (raw as NSString).lastPathComponent
    }

    public static func localIPv4() -> String? {
        var best: (priority: Int, ip: String)?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let iface = current.pointee
            guard let addr = iface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else {
                ptr = iface.ifa_next
                continue
            }
            let name = String(cString: iface.ifa_name)
            let priority: Int
            if name == "en0" {
                priority = 0
            } else if name == "en1" {
                priority = 1
            } else if name.hasPrefix("en") {
                priority = 2
            } else if name == "lo0" || name.hasPrefix("utun") || name.hasPrefix("awdl") || name.hasPrefix("llw") || name.hasPrefix("bridge") {
                priority = 100
            } else {
                priority = 50
            }
            if priority < 100 {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                               &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: hostname)
                    if ip != "127.0.0.1", best == nil || priority < best!.priority {
                        best = (priority, ip)
                    }
                }
            }
            ptr = iface.ifa_next
        }
        return best?.ip
    }

    private static let scriptQueue = DispatchQueue(label: "com.velo.applescript", qos: .userInitiated)

    private static func runAppleScript(_ script: String, completion: ((Bool) -> Void)? = nil) {
        scriptQueue.async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", script]
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            let timeoutItem = DispatchWorkItem {
                if proc.isRunning { proc.terminate() }
            }
            let ok: Bool
            do {
                try proc.run()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 15, execute: timeoutItem)
                proc.waitUntilExit()
                timeoutItem.cancel()
                ok = proc.terminationStatus == 0
            } catch {
                timeoutItem.cancel()
                ok = false
            }
            DispatchQueue.main.async {
                completion?(ok)
            }
        }
    }

    private static func runDirect(_ executablePath: String, arguments: [String], completion: ((Int32) -> Void)? = nil) {
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: executablePath)
            proc.arguments = arguments
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            let code: Int32
            do {
                try proc.run()
                proc.waitUntilExit()
                code = proc.terminationStatus
            } catch {
                code = -1
            }
            if let completion {
                DispatchQueue.main.async {
                    completion(code)
                }
            }
        }
    }
}
