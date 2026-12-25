import Foundation
import CoreServices

/// 统一搜索模式标识
public enum SearchMode: Equatable {
    case all
    case skills
    case clipboard
    case snippets
    case files
    case shell
    case process
    case dictionary
    case projects
    case workflow

    public var badgeText: String {
        switch self {
        case .all: return ""
        case .skills: return "Skills"
        case .clipboard: return "剪贴板"
        case .snippets: return "片段"
        case .files: return "文件"
        case .shell: return "终端"
        case .process: return "进程"
        case .dictionary: return "词典"
        case .projects: return "项目"
        case .workflow: return "工作流"
        }
    }

    public var symbolName: String {
        switch self {
        case .all: return "magnifyingglass"
        case .skills: return "sparkles"
        case .clipboard: return "doc.on.clipboard"
        case .snippets: return "text.insert"
        case .files: return "folder"
        case .shell: return "terminal.fill"
        case .process: return "cpu"
        case .dictionary: return "book.closed.fill"
        case .projects: return "chevron.left.forwardslash.chevron.right"
        case .workflow: return "arrow.triangle.branch"
        }
    }
}

/// 检索所需的不可变状态快照，在主线程构建后供后台队列安全读取
public struct SearchSnapshot {
    public let settings: AppSettings
    public let webEngines: [WebSearchEngine]
    public let workflows: [WorkflowItem]
    public let snippets: [Snippet]
    public let pinnedSkillPaths: Set<String>
    public let usageCounts: [String: Int]
    public let clipboardEntries: [ClipboardEntry]
    public let clipboardText: String
    public let skills: [SkillInfo]
    public let apps: [IndexedApp]

    public func usageBoost(for key: String) -> Double {
        let count = usageCounts[key, default: 0]
        guard count > 0 else { return 0 }
        return min(35.0, log2(Double(count) + 1.0) * 8.0)
    }
}

/// 编排全部本地与在线检索源并按相关性加权排序
public final class SearchCoordinator {
    public let store: SettingsStore
    public let appScanner: AppScanner
    public let skillScanner: SkillScanner
    public let clipboardManager: ClipboardManager

    public init(
        store: SettingsStore,
        appScanner: AppScanner,
        skillScanner: SkillScanner,
        clipboardManager: ClipboardManager
    ) {
        self.store = store
        self.appScanner = appScanner
        self.skillScanner = skillScanner
        self.clipboardManager = clipboardManager
    }

    /// 必须在主线程调用：一次性抓取可变状态，避免后台检索与主线程并发读写
    public func makeSnapshot() -> SearchSnapshot {
        SearchSnapshot(
            settings: store.settings,
            webEngines: store.webEngines,
            workflows: store.workflows,
            snippets: store.snippets,
            pinnedSkillPaths: store.pinnedSkillPaths,
            usageCounts: store.usageCounts,
            clipboardEntries: clipboardManager.entries,
            clipboardText: clipboardManager.currentText(),
            skills: skillScanner.skills,
            apps: appScanner.apps
        )
    }

    /// 是否包含会调用外部进程或慢 I/O 的前缀查询
    public static func isSlowQuery(_ rawQuery: String, forcedMode: SearchMode = .all) -> Bool {
        if forcedMode == .clipboard || forcedMode == .skills { return false }
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("!") else { return false }
        let lower = trimmed.lowercased()
        if lower == "kill" || lower.hasPrefix("kill ") { return true }
        if lower.hasPrefix("def ") {
            return !trimmed.dropFirst(4).trimmingCharacters(in: .whitespaces).isEmpty
        }
        if lower.hasPrefix("find ") || lower.hasPrefix("open ") {
            return trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces).count >= 2
        }
        if lower == "code" || lower.hasPrefix("code ") { return true }
        if isFileBrowseQuery(trimmed) { return true }
        return false
    }

    private static func normalizedSkillsQuery(_ raw: String) -> String {
        var query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.hasPrefix("/") {
            query = String(query.dropFirst())
        } else if query.lowercased() == "sk" {
            query = ""
        } else if query.lowercased().hasPrefix("sk ") {
            query = String(query.dropFirst(3))
        }
        return query
    }

    /// 以 `/` 开头的输入是路径浏览还是 Skills 过滤
    public static func isFileBrowseQuery(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("~/") || t == "~" { return true }
        guard t.hasPrefix("/"), t.count > 1 else { return false }
        // 含二级分隔符（如 /Users/mawenqing）或系统根路径一律按路径浏览
        if t.dropFirst().contains("/") { return true }
        let roots = [
            "/Applications", "/Users", "/Library", "/System", "/private", "/tmp",
            "/var", "/usr", "/opt", "/Volumes", "/etc", "/bin", "/sbin", "/dev",
            "/cores", "/Network"
        ]
        if roots.contains(where: { t == $0 || t.hasPrefix($0 + "/") }) { return true }
        return FileManager.default.fileExists(atPath: (t as NSString).expandingTildeInPath)
    }

    public func search(
        rawQuery: String,
        forcedMode: SearchMode = .all,
        snapshot: SearchSnapshot? = nil
    ) -> (mode: SearchMode, items: [SearchItem]) {
        let snap = snapshot ?? makeSnapshot()
        let rawTrimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        // 显式强制模式（例如快捷键 ⌥⌘V 进入剪贴板历史）
        if forcedMode == .clipboard {
            return (.clipboard, clipboardItems(query: rawTrimmed, snapshot: snap))
        }
        if forcedMode == .skills {
            return (.skills, skillItems(query: Self.normalizedSkillsQuery(rawTrimmed), boost: 120, snapshot: snap))
        }

        // ! 前缀：绕过关键字模式，强制走综合检索（避免 code / sk / def 等前缀冲突）
        let forceFuzzy = rawTrimmed.hasPrefix("!") && rawTrimmed.count > 1
        let trimmed = forceFuzzy
            ? String(rawTrimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            : rawTrimmed

        if !forceFuzzy {
            // 空查询展示高价值首页：置顶/常用 Skills + 常用应用 + 快捷入口
            if trimmed.isEmpty {
                return (.all, homeItems(snapshot: snap))
            }

            // 前缀命令路由
            if trimmed.hasPrefix(">") {
                let cmd = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                let item = SearchItem(
                    id: "shell:\(cmd)",
                    title: cmd.isEmpty ? "输入 Shell 命令并回车执行" : cmd,
                    subtitle: "在 Velo 内置终端面板中实时执行并流式查看输出",
                    category: .shell,
                    badge: "Shell",
                    score: 200,
                    payload: .shell(command: cmd)
                )
                return (.shell, [item])
            }

            if trimmed.hasPrefix("/") && !Self.isFileBrowseQuery(trimmed) {
                let content = String(trimmed.dropFirst())
                let parts = content.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
                let nameQuery = parts.first.map(String.init) ?? ""
                let arg = parts.count > 1 ? String(parts[1]) : ""
                return (.skills, skillItems(query: nameQuery, initialArg: arg, boost: 140, snapshot: snap))
            }

            let lower = trimmed.lowercased()
            if lower == "sk" || lower.hasPrefix("sk ") {
                let q = lower == "sk" ? "" : String(trimmed.dropFirst(3))
                return (.skills, skillItems(query: q, boost: 140, snapshot: snap))
            }

            if lower == "cb" || lower.hasPrefix("cb ") {
                let q = lower == "cb" ? "" : String(trimmed.dropFirst(3))
                return (.clipboard, clipboardItems(query: q, snapshot: snap))
            }

            if lower == "sn" || lower.hasPrefix("sn ") {
                let q = lower == "sn" ? "" : String(trimmed.dropFirst(3))
                return (.snippets, snippetItems(query: q, snapshot: snap))
            }

            if lower == "code" || lower.hasPrefix("code ") {
                let q = lower == "code" ? "" : String(trimmed.dropFirst(5))
                return (.projects, projectItems(query: q, snapshot: snap))
            }

            if lower == "kill" || lower.hasPrefix("kill ") {
                let q = lower == "kill" ? "" : String(trimmed.dropFirst(5))
                let procs = SystemCommands.listProcesses(filter: q).map { p in
                    SearchItem(
                        id: "proc:\(p.pid)",
                        title: p.name,
                        subtitle: "PID \(p.pid) · CPU \(p.cpu)% · 内存 \(p.memory)%",
                        category: .process,
                        badge: "结束进程",
                        score: 100,
                        payload: .process(pid: p.pid, name: p.name, cpu: p.cpu, memory: p.memory)
                    )
                }
                return (.process, procs)
            }

            if lower.hasPrefix("def ") {
                let word = String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                guard !word.isEmpty else { return (.dictionary, []) }
                let def = lookupDictionary(word)
                return (.dictionary, [
                    SearchItem(
                        id: "dict:\(word)",
                        title: word,
                        subtitle: def.map { String($0.prefix(120)) } ?? "未找到释义",
                        category: .dictionary,
                        badge: "词典",
                        score: 150,
                        payload: .dictionary(word: word, definition: def ?? "未在系统词典中找到「\(word)」的释义。")
                    )
                ])
            }

            if trimmed.hasPrefix("~/") || trimmed == "~" || Self.isFileBrowseQuery(trimmed) {
                let entries = FileSearchService.browse(path: trimmed)
                return (.files, entries.map(makeFileItem))
            }

            if lower.hasPrefix("find ") || lower.hasPrefix("open ") {
                let isOpen = lower.hasPrefix("open ")
                let q = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
                if isOpen, !q.isEmpty {
                    let expanded = (q as NSString).expandingTildeInPath
                    var isDir: ObjCBool = false
                    if FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir) {
                        let entry = FileEntry(
                            name: (expanded as NSString).lastPathComponent,
                            path: expanded,
                            isDirectory: isDir.boolValue
                        )
                        return (.files, [makeFileItem(entry)])
                    }
                }
                let entries = FileSearchService.search(query: q)
                return (.files, entries.map(makeFileItem))
            }
        } else if trimmed.isEmpty {
            return (.all, homeItems(snapshot: snap))
        }

        // 综合融合检索
        let lower = trimmed.lowercased()
        var results: [SearchItem] = []

        // 1. 数学计算 / 单位 / 时间戳 / 颜色 / 进制转换
        if let calc = CalculatorService.evaluate(trimmed) {
            results.append(SearchItem(
                id: "calc:\(trimmed)",
                title: calc.formatted,
                subtitle: "\(calc.expression)  ·  回车复制结果",
                category: .calculator,
                badge: "复制",
                score: 260,
                payload: .calculator(expression: calc.expression, result: calc.formatted, detailLines: calc.details)
            ))
        }

        // 2. 直达 URL
        if let url = WebSearchService.detectURL(trimmed) {
            results.append(SearchItem(
                id: "url:\(url)",
                title: "打开网址 \(url)",
                subtitle: "在默认浏览器中访问",
                category: .web,
                badge: "URL",
                symbolName: "link",
                score: 240,
                payload: .web(url: url, engineName: "浏览器直达")
            ))
        }

        // 3. 关键字网页搜索（如 g xxx / gh xxx）
        if let spaceIdx = trimmed.firstIndex(of: " ") {
            let kw = String(trimmed[..<spaceIdx]).lowercased()
            let rest = String(trimmed[trimmed.index(after: spaceIdx)...]).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty {
                for engine in snap.webEngines where engine.isEnabled && engine.keyword.lowercased() == kw {
                    let url = WebSearchService.buildURL(engine: engine, query: rest)
                    results.append(SearchItem(
                        id: "webkw:\(engine.id)",
                        title: "\(engine.name)：\(rest)",
                        subtitle: url,
                        category: .web,
                        badge: engine.keyword,
                        symbolName: engine.symbolName,
                        score: 250,
                        payload: .web(url: url, engineName: engine.name)
                    ))
                }
            }
        }

        // 4. 工作流关键字匹配
        for wf in snap.workflows where wf.isEnabled {
            let kw = wf.keyword.lowercased()
            if lower == kw || lower.hasPrefix(kw + " ") {
                let arg = lower == kw ? "" : String(trimmed.dropFirst(wf.keyword.count + 1))
                results.append(SearchItem(
                    id: "wf:\(wf.id)",
                    title: wf.name,
                    subtitle: wf.description.isEmpty ? "工作流 · \(wf.keyword)" : wf.description,
                    category: .workflow,
                    badge: wf.isScriptFilter ? "Script Filter" : "Workflow",
                    score: 210 + snap.usageBoost(for: "wf:\(wf.id)"),
                    payload: .workflow(wf, arg: arg)
                ))
            } else if let s = FuzzyMatcher.score(query: trimmed, target: wf.name, aliases: [wf.keyword, wf.description]) {
                results.append(SearchItem(
                    id: "wf:\(wf.id)",
                    title: wf.name,
                    subtitle: wf.description,
                    category: .workflow,
                    badge: wf.keyword,
                    score: s + snap.usageBoost(for: "wf:\(wf.id)"),
                    payload: .workflow(wf, arg: "")
                ))
            }
        }

        // 5. Skills（高优先级超越 Alfred！）
        results.append(contentsOf: skillItems(query: trimmed, boost: 18, snapshot: snap))

        // 6. 本机应用（支持中文拼音全拼/首字母）
        for app in snap.apps {
            if let s = FuzzyMatcher.score(query: trimmed, target: app.localizedName, aliases: app.aliases) {
                let boost = snap.usageBoost(for: "app:\(app.bundleId.isEmpty ? app.path : app.bundleId)")
                results.append(SearchItem(
                    id: "app:\(app.path)",
                    title: app.localizedName,
                    subtitle: app.localizedName == app.name ? app.path : "\(app.name) · \(app.path)",
                    category: .app,
                    badge: "应用",
                    iconPath: app.path,
                    score: s + boost + 10,
                    payload: .app(path: app.path, bundleId: app.bundleId)
                ))
            }
        }

        // 7. 系统命令
        for cmd in SystemCommands.all {
            if let s = FuzzyMatcher.score(query: trimmed, target: cmd.title, aliases: cmd.keywords) {
                results.append(SearchItem(
                    id: "cmd:\(cmd.id)",
                    title: cmd.title,
                    subtitle: cmd.subtitle,
                    category: .command,
                    badge: cmd.requiresConfirm ? "需确认" : "系统",
                    symbolName: cmd.symbolName,
                    score: s + snap.usageBoost(for: "cmd:\(cmd.id)") + 4,
                    payload: .command(commandId: cmd.id, requiresConfirm: cmd.requiresConfirm)
                ))
            }
        }

        // 8. Snippets 片段
        let clipTop = snap.clipboardText
        for sn in snap.snippets {
            if let s = FuzzyMatcher.score(query: trimmed, target: sn.title, aliases: [sn.keyword, sn.category]) {
                let expanded = WebSearchService.expandSnippet(sn.content, clipboardText: clipTop)
                results.append(SearchItem(
                    id: "sn:\(sn.id)",
                    title: sn.title,
                    subtitle: "关键词：\(sn.keyword) · 预览：\(expanded.prefix(40))",
                    category: .snippet,
                    badge: sn.keyword,
                    score: s + 2,
                    payload: .snippet(sn, expandedPreview: expanded)
                ))
            }
        }

        // 排序并裁剪
        results.sort { $0.score > $1.score }
        var finalItems = Array(results.prefix(24))

        // 9. 默认网页搜索兜底（放末尾，不抢占本地精准结果）
        if let firstEngine = snap.webEngines.first(where: { $0.isEnabled }) {
            let url = WebSearchService.buildURL(engine: firstEngine, query: trimmed)
            finalItems.append(SearchItem(
                id: "webfallback:\(trimmed)",
                title: "用 \(firstEngine.name) 搜索「\(trimmed)」",
                subtitle: url,
                category: .web,
                badge: "兜底",
                symbolName: firstEngine.symbolName,
                score: -10,
                payload: .web(url: url, engineName: firstEngine.name)
            ))
        }

        return (.all, finalItems)
    }

    private func homeItems(snapshot snap: SearchSnapshot) -> [SearchItem] {
        var items: [SearchItem] = []

        // 首页只推荐置顶与真正使用过的 Skills，不按是否带脚本排序
        let pinnedSkills = snap.skills
            .filter { snap.pinnedSkillPaths.contains($0.path) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let usedSkills = snap.skills
            .filter { !snap.pinnedSkillPaths.contains($0.path) }
            .compactMap { skill -> (skill: SkillInfo, count: Int)? in
                let count = snap.usageCounts["skill:\(skill.name)", default: 0]
                return count > 0 ? (skill, count) : nil
            }
            .sorted { a, b in
                if a.count != b.count { return a.count > b.count }
                return a.skill.name.localizedCaseInsensitiveCompare(b.skill.name) == .orderedAscending
            }
            .map { $0.skill }
        let featuredSkills = Array((pinnedSkills + usedSkills).prefix(5))
        for skill in featuredSkills {
            let isPinned = snap.pinnedSkillPaths.contains(skill.path)
            items.append(makeSkillItem(
                skill: skill,
                initialArg: "",
                score: isPinned ? 150 : 120,
                badge: isPinned ? "已置顶" : "常用"
            ))
        }

        // 按使用频次排序的常用应用
        let frequentApps = snap.apps.compactMap { app -> (app: IndexedApp, count: Int)? in
            let key = "app:\(app.bundleId.isEmpty ? app.path : app.bundleId)"
            let count = snap.usageCounts[key, default: 0]
            return count > 0 ? (app, count) : nil
        }.sorted { $0.count > $1.count }.prefix(4)

        for entry in frequentApps {
            let app = entry.app
            items.append(SearchItem(
                id: "home:app:\(app.path)",
                title: app.localizedName,
                subtitle: app.path,
                category: .app,
                badge: "常用",
                iconPath: app.path,
                score: 110,
                payload: .app(path: app.path, bundleId: app.bundleId)
            ))
        }

        // 快捷入口与模式提示
        items.append(SearchItem(
            id: "shortcut:skills",
            title: "浏览全部 Skills（\(snap.skills.count) 个）",
            subtitle: "输入 / 或 sk 快速直达并运行本机 AI Skill",
            category: .skill,
            badge: "sk /",
            score: 90,
            payload: .command(commandId: "enter_skills", requiresConfirm: false)
        ))
        items.append(SearchItem(
            id: "shortcut:clipboard",
            title: "剪贴板历史（\(snap.clipboardEntries.count) 条）",
            subtitle: "输入 cb 或按 \(snap.settings.clipboardHotKey.displayText) 随时检索历史复制内容",
            category: .clipboard,
            badge: "cb",
            score: 85,
            payload: .command(commandId: "enter_clipboard", requiresConfirm: false)
        ))
        items.append(SearchItem(
            id: "shortcut:snippets",
            title: "文本片段 Snippets（\(snap.snippets.count) 条）",
            subtitle: "输入 sn 展开日期、UUID、时间戳与自定义模板",
            category: .snippet,
            badge: "sn",
            score: 80,
            payload: .command(commandId: "enter_snippets", requiresConfirm: false)
        ))
        items.append(SearchItem(
            id: "shortcut:projects",
            title: "项目快速打开",
            subtitle: "输入 code 按项目名搜索并用默认编辑器打开",
            category: .file,
            badge: "code",
            score: 78,
            payload: .command(commandId: "enter_projects", requiresConfirm: false)
        ))
        items.append(SearchItem(
            id: "shortcut:files",
            title: "浏览目录与文件",
            subtitle: "输入 ~/ 或 /Applications 浏览路径，find 关键词调用 Spotlight 搜索",
            category: .file,
            badge: "~/",
            score: 76,
            payload: .command(commandId: "enter_files", requiresConfirm: false)
        ))
        items.append(SearchItem(
            id: "shortcut:process",
            title: "搜索并结束进程",
            subtitle: "输入 kill 进程名查看 CPU/内存占用并结束进程",
            category: .process,
            badge: "kill",
            score: 74,
            payload: .command(commandId: "enter_process", requiresConfirm: false)
        ))
        items.append(SearchItem(
            id: "shortcut:shell",
            title: "运行终端命令",
            subtitle: "输入 > 命令名，直接在启动器内流式执行",
            category: .shell,
            badge: ">",
            score: 72,
            payload: .command(commandId: "enter_shell", requiresConfirm: false)
        ))

        return items
    }

    private func skillItems(
        query: String,
        initialArg: String = "",
        boost: Double,
        snapshot snap: SearchSnapshot
    ) -> [SearchItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var items: [SearchItem] = []
        for skill in snap.skills {
            let isPinned = snap.pinnedSkillPaths.contains(skill.path)
            let usage = snap.usageBoost(for: "skill:\(skill.name)")
            if q.isEmpty {
                let s = (isPinned ? 60.0 : 0.0) + usage + boost
                items.append(makeSkillItem(
                    skill: skill,
                    initialArg: initialArg,
                    score: s,
                    badge: isPinned ? "置顶" : (usage > 0 ? "常用" : (skill.hasScripts ? "可执行" : skill.sourceLabel))
                ))
            } else if let score = FuzzyMatcher.score(query: q, target: skill.name, aliases: [skill.description, skill.sourceLabel] + skill.scripts.map { $0.name }) {
                let final = score + boost + usage + (isPinned ? 22 : 0)
                items.append(makeSkillItem(
                    skill: skill,
                    initialArg: initialArg,
                    score: final,
                    badge: skill.hasScripts ? "脚本·\(skill.scripts.count)" : skill.sourceLabel
                ))
            }
        }
        // 同分按名称排序，避免默认顺序受是否带脚本影响
        return items.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
    }

    private func makeSkillItem(skill: SkillInfo, initialArg: String, score: Double, badge: String) -> SearchItem {
        let desc = skill.description.isEmpty ? skill.path : skill.description
        return SearchItem(
            id: "skill:\(skill.path)",
            title: skill.name,
            subtitle: desc,
            category: .skill,
            badge: badge,
            symbolName: skill.hasScripts ? "wand.and.stars" : "sparkles",
            score: score,
            payload: .skill(skill, initialArg: initialArg)
        )
    }

    private func clipboardItems(query: String, snapshot snap: SearchSnapshot) -> [SearchItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let df = RelativeDateTimeFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.unitsStyle = .short

        return snap.clipboardEntries.compactMap { entry -> SearchItem? in
            if !q.isEmpty && !entry.content.lowercased().contains(q) && !entry.sourceApp.lowercased().contains(q) {
                return nil
            }
            let oneLine = entry.content
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ↵ ")
                .replacingOccurrences(of: "\r", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let timeText = df.localizedString(for: entry.createdAt, relativeTo: Date())
            let source = entry.sourceApp.isEmpty ? timeText : "\(entry.sourceApp) · \(timeText)"

            let badge: String
            let symbol: String
            let iconPath: String?
            switch entry.kind {
            case .url:
                badge = "链接"; symbol = "link"; iconPath = nil
            case .color:
                badge = "颜色"; symbol = "paintpalette.fill"; iconPath = nil
            case .code:
                badge = "代码"; symbol = "chevron.left.forwardslash.chevron.right"; iconPath = nil
            case .image:
                badge = "图片"; symbol = "photo"; iconPath = nil
            case .file:
                badge = "文件"; symbol = "doc.fill"; iconPath = entry.filePaths?.first
            default:
                badge = "文本"; symbol = "doc.on.clipboard"; iconPath = nil
            }

            return SearchItem(
                id: "cb:\(entry.id.uuidString)",
                title: String(oneLine.prefix(90)),
                subtitle: source,
                category: .clipboard,
                badge: entry.isPinned ? "置顶" : badge,
                iconPath: iconPath,
                symbolName: entry.isPinned ? "pin.fill" : symbol,
                score: entry.isPinned ? 200 : 100,
                payload: .clipboard(entry)
            )
        }.prefix(50).map { $0 }
    }

    private func snippetItems(query: String, snapshot snap: SearchSnapshot) -> [SearchItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let clipTop = snap.clipboardText
        return snap.snippets.compactMap { sn -> SearchItem? in
            let score: Double
            if q.isEmpty {
                score = 100
            } else if let s = FuzzyMatcher.score(query: q, target: sn.title, aliases: [sn.keyword, sn.category, sn.content]) {
                score = s
            } else {
                return nil
            }
            let expanded = WebSearchService.expandSnippet(sn.content, clipboardText: clipTop)
            return SearchItem(
                id: "sn:\(sn.id.uuidString)",
                title: sn.title,
                subtitle: "\(sn.keyword) · \(expanded.prefix(60))",
                category: .snippet,
                badge: sn.category,
                score: score,
                payload: .snippet(sn, expandedPreview: expanded)
            )
        }.sorted { $0.score > $1.score }
    }

    private func makeFileItem(_ entry: FileEntry) -> SearchItem {
        SearchItem(
            id: "file:\(entry.path)",
            title: entry.name,
            subtitle: entry.path,
            category: .file,
            badge: entry.isDirectory ? "目录" : "文件",
            iconPath: entry.path,
            symbolName: entry.isDirectory ? "folder.fill" : "doc.fill",
            score: entry.isDirectory ? 95 : 90,
            payload: .file(path: entry.path, isDirectory: entry.isDirectory)
        )
    }

    private func projectItems(query: String, snapshot snap: SearchSnapshot) -> [SearchItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let editorApp = snap.settings.projectEditorApp
        let editorName = editorApp.isEmpty ? "默认应用" : ((editorApp as NSString).lastPathComponent as NSString).deletingPathExtension
        let fm = FileManager.default
        var items: [SearchItem] = []

        if q.isEmpty && !editorApp.isEmpty && fm.fileExists(atPath: editorApp) {
            items.append(SearchItem(
                id: "proj:app:\(editorApp)",
                title: "打开 \(editorName)",
                subtitle: "直接启动 \(editorApp)",
                category: .app,
                badge: "直接启动",
                iconPath: editorApp,
                score: 300,
                payload: .app(path: editorApp, bundleId: "")
            ))
        }

        for rawDir in snap.settings.projectDirectories {
            let dir = (rawDir as NSString).expandingTildeInPath
            guard let children = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in children where !name.hasPrefix(".") {
                let full = (dir as NSString).appendingPathComponent(name)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue else { continue }

                let score: Double
                if q.isEmpty {
                    score = 100 + snap.usageBoost(for: "proj:\(full)")
                } else if let s = FuzzyMatcher.score(query: q, target: name) {
                    score = s + snap.usageBoost(for: "proj:\(full)")
                } else {
                    continue
                }

                items.append(SearchItem(
                    id: "proj:\(full)",
                    title: name,
                    subtitle: full.replacingOccurrences(of: NSHomeDirectory(), with: "~"),
                    category: .file,
                    badge: editorName,
                    iconPath: fm.fileExists(atPath: editorApp) ? editorApp : full,
                    score: score,
                    payload: .project(name: name, path: full, editorApp: editorApp)
                ))
            }
        }

        return items.sorted { $0.score > $1.score }.prefix(50).map { $0 }
    }

    /// 解析 Alfred Script Filter 的 JSON 输出为可选结果列表
    public static func parseScriptFilterItems(from output: String, workflow: WorkflowItem) -> [SearchItem]? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        func decode(_ candidate: String) -> Any? {
            guard let data = candidate.data(using: .utf8) else { return nil }
            return try? JSONSerialization.jsonObject(with: data)
        }

        var parsed = decode(trimmed)
        if parsed == nil {
            // 前有日志噪音时只在边界处尝试少量候选，并限制扫描长度避免主线程 O(n²)
            let scanText = trimmed.count > 512_000 ? String(trimmed.prefix(512_000)) : trimmed
            var index = scanText.startIndex
            var attempts = 0
            while index < scanText.endIndex && attempts < 32 {
                let ch = scanText[index]
                if ch == "{" || ch == "[" {
                    let atBoundary = index == scanText.startIndex || scanText[scanText.index(before: index)].isWhitespace
                    if atBoundary {
                        attempts += 1
                        if let end = matchingBracketEnd(in: scanText, from: index),
                           let obj = decode(String(scanText[index...end])) {
                            parsed = obj
                            break
                        }
                    }
                }
                index = scanText.index(after: index)
            }
        }
        guard let obj = parsed else { return nil }

        let rawItems: [[String: Any]]
        if let dict = obj as? [String: Any] {
            guard let array = dict["items"] as? [Any] else { return nil }
            rawItems = array.compactMap { $0 as? [String: Any] }
        } else if let array = obj as? [Any] {
            rawItems = array.compactMap { $0 as? [String: Any] }
        } else {
            return nil
        }

        return rawItems.enumerated().compactMap { index, dict in
            let title = (dict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty else { return nil }
            let subtitle = dict["subtitle"] as? String ?? ""
            let arg: String
            if let s = dict["arg"] as? String {
                arg = s
            } else if let b = dict["arg"] as? Bool {
                arg = b ? "true" : "false"
            } else if let n = dict["arg"] as? NSNumber {
                arg = n.stringValue
            } else {
                arg = ""
            }
            let valid = parseJSONBool(dict["valid"]) ?? true
            var pronunciation: String?
            if let mods = dict["mods"] as? [String: Any] {
                for key in ["cmd", "alt", "shift", "ctrl", "fn"] {
                    guard let mod = mods[key] as? [String: Any],
                          let speakArg = mod["arg"] as? String,
                          !speakArg.isEmpty else { continue }
                    if let modValid = parseJSONBool(mod["valid"]), !modValid { continue }
                    let subtitle = mod["subtitle"] as? String ?? ""
                    if subtitle.contains("🔊") || subtitle.contains("📣") || subtitle.contains("发音") || subtitle.contains("读音") {
                        pronunciation = speakArg
                        break
                    }
                }
            }
            var iconPath: String?
            if let rawIcon = (dict["icon"] as? [String: Any])?["path"] as? String, !rawIcon.isEmpty {
                if !workflow.sourcePath.isEmpty {
                    // 图标必须落在工作流真实目录内，防止符号链接或相对路径越界
                    iconPath = WorkflowImporter.resolveSafePath(rawIcon, within: workflow.sourcePath)
                } else {
                    let expanded = (rawIcon as NSString).expandingTildeInPath
                    iconPath = expanded.hasPrefix("/") ? expanded : nil
                }
            }
            if arg.hasPrefix("~"),
               let pronunciation, !pronunciation.isEmpty,
               subtitle.contains("发音") || subtitle.contains("读音") {
                return SearchItem(
                    id: "wfr:\(workflow.id.uuidString):\(index):\(title)",
                    title: title,
                    subtitle: subtitle.isEmpty ? "点击喇叭或 ⌥⏎ 听发音" : subtitle,
                    category: .workflow,
                    badge: valid ? "音标" : "不可用",
                    iconPath: iconPath,
                    symbolName: "speaker.wave.2.fill",
                    score: 0,
                    payload: .workflowPronunciation(
                        workflow: workflow,
                        text: String(arg.dropFirst()),
                        pronunciation: pronunciation
                    )
                )
            }
            return SearchItem(
                id: "wfr:\(workflow.id.uuidString):\(index):\(title)",
                title: title,
                subtitle: subtitle,
                category: .workflow,
                badge: valid ? (workflow.keyword.isEmpty ? "结果" : workflow.keyword) : "不可用",
                iconPath: iconPath,
                symbolName: "arrow.triangle.branch",
                score: 0,
                payload: .workflowResult(workflow: workflow, arg: arg, valid: valid, pronunciation: pronunciation)
            )
        }
    }

    private static func matchingBracketEnd(in text: String, from start: String.Index) -> String.Index? {
        let first = text[start]
        guard first == "{" || first == "[" else { return nil }
        var stack: [Character] = []
        var inString = false
        var escaped = false
        var index = start
        while index < text.endIndex {
            let ch = text[index]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else if ch == "\"" {
                inString = true
            } else if ch == "{" {
                stack.append("}")
            } else if ch == "[" {
                stack.append("]")
            } else if ch == "}" || ch == "]" {
                guard stack.last == ch else { return nil }
                stack.removeLast()
                if stack.isEmpty { return index }
            }
            index = text.index(after: index)
        }
        return nil
    }

    private static func parseJSONBool(_ value: Any?) -> Bool? {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        if let s = value as? String {
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1", "yes", "on": return true
            case "false", "0", "no", "off": return false
            default: return nil
            }
        }
        return nil
    }

    private func lookupDictionary(_ word: String) -> String? {
        let range = CFRange(location: 0, length: word.utf16.count)
        guard let cfDef = DCSCopyTextDefinition(nil, word as CFString, range) else { return nil }
        return cfDef.takeRetainedValue() as String
    }
}
