import Foundation

/// 扫描多目录 SKILL.md 并探测脚本、参考文档与本地 AI CLI
public final class SkillScanner {
    private let queue = DispatchQueue(label: "com.velo.skillscanner", qos: .userInitiated)
    private let lock = NSLock()
    private var cachedSkills: [SkillInfo] = []
    private var cachedCLIs: [DetectedAICLI] = []

    public init() {}

    public var skills: [SkillInfo] {
        lock.lock()
        defer { lock.unlock() }
        return cachedSkills
    }

    public var detectedCLIs: [DetectedAICLI] {
        lock.lock()
        defer { lock.unlock() }
        return cachedCLIs
    }

    public func refresh(directories: [String], completion: (([SkillInfo], [DetectedAICLI]) -> Void)? = nil) {
        queue.async { [weak self] in
            let scannedSkills = Self.scanSkills(in: directories)
            let clis = Self.detectAICLIs()
            self?.lock.lock()
            self?.cachedSkills = scannedSkills
            self?.cachedCLIs = clis
            self?.lock.unlock()
            DispatchQueue.main.async {
                completion?(scannedSkills, clis)
            }
        }
    }

    public static func scanSkills(in directories: [String]) -> [SkillInfo] {
        let fm = FileManager.default
        var seenPaths = Set<String>()
        var seenNames = Set<String>()
        var results: [SkillInfo] = []

        for rawDir in directories {
            let expanded = (rawDir as NSString).expandingTildeInPath
            guard let children = try? fm.contentsOfDirectory(atPath: expanded) else { continue }
            let sourceLabel = labelForDirectory(rawDir)

            for child in children.sorted() {
                // 忽略隐藏目录与备份目录
                if child.hasPrefix(".") || child.contains(".bak-") { continue }
                let skillDir = (expanded as NSString).appendingPathComponent(child)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: skillDir, isDirectory: &isDir), isDir.boolValue else { continue }

                let skillFile = (skillDir as NSString).appendingPathComponent("SKILL.md")
                guard fm.fileExists(atPath: skillFile),
                      !seenPaths.contains(skillFile),
                      let attrs = try? fm.attributesOfItem(atPath: skillFile),
                      let size = attrs[.size] as? Int64, size <= 1_048_576,
                      let content = try? String(contentsOfFile: skillFile, encoding: .utf8) else {
                    continue
                }

                seenPaths.insert(skillFile)
                let parsed = parseFrontmatter(content)
                let name = (parsed.fields["name"]?.isEmpty == false ? parsed.fields["name"]! : child)
                // 同名 Skill 以先配置的目录优先级为准
                if seenNames.contains(name.lowercased()) {
                    continue
                }
                seenNames.insert(name.lowercased())

                let description = parsed.fields["description"] ?? firstParagraph(of: parsed.body)
                let allowedTools = parsed.fields["allowed-tools"] ?? ""
                let scripts = discoverScripts(in: skillDir)
                let references = discoverReferences(in: skillDir)

                results.append(SkillInfo(
                    name: name,
                    description: description,
                    path: skillFile,
                    directoryPath: skillDir,
                    sourceLabel: sourceLabel,
                    body: parsed.body,
                    allowedTools: allowedTools,
                    scripts: scripts,
                    references: references
                ))
            }
        }

        // 默认按名称排序，是否带脚本不参与优先级（使用频率由检索层计算）
        return results.sorted { a, b in
            a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    /// 解析 Markdown YAML frontmatter（按行严格匹配 ---，支持 >- 折叠与 | 保留换行）
    public static func parseFrontmatter(_ content: String) -> (fields: [String: String], body: String) {
        let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        let allLines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard allLines.first == "---" else {
            return ([:], normalized)
        }
        guard let endIdx = allLines.dropFirst().firstIndex(where: { $0 == "---" }) else {
            return ([:], normalized)
        }

        let headerLines = allLines[1..<endIdx]
        let body = allLines[(endIdx + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)

        var fields: [String: String] = [:]
        var currentKey: String?
        var currentLines: [String] = []
        var preserveNewlines = false

        func flush() {
            guard let key = currentKey else { return }
            let sep = preserveNewlines ? "\n" : " "
            fields[key] = currentLines.joined(separator: sep).trimmingCharacters(in: .whitespacesAndNewlines)
            currentKey = nil
            currentLines = []
            preserveNewlines = false
        }

        for line in headerLines {
            if let first = line.first, (first == " " || first == "\t"), currentKey != nil {
                currentLines.append(line.trimmingCharacters(in: .whitespaces))
                continue
            }
            if line.trimmingCharacters(in: .whitespaces).isEmpty, currentKey != nil {
                if preserveNewlines { currentLines.append("") }
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            flush()
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            var val = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if val == ">-" || val == ">" {
                currentKey = key
                preserveNewlines = false
                currentLines = []
            } else if val == "|" || val == "|-" {
                currentKey = key
                preserveNewlines = true
                currentLines = []
            } else {
                if val.hasPrefix("\"") && val.hasSuffix("\"") && val.count >= 2 {
                    val = String(val.dropFirst().dropLast())
                        .replacingOccurrences(of: "\\\"", with: "\"")
                        .replacingOccurrences(of: "\\n", with: "\n")
                        .replacingOccurrences(of: "\\\\", with: "\\")
                } else if val.hasPrefix("'") && val.hasSuffix("'") && val.count >= 2 {
                    val = String(val.dropFirst().dropLast())
                        .replacingOccurrences(of: "''", with: "'")
                }
                fields[key] = val
            }
        }
        flush()
        return (fields, body)
    }

    private static func firstParagraph(of body: String) -> String {
        for line in body.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("```") { continue }
            return String(trimmed.prefix(120))
        }
        return ""
    }

    private static func discoverScripts(in skillDir: String) -> [SkillScript] {
        let fm = FileManager.default
        let scriptsDir = (skillDir as NSString).appendingPathComponent("scripts")
        guard let files = try? fm.contentsOfDirectory(atPath: scriptsDir) else { return [] }

        var scripts: [SkillScript] = []
        for file in files.sorted() {
            if file.hasPrefix(".") || file.hasPrefix("_") { continue }
            let fullPath = (scriptsDir as NSString).appendingPathComponent(file)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: fullPath, isDirectory: &isDir), !isDir.boolValue else { continue }

            let ext = (file as NSString).pathExtension.lowercased()
            let runtime: String
            switch ext {
            case "py": runtime = "python3"
            case "sh", "zsh": runtime = "/bin/zsh"
            case "js", "mjs": runtime = "node"
            case "ts": runtime = "npx --no-install tsx"
            default:
                if fm.isExecutableFile(atPath: fullPath) {
                    runtime = ""
                } else {
                    continue
                }
            }

            let meta = inspectScript(at: fullPath, ext: ext)
            scripts.append(SkillScript(
                name: file,
                path: fullPath,
                runtime: runtime,
                subcommands: meta.subcommands,
                hint: meta.hint
            ))
        }
        return scripts
    }

    private static func inspectScript(at path: String, ext: String) -> (subcommands: [String], hint: String) {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attrs[.size] as? Int64, size <= 512_000,
              let content = try? String(contentsOfFile: path, encoding: .utf8) else { return ([], "") }
        var subcommands: [String] = []
        var hint = ""

        // 提取 Python docstring 首行作为提示
        if ext == "py" {
            if let regex = try? NSRegularExpression(pattern: #"add_parser\(\s*['"]([a-zA-Z0-9_-]+)['"]"#) {
                let matches = regex.matches(in: content, range: NSRange(content.startIndex..., in: content))
                var seen = Set<String>()
                for m in matches {
                    if let r = Range(m.range(at: 1), in: content) {
                        let cmd = String(content[r])
                        if !seen.contains(cmd) {
                            seen.insert(cmd)
                            subcommands.append(cmd)
                        }
                    }
                }
            }
            if let docRange = content.range(of: "\"\"\"") {
                let after = content[docRange.upperBound...]
                if let endRange = after.range(of: "\"\"\"") {
                    let doc = String(after[..<endRange.lowerBound])
                    hint = doc.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                        .first(where: { !$0.isEmpty }) ?? ""
                }
            }
        } else {
            let lines = content.split(separator: "\n").prefix(12)
            for line in lines {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("#") && !t.hasPrefix("#!") {
                    hint = String(t.dropFirst()).trimmingCharacters(in: .whitespaces)
                    break
                }
            }
        }

        return (subcommands, hint)
    }

    private static func discoverReferences(in skillDir: String) -> [String] {
        let fm = FileManager.default
        let refDir = (skillDir as NSString).appendingPathComponent("references")
        guard let files = try? fm.contentsOfDirectory(atPath: refDir) else { return [] }
        return files.filter { !$0.hasPrefix(".") }.sorted().map { (refDir as NSString).appendingPathComponent($0) }
    }

    private static func labelForDirectory(_ dir: String) -> String {
        if dir.contains(".gemini/config") { return "Gemini 配置" }
        if dir.contains(".gemini/antigravity/builtin") { return "内置" }
        if dir.contains(".agents") { return "Agents" }
        if dir.contains(".claude") { return "Claude" }
        if dir.contains(".codex") { return "Codex" }
        if dir.contains(".cursor") { return "Cursor" }
        if dir.contains(".codebuddy") { return "CodeBuddy" }
        if dir.contains(".workbuddy") { return "WorkBuddy" }
        if dir.contains(".trae-cn") { return "Trae CN" }
        if dir.contains(".copilot") { return "Copilot" }
        if dir.contains(".qoder") { return "Qoder" }
        if dir.contains(".dsh") { return "DeepSeek Shell" }
        if dir.contains(".gemini/antigravity-ide") { return "Antigravity IDE" }
        if dir.contains(".gemini/antigravity") { return "Antigravity" }
        return (dir as NSString).lastPathComponent
    }

    /// 探测本机安装的 AI CLI
    public static func detectAICLIs() -> [DetectedAICLI] {
        let candidates: [(name: String, bin: String, template: String)] = [
            ("Claude Code", "claude", "{bin} -p {prompt}"),
            ("Codex CLI", "codex", "{bin} exec {prompt}"),
            ("Gemini CLI", "gemini", "{bin} -p {prompt}"),
            ("Antigravity CLI", "agy", "{bin} {prompt}"),
            ("CodeBuddy", "codebuddy", "{bin} -p {prompt}"),
            ("Qoder CLI", "qoderclicn", "{bin} -p {prompt}"),
            ("DeepSeek Shell", "dsh", "{bin} {prompt}"),
            ("TeamAI", "teamai", "{bin} skill {skill} {args}"),
            ("Ollama", "ollama", "{bin} run qwen2.5 {prompt}")
        ]

        let searchPaths = [
            "\(NSHomeDirectory())/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin"
        ]
        let fm = FileManager.default
        var found: [DetectedAICLI] = []
        for item in candidates {
            for dir in searchPaths {
                let path = "\(dir)/\(item.bin)"
                if fm.isExecutableFile(atPath: path) {
                    found.append(DetectedAICLI(name: item.name, command: path, argumentTemplate: item.template))
                    break
                }
            }
        }
        return found
    }
}
