import Foundation

/// 兼容 Alfred 5 workflow (.alfredworkflow / info.plist) 的解析与导入
public enum WorkflowImporter {
    private static let maxEntries = 5000
    private static let maxTotalBytes: Int64 = 100 * 1024 * 1024
    private static let maxScriptFileBytes = 512 * 1024
    private static let maxMetadataCache = 128

    /// 扫描本机 Alfred 5 默认偏好目录中的工作流
    public static func scanInstalledAlfredWorkflows() -> [WorkflowItem] {
        let base = "\(NSHomeDirectory())/Library/Application Support/Alfred/Alfred.alfredpreferences/workflows"
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(atPath: base) else { return [] }
        var items: [WorkflowItem] = []
        for folder in folders {
            let dir = (base as NSString).appendingPathComponent(folder)
            let plistPath = (dir as NSString).appendingPathComponent("info.plist")
            if fm.fileExists(atPath: plistPath) {
                items.append(contentsOf: parseInfoPlist(at: plistPath, workflowDir: dir))
            }
        }
        return items
    }

    /// 校验并导入 .alfredworkflow 压缩包（必须在后台线程调用以避免阻塞 UI）
    public static func importArchive(at archiveURL: URL) -> [WorkflowItem] {
        let fm = FileManager.default
        // 仅允许普通文件，拒绝目录或符号链接
        guard let attrs = try? fm.attributesOfItem(atPath: archiveURL.path),
              (attrs[.type] as? FileAttributeType) == .typeRegular else {
            return []
        }

        // 解压前先通过 unzip -Z -l 校验中央目录（防 Zip-Bomb / 路径穿越 / 符号链接）
        guard prevalidateArchive(at: archiveURL) else { return [] }

        let tempDir = fm.temporaryDirectory.appendingPathComponent("velo-wf-\(UUID().uuidString)")
        do {
            try fm.createDirectory(
                at: tempDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            return []
        }
        defer { try? fm.removeItem(at: tempDir) }

        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-qq", "-o", "--", archiveURL.path, "-d", tempDir.path]
        unzip.standardInput = FileHandle.nullDevice
        unzip.standardOutput = FileHandle.nullDevice
        unzip.standardError = FileHandle.nullDevice

        let timeoutItem = DispatchWorkItem {
            if unzip.isRunning { unzip.terminate() }
        }
        do {
            try unzip.run()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 20, execute: timeoutItem)
            unzip.waitUntilExit()
            timeoutItem.cancel()
        } catch {
            timeoutItem.cancel()
            return []
        }
        guard unzip.terminationStatus == 0 else { return [] }
        guard validateExtractedDirectory(tempDir) else { return [] }

        let plistPath = tempDir.appendingPathComponent("info.plist").path
        guard fm.fileExists(atPath: plistPath) else { return [] }

        let rootInfo = (try? Data(contentsOf: URL(fileURLWithPath: plistPath)))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
        let rawName: String
        if let bundleId = rootInfo?["bundleid"] as? String, !bundleId.isEmpty {
            rawName = bundleId
        } else {
            rawName = archiveURL.deletingPathExtension().lastPathComponent
        }
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        let sanitized = String(rawName.filter { allowed.contains($0) })
        let baseName = (sanitized.isEmpty || sanitized == "." || sanitized == "..") ? "workflow" : sanitized
        let directoryName = "\(baseName)-\(UUID().uuidString.prefix(8))"

        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let workflowsRoot = appSupport.appendingPathComponent("Velo/workflows", isDirectory: true)
        try? fm.createDirectory(at: workflowsRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let destRoot = workflowsRoot.appendingPathComponent(directoryName, isDirectory: true)
        do {
            try fm.copyItem(at: tempDir, to: destRoot)
        } catch {
            return []
        }

        return parseInfoPlist(at: destRoot.appendingPathComponent("info.plist").path, workflowDir: destRoot.path)
    }

    /// 异步导入 .alfredworkflow 压缩包，结果回主线程
    public static func importArchiveAsync(at archiveURL: URL, completion: @escaping ([WorkflowItem]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let items = importArchive(at: archiveURL)
            DispatchQueue.main.async {
                completion(items)
            }
        }
    }

    private static func prevalidateArchive(at archiveURL: URL) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        proc.arguments = ["-Z", "-l", "--", archiveURL.path]
        proc.standardInput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        let outPipe = Pipe()
        proc.standardOutput = outPipe

        let timeoutItem = DispatchWorkItem {
            if proc.isRunning { proc.terminate() }
        }
        do {
            try proc.run()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 10, execute: timeoutItem)
        } catch {
            timeoutItem.cancel()
            return false
        }
        var outputData = Data()
        while true {
            let chunk = outPipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            outputData.append(chunk)
            if outputData.count > 2 * 1024 * 1024 {
                if proc.isRunning { proc.terminate() }
                timeoutItem.cancel()
                return false
            }
        }
        proc.waitUntilExit()
        timeoutItem.cancel()
        guard proc.terminationStatus == 0 else { return false }

        let listing = String(decoding: outputData, as: UTF8.self)
        var entryCount = 0
        var totalBytes: Int64 = 0
        for line in listing.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            // zipinfo -l 格式: perms ver os size type comp date time path...
            guard let first = trimmed.first,
                  first == "-" || first == "d" || first == "l" || first == "p" || first == "c" || first == "b" else {
                continue
            }
            // 拒绝符号链接、FIFO、设备节点
            if first == "l" || first == "p" || first == "c" || first == "b" {
                return false
            }
            let parts = trimmed.split(maxSplits: 8, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard parts.count >= 9, let size = Int64(parts[3]), size >= 0 else {
                continue
            }
            let entryPath = String(parts[8])
            if entryPath.hasPrefix("/") || entryPath.hasPrefix("~") || entryPath.split(separator: "/").contains("..") {
                return false
            }
            entryCount += 1
            totalBytes += size
            if entryCount > maxEntries || totalBytes > maxTotalBytes {
                return false
            }
        }
        return entryCount > 0
    }

    private static func validateExtractedDirectory(_ directory: URL) -> Bool {
        let fm = FileManager.default
        let resolvedRoot = directory.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPrefix = resolvedRoot.hasSuffix("/") ? resolvedRoot : resolvedRoot + "/"
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isSymbolicLinkKey, .fileSizeKey, .totalFileAllocatedSizeKey, .isRegularFileKey, .isDirectoryKey],
            options: []
        ) else { return false }

        var totalSize: Int64 = 0
        var fileCount = 0
        for case let url as URL in enumerator {
            fileCount += 1
            if fileCount > maxEntries { return false }
            let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
            if resolved != resolvedRoot && !resolved.hasPrefix(rootPrefix) {
                return false
            }
            if let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey, .totalFileAllocatedSizeKey, .isRegularFileKey, .isDirectoryKey]) {
                if values.isSymbolicLink == true { return false }
                if values.isRegularFile != true && values.isDirectory != true { return false }
                let size = Int64(max(values.fileSize ?? 0, values.totalFileAllocatedSize ?? 0))
                totalSize += size
                if totalSize > maxTotalBytes { return false }
            }
        }
        return true
    }

    /// 校验并解析位于 rootDirectory 真实路径内的文件（防符号链接越界）
    public static func resolveSafePath(_ rawPath: String, within rootDirectory: String) -> String? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let candidate = expanded.hasPrefix("/")
            ? expanded
            : (rootDirectory as NSString).appendingPathComponent(expanded)
        let resolvedRoot = URL(fileURLWithPath: rootDirectory).resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedFile = URL(fileURLWithPath: candidate).resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = resolvedRoot.hasSuffix("/") ? resolvedRoot : resolvedRoot + "/"
        guard resolvedFile.hasPrefix(prefix) else { return nil }
        return resolvedFile
    }

    /// 解析 Alfred info.plist 提取 Keyword + Script / Script Filter
    public static func parseInfoPlist(at plistPath: String, workflowDir: String) -> [WorkflowItem] {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: plistPath)),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return []
        }

        let wfName = dict["name"] as? String ?? "未命名工作流"
        let bundleId = dict["bundleid"] as? String ?? ""
        let wfDesc = dict["description"] as? String ?? ""
        let wfVariables = (dict["variables"] as? [String: Any])?.reduce(into: [String: String]()) { result, pair in
            result[pair.key] = String(describing: pair.value)
        }
        let wfVersion = dict["version"] as? String
        let objects = dict["objects"] as? [[String: Any]] ?? []
        let connections = dict["connections"] as? [String: [[String: Any]]] ?? [:]

        var scriptsByUID: [String: String] = [:]
        for obj in objects {
            let type = obj["type"] as? String ?? ""
            let uid = obj["uid"] as? String ?? ""
            let cfg = obj["config"] as? [String: Any] ?? [:]
            if type == "alfred.workflow.action.script", let script = resolveScript(cfg: cfg, workflowDir: workflowDir) {
                scriptsByUID[uid] = script
            }
        }

        var items: [WorkflowItem] = []
        for obj in objects {
            let type = obj["type"] as? String ?? ""
            let uid = obj["uid"] as? String ?? ""
            let cfg = obj["config"] as? [String: Any] ?? [:]

            if type == "alfred.workflow.input.scriptfilter",
               let keyword = cfg["keyword"] as? String, !keyword.isEmpty,
               let script = resolveScript(cfg: cfg, workflowDir: workflowDir) {
                let title = cfg["title"] as? String ?? wfName
                let action = resolveActionScript(
                    startingAt: uid,
                    connections: connections,
                    scriptsByUID: scriptsByUID
                )
                items.append(WorkflowItem(
                    bundleId: bundleId,
                    name: title,
                    keyword: keyword,
                    description: cfg["subtext"] as? String ?? wfDesc,
                    script: "cd \(SkillRunner.shellEscape(workflowDir)) && \(script)",
                    isScriptFilter: true,
                    sourcePath: workflowDir,
                    actionScript: action.map { "cd \(SkillRunner.shellEscape(workflowDir)) && \($0)" },
                    variables: wfVariables,
                    version: wfVersion
                ))
            } else if type == "alfred.workflow.input.keyword",
                      let keyword = cfg["keyword"] as? String, !keyword.isEmpty {
                let nextUID = (connections[uid] ?? []).first(where: { item in
                    let modifiers = (item["modifiers"] as? Int) ?? (item["modifiers"] as? NSNumber)?.intValue ?? 0
                    return modifiers == 0
                })?["destinationuid"] as? String
                if let nextUID, let script = scriptsByUID[nextUID] {
                    let title = cfg["text"] as? String ?? wfName
                    items.append(WorkflowItem(
                        bundleId: bundleId,
                        name: title,
                        keyword: keyword,
                        description: cfg["subtext"] as? String ?? wfDesc,
                        script: "cd \(SkillRunner.shellEscape(workflowDir)) && \(script)",
                        isScriptFilter: false,
                        sourcePath: workflowDir,
                        variables: wfVariables,
                        version: wfVersion
                    ))
                }
            }
        }
        return items
    }

    /// 读取工作流目录 info.plist 中的变量与版本（带 mtime 失效与容量上限）
    public static func loadWorkflowMetadata(from directory: String) -> (variables: [String: String], version: String?) {
        let plistPath = (directory as NSString).appendingPathComponent("info.plist")
        let mtime = (try? FileManager.default.attributesOfItem(atPath: plistPath))?[.modificationDate] as? Date

        metadataLock.lock()
        if let cached = metadataCache[directory], cached.mtime == mtime {
            metadataLock.unlock()
            return (cached.variables, cached.version)
        }
        metadataLock.unlock()

        var result: (variables: [String: String], version: String?) = ([:], nil)
        if let data = try? Data(contentsOf: URL(fileURLWithPath: plistPath)),
           let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            let rawVariables = dict["variables"] as? [String: Any] ?? [:]
            let variables = rawVariables.reduce(into: [String: String]()) { acc, pair in
                acc[pair.key] = (pair.value as? String) ?? String(describing: pair.value)
            }
            result = (variables, dict["version"] as? String)
        }

        metadataLock.lock()
        if metadataCache.count >= maxMetadataCache {
            metadataCache.removeAll()
        }
        metadataCache[directory] = (mtime, result.variables, result.version)
        metadataLock.unlock()
        return result
    }

    private static let metadataLock = NSLock()
    private static var metadataCache: [String: (mtime: Date?, variables: [String: String], version: String?)] = [:]

    /// 解析内联 script 或 workflowDir 真实边界内的 scriptfile（防符号链接越界）
    private static func resolveScript(cfg: [String: Any], workflowDir: String) -> String? {
        if let rawFile = cfg["scriptfile"] as? String,
           let safeFile = resolveSafePath(rawFile, within: workflowDir) {
            let fm = FileManager.default
            if let attrs = try? fm.attributesOfItem(atPath: safeFile),
               (attrs[.type] as? FileAttributeType) == .typeRegular,
               let size = attrs[.size] as? Int64, size <= maxScriptFileBytes {
                if fm.isExecutableFile(atPath: safeFile) {
                    return "\(SkillRunner.shellEscape(safeFile)) \"$@\""
                }
                if let content = try? String(contentsOfFile: safeFile, encoding: .utf8), !content.isEmpty {
                    return content
                }
            }
        }
        if let script = cfg["script"] as? String, !script.isEmpty {
            return script
        }
        return nil
    }

    private static func resolveActionScript(
        startingAt uid: String,
        connections: [String: [[String: Any]]],
        scriptsByUID: [String: String]
    ) -> String? {
        func defaultDestinations(_ from: String) -> [String] {
            (connections[from] ?? []).filter { item in
                let modifiers = (item["modifiers"] as? Int) ?? (item["modifiers"] as? NSNumber)?.intValue ?? 0
                return modifiers == 0
            }.compactMap { $0["destinationuid"] as? String }
        }

        var current = uid
        var visited = Set<String>()
        while visited.insert(current).inserted {
            let destinations = defaultDestinations(current)
            guard destinations.count == 1 else { return nil }
            let next = destinations[0]
            if let script = scriptsByUID[next] {
                return script
            }
            current = next
        }
        return nil
    }
}
