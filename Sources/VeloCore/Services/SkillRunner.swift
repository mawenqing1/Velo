import Foundation

/// 异步流式执行 Skill 脚本、Shell 命令、Workflow 与本地 AI CLI
public final class SkillRunner: ObservableObject {
    @Published public private(set) var isRunning = false
    @Published public private(set) var output = ""
    @Published public private(set) var lastCommand = ""
    @Published public private(set) var lastExitCode: Int32?
    @Published public private(set) var durationMs: Int?
    @Published public private(set) var activeTitle = ""

    private var currentProcess: Process?
    private var startTime: Date?
    private let outputLock = NSLock()
    private let runLock = NSLock()
    private var buffer = ""
    private var pendingUTF8 = Data()
    private var ansiCarry = ""
    private var bufferRunID: UUID?
    private var publishScheduled = false
    private var activeRunID: UUID?

    public init() {}

    public func clear() {
        cancel()
        output = ""
        lastCommand = ""
        lastExitCode = nil
        durationMs = nil
        activeTitle = ""
    }

    public func cancel() {
        let proc = currentProcess
        currentProcess = nil
        setActiveRunID(nil)
        if let proc, proc.isRunning {
            let pid = proc.processIdentifier
            DispatchQueue.global(qos: .utility).async {
                Self.terminateProcessTree(pid: pid)
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.8) {
                    if kill(pid, 0) == 0 {
                        kill(pid, SIGKILL)
                    }
                }
            }
        }
        isRunning = false
    }

    /// 显示外部产生的错误输出（如 Script Filter 失败），不启动新进程
    public func showExternalOutput(title: String, command: String, output: String, exitCode: Int32? = nil) {
        cancel()
        activeTitle = title
        lastCommand = command
        self.output = output
        lastExitCode = exitCode
        durationMs = 0
        isRunning = false
    }

    /// 执行 Skill 脚本
    public func runScript(
        skill: SkillInfo,
        script: SkillScript,
        arguments: String,
        onComplete: ((SkillRunRecord) -> Void)? = nil
    ) {
        let escapedPath = shellEscape(script.path)
        let prefix = script.runtime.isEmpty ? "" : "\(script.runtime) "
        let tokens = Self.shellSplit(arguments)
        let command = "\(prefix)\(escapedPath) \"$@\""
        executeShell(
            title: "\(skill.name) · \(script.name)",
            command: command,
            shell: "/bin/zsh",
            positionalArgs: tokens,
            workingDirectory: skill.directoryPath,
            recordSkillName: skill.name,
            onComplete: onComplete
        )
    }

    /// 通过本地 AI CLI 调用 Skill
    public func runWithAICLI(
        skill: SkillInfo,
        cli: DetectedAICLI?,
        customTemplate: String,
        userArgs: String,
        onComplete: ((SkillRunRecord) -> Void)? = nil
    ) {
        let prompt = Self.buildSkillPrompt(skill: skill, userArgs: userArgs)
        let template: String
        let binPath: String
        if !customTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            template = customTemplate
            binPath = cli?.command ?? ""
            if binPath.isEmpty && template.contains("{bin}") {
                cancel()
                activeTitle = "\(skill.name) · 自定义 AI CLI"
                lastCommand = ""
                lastExitCode = 1
                durationMs = nil
                output = "自定义模板包含 {bin}，但未检测到可用的 AI CLI，请先选择默认 AI CLI 或去掉 {bin} 占位符。"
                return
            }
        } else if let cli {
            template = cli.argumentTemplate
            binPath = cli.command
        } else {
            cancel()
            activeTitle = "\(skill.name) · 未检测到 AI CLI"
            lastCommand = ""
            lastExitCode = 1
            durationMs = nil
            output = "未检测到可用的 AI CLI。请在设置中配置自定义 AI CLI 模板，或点击「复制 Prompt」直接粘贴到对话工具。"
            return
        }

        let command = Self.renderCommandTemplate(template, values: [
            "bin": binPath,
            "skill": skill.name,
            "skill_path": skill.path,
            "args": userArgs,
            "prompt": prompt
        ])

        executeShell(
            title: "\(skill.name) · \(cli?.name ?? "自定义 AI CLI")",
            command: command,
            workingDirectory: skill.directoryPath,
            recordSkillName: skill.name,
            onComplete: onComplete
        )
    }

    /// 直接执行任意 Shell 命令或 Workflow 脚本
    public func executeShell(
        title: String,
        command: String,
        shell: String = "/bin/zsh",
        positionalArgs: [String] = [],
        environment: [String: String] = [:],
        workingDirectory: String? = nil,
        recordSkillName: String? = nil,
        onComplete: ((SkillRunRecord) -> Void)? = nil,
        onFinish: ((_ exitCode: Int32, _ finalOutput: String) -> Void)? = nil
    ) {
        cancel()
        let runID = UUID()
        setActiveRunID(runID)
        activeTitle = title
        lastCommand = command
        output = ""
        lastExitCode = nil
        durationMs = nil
        isRunning = true
        startTime = Date()
        resetOutputBuffer(runID: runID)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: shell)
        let isPosixShell = shell.hasSuffix("zsh") || shell.hasSuffix("bash")
        let flag = isPosixShell ? "-lc" : "-c"
        if positionalArgs.isEmpty {
            proc.arguments = [flag, command]
        } else {
            proc.arguments = [flag, command, "velo"] + positionalArgs
        }
        if let workingDirectory, FileManager.default.fileExists(atPath: workingDirectory) {
            proc.currentDirectoryURL = URL(fileURLWithPath: workingDirectory)
        } else {
            proc.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
        }

        var env = ProcessInfo.processInfo.environment
        let extraPaths = [
            "\(NSHomeDirectory())/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
        let existingPath = env["PATH"] ?? ""
        env["PATH"] = (extraPaths + existingPath.split(separator: ":").map(String.init))
            .reduce(into: [String]()) { acc, item in
                if !acc.contains(item) { acc.append(item) }
            }
            .joined(separator: ":")
        env["PYTHONUNBUFFERED"] = "1"
        env["TERM"] = "dumb"
        for (key, value) in environment {
            env[key] = value
        }
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        currentProcess = proc

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.appendData(data, runID: runID)
        }

        proc.terminationHandler = { [weak self] finished in
            guard let self else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                pipe.fileHandleForReading.readabilityHandler = nil
                guard self.isCurrentRun(runID) else { return }
                let finalOut = self.flushBufferedOutput(runID: runID)
                let elapsed = Int((Date().timeIntervalSince(self.startTime ?? Date())) * 1000)
                self.setActiveRunID(nil)
                self.isRunning = false
                self.lastExitCode = finished.terminationStatus
                self.durationMs = elapsed
                self.currentProcess = nil
                self.output = finalOut

                if let skillName = recordSkillName {
                    let record = SkillRunRecord(
                        skillName: skillName,
                        command: command,
                        outputPreview: String(finalOut.prefix(500)),
                        exitCode: finished.terminationStatus,
                        durationMs: elapsed
                    )
                    onComplete?(record)
                }
                onFinish?(finished.terminationStatus, finalOut)
            }
        }

        do {
            try proc.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            guard isCurrentRun(runID) else { return }
            setActiveRunID(nil)
            isRunning = false
            lastExitCode = -1
            output = "启动失败：\(error.localizedDescription)"
            currentProcess = nil
            onFinish?(-1, output)
        }
    }

    // MARK: - 输出缓冲与流式解析

    private func resetOutputBuffer(runID: UUID) {
        outputLock.lock()
        buffer = ""
        pendingUTF8 = Data()
        ansiCarry = ""
        bufferRunID = runID
        publishScheduled = false
        outputLock.unlock()
    }

    private func appendData(_ data: Data, runID: UUID) {
        outputLock.lock()
        guard bufferRunID == runID else {
            outputLock.unlock()
            return
        }
        pendingUTF8.append(data)
        let (decoded, leftover) = Self.decodeUTF8Prefix(pendingUTF8)
        pendingUTF8 = leftover
        let clean = Self.stripANSIWithCarry(decoded, carry: &ansiCarry)
        guard !clean.isEmpty else {
            outputLock.unlock()
            return
        }
        buffer += clean
        if buffer.count > 120_000 {
            buffer = String(buffer.suffix(120_000))
        }
        let shouldSchedule = !publishScheduled
        if shouldSchedule {
            publishScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.outputLock.lock()
                self.publishScheduled = false
                let current = self.buffer
                self.outputLock.unlock()
                guard self.isCurrentRun(runID) else { return }
                self.output = current
            }
        }
        outputLock.unlock()
    }

    private func flushBufferedOutput(runID: UUID) -> String {
        outputLock.lock()
        guard bufferRunID == runID else {
            let current = buffer
            outputLock.unlock()
            return current
        }
        var tail = ""
        if !pendingUTF8.isEmpty {
            tail += String(decoding: pendingUTF8, as: UTF8.self)
            pendingUTF8 = Data()
        }
        if !ansiCarry.isEmpty {
            tail += ansiCarry
            ansiCarry = ""
        }
        if !tail.isEmpty {
            buffer += Self.stripANSI(tail)
            if buffer.count > 120_000 {
                buffer = String(buffer.suffix(120_000))
            }
        }
        let final = buffer
        bufferRunID = nil
        outputLock.unlock()
        return final
    }

    private static func decodeUTF8Prefix(_ data: Data) -> (String, Data) {
        if data.isEmpty { return ("", Data()) }
        if let text = String(data: data, encoding: .utf8) {
            return (text, Data())
        }
        var end = data.count
        var dropped = 0
        while end > 0 && dropped < 4 {
            if let text = String(data: data.prefix(end), encoding: .utf8) {
                return (text, Data(data.suffix(data.count - end)))
            }
            end -= 1
            dropped += 1
        }
        let cut = max(0, data.count - 3)
        let text = String(decoding: data.prefix(cut), as: UTF8.self)
        return (text, Data(data.suffix(data.count - cut)))
    }

    private static func stripANSIWithCarry(_ text: String, carry: inout String) -> String {
        let combined = carry + text
        carry = ""
        guard !combined.isEmpty else { return "" }
        guard let escIndex = combined.lastIndex(of: "\u{1B}") else {
            return stripANSI(combined)
        }
        let tail = String(combined[escIndex...])
        let prefix = String(combined[..<escIndex])
        if !isCompleteEscape(tail) && tail.count < 64 {
            carry = tail
            return stripANSI(prefix)
        }
        return stripANSI(combined)
    }

    private static func isCompleteEscape(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        guard scalars.first?.value == 0x1B else { return true }
        guard scalars.count >= 2 else { return false }
        let second = scalars[1].value
        if second == 0x5B {
            guard scalars.count >= 3 else { return false }
            return scalars.dropFirst(2).contains { $0.value >= 0x40 && $0.value <= 0x7E }
        }
        if second == 0x5D {
            if scalars.contains(where: { $0.value == 0x07 }) { return true }
            for i in 2..<scalars.count where scalars[i].value == 0x1B && i + 1 < scalars.count && scalars[i + 1].value == 0x5C {
                return true
            }
            return false
        }
        return true
    }

    private func setActiveRunID(_ id: UUID?) {
        runLock.lock()
        activeRunID = id
        runLock.unlock()
    }

    private func isCurrentRun(_ id: UUID) -> Bool {
        runLock.lock()
        defer { runLock.unlock() }
        return activeRunID == id
    }

    static func terminateProcessTree(pid: Int32, signal: Int32 = SIGTERM) {
        let pgrep = Process()
        pgrep.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        pgrep.arguments = ["-P", "\(pid)"]
        let pipe = Pipe()
        pgrep.standardOutput = pipe
        pgrep.standardError = Pipe()
        if (try? pgrep.run()) != nil {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            pgrep.waitUntilExit()
            if let text = String(data: data, encoding: .utf8) {
                for line in text.split(separator: "\n") {
                    if let child = Int32(line.trimmingCharacters(in: .whitespaces)) {
                        terminateProcessTree(pid: child, signal: signal)
                    }
                }
            }
        }
        kill(pid, signal)
    }

    /// 移除终端 ANSI 控制序列，避免在纯文本输出抽屉中显示乱码
    public static func stripANSI(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { $0.value == 0x1B }) else { return text }
        let scalars = Array(text.unicodeScalars)
        var result = String.UnicodeScalarView()
        result.reserveCapacity(scalars.count)
        var i = 0
        while i < scalars.count {
            let scalar = scalars[i]
            if scalar.value == 0x1B {
                if i + 1 < scalars.count, scalars[i + 1] == "[" {
                    i += 2
                    while i < scalars.count {
                        let v = scalars[i].value
                        i += 1
                        if v >= 0x40 && v <= 0x7E { break }
                    }
                    continue
                } else if i + 1 < scalars.count, scalars[i + 1] == "]" {
                    i += 2
                    while i < scalars.count {
                        if scalars[i].value == 0x07 {
                            i += 1
                            break
                        }
                        if scalars[i].value == 0x1B, i + 1 < scalars.count, scalars[i + 1] == "\\" {
                            i += 2
                            break
                        }
                        i += 1
                    }
                    continue
                } else {
                    i += 1
                    continue
                }
            }
            result.append(scalar)
            i += 1
        }
        return String(result)
    }

    /// 单遍渲染 CLI 模板占位符并转义参数，避免二次替换与命令注入
    public static func renderCommandTemplate(_ template: String, values: [String: String]) -> String {
        var result = ""
        var index = template.startIndex
        while index < template.endIndex {
            let ch = template[index]
            if ch == "{" {
                let afterOpen = template.index(after: index)
                if let close = template[afterOpen...].firstIndex(of: "}") {
                    let key = String(template[afterOpen..<close])
                    if let value = values[key] {
                        if key == "args" && value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            // 空参数直接省略
                        } else {
                            result += shellEscape(value)
                        }
                        index = template.index(after: close)
                        continue
                    }
                }
            }
            result.append(ch)
            index = template.index(after: index)
        }
        return result
    }

    private enum QuoteMode { case none, single, double }

    /// 工作流命令里的 {query}/{arg} 按上下文安全替换
    public static func substituteWorkflowCommand(_ template: String, query: String, arg: String? = nil) -> String {
        let values = ["query": query, "arg": arg ?? query]
        var result = ""
        var mode: QuoteMode = .none
        var index = template.startIndex
        while index < template.endIndex {
            let ch = template[index]
            if ch == "{" {
                let afterOpen = template.index(after: index)
                if let close = template[afterOpen...].firstIndex(of: "}") {
                    let key = String(template[afterOpen..<close])
                    if let value = values[key] {
                        switch mode {
                        case .none:
                            result += shellEscape(value)
                        case .single:
                            result += value.replacingOccurrences(of: "'", with: "'\\''")
                        case .double:
                            result += escapeForDoubleQuotes(value)
                        }
                        index = template.index(after: close)
                        continue
                    }
                }
            }
            if ch == "\\" && mode != .single {
                result.append(ch)
                let next = template.index(after: index)
                if next < template.endIndex {
                    result.append(template[next])
                    index = template.index(after: next)
                } else {
                    index = next
                }
                continue
            }
            if ch == "'" {
                if mode == .none { mode = .single } else if mode == .single { mode = .none }
            } else if ch == "\"" {
                if mode == .none { mode = .double } else if mode == .double { mode = .none }
            }
            result.append(ch)
            index = template.index(after: index)
        }
        return result
    }

    private static func escapeForDoubleQuotes(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "$", with: "\\$")
            .replacingOccurrences(of: "`", with: "\\`")
    }

    /// 将用户输入的参数按 shell 规则拆分为独立 argv
    public static func shellSplit(_ input: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var hasToken = false
        var inSingle = false
        var inDouble = false
        var escaped = false

        for ch in input {
            if escaped {
                current.append(ch)
                hasToken = true
                escaped = false
                continue
            }
            if ch == "\\" && !inSingle {
                escaped = true
                hasToken = true
                continue
            }
            if ch == "'" && !inDouble {
                inSingle.toggle()
                hasToken = true
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
                hasToken = true
                continue
            }
            if ch.isWhitespace && !inSingle && !inDouble {
                if hasToken {
                    tokens.append(current)
                    current = ""
                    hasToken = false
                }
                continue
            }
            current.append(ch)
            hasToken = true
        }
        if hasToken {
            tokens.append(current)
        }
        return tokens
    }

    /// 生成可直接复制到对话/AI CLI 的完整 Skill Prompt
    public static func buildSkillPrompt(skill: SkillInfo, userArgs: String) -> String {
        let task = userArgs.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines: [String] = [
            "请使用技能 `\(skill.name)`（SKILL.md 路径：\(skill.path)）执行以下任务：",
            "执行前请先阅读该 SKILL.md，并严格遵循其中的说明与约束。",
            task.isEmpty ? "请先查看该技能的能力并在需要时引导我提供参数。" : "任务：\(task)"
        ]
        if !skill.scripts.isEmpty {
            let scriptNames = skill.scripts.map { $0.path }.joined(separator: ", ")
            lines.append("可用脚本：\(scriptNames)")
        }
        let body = skill.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty {
            lines.append("SKILL.md 内容摘要：\n\(String(body.prefix(2000)))")
        }
        return lines.joined(separator: "\n")
    }

    /// 转义为 POSIX 单引号字面量
    public static func shellEscape(_ raw: String) -> String {
        "'" + raw.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func shellEscape(_ raw: String) -> String {
        Self.shellEscape(raw)
    }
}
