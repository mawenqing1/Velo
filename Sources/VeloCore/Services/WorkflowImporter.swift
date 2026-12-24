import Foundation

/// 兼容 Alfred 5 workflow (.alfredworkflow / info.plist) 的解析与导入
public enum WorkflowImporter {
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

    /// 导入 .alfredworkflow 压缩包
    public static func importArchive(at archiveURL: URL) -> [WorkflowItem] {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("velo-wf-\(UUID().uuidString)")
        try? fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-o", archiveURL.path, "-d", tempDir.path]
        unzip.standardOutput = Pipe()
        unzip.standardError = Pipe()
        do {
            try unzip.run()
            unzip.waitUntilExit()
        } catch {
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
        let suffix = String(UUID().uuidString.prefix(8))
        let directoryName = "\(baseName)-\(suffix)"

        // 持久化到独立目录，避免覆盖旧导入源
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let workflowsRoot = appSupport.appendingPathComponent("Velo/workflows", isDirectory: true)
        try? fm.createDirectory(at: workflowsRoot, withIntermediateDirectories: true)
        let destRoot = workflowsRoot.appendingPathComponent(directoryName, isDirectory: true)
        do {
            try fm.copyItem(at: tempDir, to: destRoot)
        } catch {
            return []
        }

        return parseInfoPlist(at: destRoot.appendingPathComponent("info.plist").path, workflowDir: destRoot.path)
    }

    private static func validateExtractedDirectory(_ directory: URL) -> Bool {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else { return false }
        var totalSize = 0
        var fileCount = 0
        for case let url as URL in enumerator {
            fileCount += 1
            if fileCount > 5000 { return false }
            if let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey]) {
                if values.isSymbolicLink == true { return false }
                totalSize += values.fileSize ?? 0
                if totalSize > 100 * 1024 * 1024 { return false }
            }
        }
        return true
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

    /// 读取工作流目录 info.plist 中的变量与版本（兼容旧版本已导入数据）
    public static func loadWorkflowMetadata(from directory: String) -> (variables: [String: String], version: String?) {
        metadataLock.lock()
        if let cached = metadataCache[directory] {
            metadataLock.unlock()
            return cached
        }
        metadataLock.unlock()

        let plistPath = (directory as NSString).appendingPathComponent("info.plist")
        var result: (variables: [String: String], version: String?) = ([:], nil)
        if let data = try? Data(contentsOf: URL(fileURLWithPath: plistPath)),
           let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            let rawVariables = dict["variables"] as? [String: Any] ?? [:]
            let variables = rawVariables.reduce(into: [String: String]()) { result, pair in
                if let text = pair.value as? String {
                    result[pair.key] = text
                } else {
                    result[pair.key] = String(describing: pair.value)
                }
            }
            result = (variables, dict["version"] as? String)
        }
        metadataLock.lock()
        metadataCache[directory] = result
        metadataLock.unlock()
        return result
    }

    private static let metadataLock = NSLock()
    private static var metadataCache: [String: (variables: [String: String], version: String?)] = [:]

    /// 沿默认连接关系查找 Script Filter 之后的第一个脚本动作
    /// 解析内联 script 或 workflowDir 内的 scriptfile（拒绝越界路径）
    private static func resolveScript(cfg: [String: Any], workflowDir: String) -> String? {
        if let rawFile = cfg["scriptfile"] as? String {
            let file = rawFile.trimmingCharacters(in: .whitespacesAndNewlines)
            if !file.isEmpty {
                let expanded = (file as NSString).expandingTildeInPath
                let candidate: String
                if expanded.hasPrefix("/") {
                    candidate = expanded
                } else {
                    candidate = (workflowDir as NSString).appendingPathComponent(expanded)
                }
                let standardDir = (workflowDir as NSString).standardizingPath
                let standardFile = (candidate as NSString).standardizingPath
                let prefix = standardDir.hasSuffix("/") ? standardDir : standardDir + "/"
                if standardFile.hasPrefix(prefix),
                   let content = try? String(contentsOfFile: standardFile, encoding: .utf8),
                   !content.isEmpty {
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
