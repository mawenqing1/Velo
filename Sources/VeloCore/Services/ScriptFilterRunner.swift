import Foundation

/// 独立执行 Script Filter 的轻量执行器，避免与用户 Skill/终端任务互相取消
public final class ScriptFilterRunner {
    private var process: Process?
    private var runID = UUID()
    private var cancelWorkItems: [DispatchWorkItem] = []
    private let lock = NSLock()

    public init() {}

    public func cancel() {
        lock.lock()
        let proc = process
        process = nil
        runID = UUID()
        let items = cancelWorkItems
        cancelWorkItems.removeAll()
        lock.unlock()
        items.forEach { $0.cancel() }
        if let proc {
            terminateSafely(proc)
        }
    }

    public func run(
        command: String,
        shell: String = "/bin/zsh",
        positionalArgs: [String] = [],
        environment: [String: String] = [:],
        workingDirectory: String? = nil,
        timeout: TimeInterval = 20,
        completion: @escaping (_ exitCode: Int32, _ stdout: String, _ stderr: String) -> Void
    ) {
        cancel()
        let id = UUID()
        lock.lock()
        runID = id
        lock.unlock()

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: shell)
        if positionalArgs.isEmpty {
            proc.arguments = ["-c", command]
        } else {
            proc.arguments = ["-c", command, "velo"] + positionalArgs
        }
        proc.standardInput = FileHandle.nullDevice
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
        for (key, value) in SkillRunner.sanitizeWorkflowEnvironment(environment) {
            env[key] = value
        }
        proc.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        let stdoutBox = LockedTextBuffer()
        let stderrBox = LockedTextBuffer()
        let eofGroup = DispatchGroup()

        eofGroup.enter()
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                eofGroup.leave()
            } else {
                stdoutBox.append(data)
            }
        }
        eofGroup.enter()
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                eofGroup.leave()
            } else {
                stderrBox.append(data)
            }
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                return
            }
            self.lock.lock()
            guard self.runID == id else {
                self.lock.unlock()
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                return
            }
            self.process = proc
            self.lock.unlock()

            do {
                try proc.run()
            } catch {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                DispatchQueue.main.async {
                    guard self.isCurrent(id) else { return }
                    self.clearCurrent(id)
                    completion(-1, "", error.localizedDescription)
                }
                return
            }

            let stateLock = NSLock()
            var hasExited = false
            let killItem = DispatchWorkItem {
                stateLock.lock()
                let alive = !hasExited && proc.isRunning
                stateLock.unlock()
                guard alive else { return }
                let pid = proc.processIdentifier
                SkillRunner.terminateProcessTree(pid: pid, signal: SIGKILL)
            }
            let timeoutItem = DispatchWorkItem {
                stateLock.lock()
                let alive = !hasExited && proc.isRunning
                stateLock.unlock()
                guard alive else { return }
                SkillRunner.terminateProcessTree(pid: proc.processIdentifier, signal: SIGTERM)
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.8, execute: killItem)
            }
            self.lock.lock()
            if self.runID == id {
                self.cancelWorkItems.append(contentsOf: [timeoutItem, killItem])
            }
            self.lock.unlock()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: timeoutItem)

            proc.waitUntilExit()
            stateLock.lock()
            hasExited = true
            stateLock.unlock()
            timeoutItem.cancel()
            killItem.cancel()

            // 等待双管道收到 EOF（最多兜底 0.5s 防止继承 FD 的子进程挂住）
            _ = eofGroup.wait(timeout: .now() + 0.5)
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil

            let status = proc.terminationStatus
            let stdout = stdoutBox.text()
            let stderr = stderrBox.text()
            DispatchQueue.main.async {
                guard self.isCurrent(id) else { return }
                self.clearCurrent(id)
                completion(status, stdout, stderr)
            }
        }
    }

    private func terminateSafely(_ proc: Process) {
        guard proc.isRunning else { return }
        let pid = proc.processIdentifier
        DispatchQueue.global(qos: .utility).async {
            SkillRunner.terminateProcessTree(pid: pid, signal: SIGTERM)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.8) {
                guard proc.isRunning else { return }
                SkillRunner.terminateProcessTree(pid: pid, signal: SIGKILL)
            }
        }
    }

    private func isCurrent(_ id: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return runID == id
    }

    private func clearCurrent(_ id: UUID) {
        lock.lock()
        if runID == id {
            process = nil
            cancelWorkItems.removeAll()
        }
        lock.unlock()
    }
}

private final class LockedTextBuffer {
    private let lock = NSLock()
    private var data = Data()
    private let maxBytes = 2_000_000
    private var truncated = false

    func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard !truncated else { return }
        let remaining = maxBytes - data.count
        if chunk.count <= remaining {
            data.append(chunk)
        } else {
            // 保留输出头部，避免截断破坏 JSON 起始结构
            data.append(chunk.prefix(max(0, remaining)))
            truncated = true
        }
    }

    func text() -> String {
        lock.lock()
        let snapshot = data
        lock.unlock()
        return String(decoding: snapshot, as: UTF8.self)
    }
}
