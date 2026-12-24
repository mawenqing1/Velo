import Foundation

/// 独立执行 Script Filter 的轻量执行器，避免与用户 Skill/终端任务互相取消
public final class ScriptFilterRunner {
    private var process: Process?
    private var runID = UUID()
    private let lock = NSLock()

    public init() {}

    public func cancel() {
        lock.lock()
        let proc = process
        process = nil
        runID = UUID()
        lock.unlock()
        if let proc, proc.isRunning {
            let pid = proc.processIdentifier
            DispatchQueue.global(qos: .utility).async {
                SkillRunner.terminateProcessTree(pid: pid)
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.8) {
                    if kill(pid, 0) == 0 {
                        kill(pid, SIGKILL)
                    }
                }
            }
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

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        let stdoutBox = LockedTextBuffer()
        let stderrBox = LockedTextBuffer()
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if !data.isEmpty { stdoutBox.append(data) }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if !data.isEmpty { stderrBox.append(data) }
        }

        lock.lock()
        process = proc
        lock.unlock()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try proc.run()
            } catch {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                DispatchQueue.main.async {
                    guard let self, self.isCurrent(id) else { return }
                    self.clearCurrent(id)
                    completion(-1, "", error.localizedDescription)
                }
                return
            }

            let timeoutItem = DispatchWorkItem {
                guard proc.isRunning else { return }
                let pid = proc.processIdentifier
                SkillRunner.terminateProcessTree(pid: pid)
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
                    if proc.isRunning {
                        kill(pid, SIGKILL)
                    }
                }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: timeoutItem)
            proc.waitUntilExit()
            timeoutItem.cancel()

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.05) {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                let status = proc.terminationStatus
                let stdout = stdoutBox.text()
                let stderr = stderrBox.text()
                DispatchQueue.main.async {
                    guard let self, self.isCurrent(id) else { return }
                    self.clearCurrent(id)
                    completion(status, stdout, stderr)
                }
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
        }
        lock.unlock()
    }
}

private final class LockedTextBuffer {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        if data.count > 2_000_000 {
            data = Data(data.suffix(2_000_000))
        }
        lock.unlock()
    }

    func text() -> String {
        lock.lock()
        let snapshot = data
        lock.unlock()
        return String(decoding: snapshot, as: UTF8.self)
    }
}
