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
        if trimmed.hasPrefix("~/") || trimmed == "~" { return true }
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

    public func search(rawQuery: String, forcedMode: SearchMode = .all) -> (mode: SearchMode, items: [SearchItem]) {
        let rawTrimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        // 显式强制模式（例如快捷键 ⌥⌘V 进入剪贴板历史）
        if forcedMode == .clipboard {
            return (.clipboard, clipboardItems(query: rawTrimmed))
        }
        if forcedMode == .skills {
            return (.skills, skillItems(query: Self.normalizedSkillsQuery(rawTrimmed), boost: 120))
        }

        // ! 前缀：绕过关键字模式，强制走综合检索（避免 code / sk / def 等前缀冲突）
        let forceFuzzy = rawTrimmed.hasPrefix("!") && rawTrimmed.count > 1
        let trimmed = forceFuzzy
            ? String(rawTrimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            : rawTrimmed

        if !forceFuzzy {
            // 空查询展示高价值首页：置顶/常用 Skills + 常用应用 + 快捷入口
            if trimmed.isEmpty {
                return (.all, homeItems())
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

            if trimmed.hasPrefix("/") {
                let content = String(trimmed.dropFirst())
                let parts = content.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
                let nameQuery = parts.first.map(String.init) ?? ""
                let arg = parts.count > 1 ? String(parts[1]) : ""
                return (.skills, skillItems(query: nameQuery, initialArg: arg, boost: 140))
            }

            let lower = trimmed.lowercased()
            if lower == "sk" || lower.hasPrefix("sk ") {
                let q = lower == "sk" ? "" : String(trimmed.dropFirst(3))
                return (.skills, skillItems(query: q, boost: 140))
            }

            if lower == "cb" || lower.hasPrefix("cb ") {
                let q = lower == "cb" ? "" : String(trimmed.dropFirst(3))
                return (.clipboard, clipboardItems(query: q))
            }

            if lower == "sn" || lower.hasPrefix("sn ") {
                let q = lower == "sn" ? "" : String(trimmed.dropFirst(3))
                return (.snippets, snippetItems(query: q))
            }

            if lower == "code" || lower.hasPrefix("code ") {
                let q = lower == "code" ? "" : String(trimmed.dropFirst(5))
                return (.projects, projectItems(query: q))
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

            if trimmed.hasPrefix("~/") || trimmed.hasPrefix("/") || trimmed == "~" {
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
            return (.all, homeItems())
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
                for engine in store.webEngines where engine.isEnabled && engine.keyword.lowercased() == kw {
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
        for wf in store.workflows where wf.isEnabled {
            let kw = wf.keyword.lowercased()
            if lower == kw || lower.hasPrefix(kw + " ") {
                let arg = lower == kw ? "" : String(trimmed.dropFirst(wf.keyword.count + 1))
                results.append(SearchItem(
                    id: "wf:\(wf.id)",
                    title: wf.name,
                    subtitle: wf.description.isEmpty ? "工作流 · \(wf.keyword)" : wf.description,
                    category: .workflow,
                    badge: wf.isScriptFilter ? "Script Filter" : "Workflow",
                    score: 210 + store.usageBoost(for: "wf:\(wf.id)"),
                    payload: .workflow(wf, arg: arg)
                ))
            } else if let s = FuzzyMatcher.score(query: trimmed, target: wf.name, aliases: [wf.keyword, wf.description]) {
                results.append(SearchItem(
                    id: "wf:\(wf.id)",
                    title: wf.name,
                    subtitle: wf.description,
                    category: .workflow,
                    badge: wf.keyword,
                    score: s + store.usageBoost(for: "wf:\(wf.id)"),
                    payload: .workflow(wf, arg: "")
                ))
            }
        }

        // 5. Skills（高优先级超越 Alfred！）
        results.append(contentsOf: skillItems(query: trimmed, boost: 18))

        // 6. 本机应用（支持中文拼音全拼/首字母）
        for app in appScanner.apps {
            if let s = FuzzyMatcher.score(query: trimmed, target: app.localizedName, aliases: app.aliases) {
                let boost = store.usageBoost(for: "app:\(app.bundleId.isEmpty ? app.path : app.bundleId)")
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
                    score: s + store.usageBoost(for: "cmd:\(cmd.id)") + 4,
                    payload: .command(commandId: cmd.id, requiresConfirm: cmd.requiresConfirm)
                ))
            }
        }

        // 8. Snippets 片段
        let clipTop = clipboardManager.currentText()
        for sn in store.snippets {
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
        if let firstEngine = store.webEngines.first(where: { $0.isEnabled }) {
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

    private func homeItems() -> [SearchItem] {
        var items: [SearchItem] = []

        // 优先置顶与带脚本的 Skills
        let pinned = skillScanner.skills.filter { store.pinnedSkillPaths.contains($0.path) }
        let scripted = skillScanner.skills.filter { $0.hasScripts && !store.pinnedSkillPaths.contains($0.path) }
        let featuredSkills = (pinned + scripted).prefix(5)
        for skill in featuredSkills {
            let isPinned = store.pinnedSkillPaths.contains(skill.path)
            items.append(makeSkillItem(
                skill: skill,
                initialArg: "",
                score: isPinned ? 150 : 120,
                badge: isPinned ? "已置顶" : (skill.hasScripts ? "\(skill.scripts.count) 脚本" : skill.sourceLabel)
            ))
        }

        // 按使用频次排序的常用应用
        let frequentApps = appScanner.apps.compactMap { app -> (app: IndexedApp, count: Int)? in
            let key = "app:\(app.bundleId.isEmpty ? app.path : app.bundleId)"
            let count = store.usageCounts[key, default: 0]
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
            title: "浏览全部 Skills（\(skillScanner.skills.count) 个）",
            subtitle: "输入 / 或 sk 快速直达并运行本机 AI Skill",
            category: .skill,
            badge: "sk /",
            score: 90,
            payload: .command(commandId: "enter_skills", requiresConfirm: false)
        ))
        items.append(SearchItem(
            id: "shortcut:clipboard",
            title: "剪贴板历史（\(clipboardManager.entries.count) 条）",
            subtitle: "输入 cb 或按 \(store.settings.clipboardHotKey.displayText) 随时检索历史复制内容",
            category: .clipboard,
            badge: "cb",
            score: 85,
            payload: .command(commandId: "enter_clipboard", requiresConfirm: false)
        ))
        items.append(SearchItem(
            id: "shortcut:snippets",
            title: "文本片段 Snippets（\(store.snippets.count) 条）",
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
            subtitle: "输入 ~/ 或 / 浏览路径，find 关键词调用 Spotlight 搜索",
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

    private func skillItems(query: String, initialArg: String = "", boost: Double) -> [SearchItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var items: [SearchItem] = []
        for skill in skillScanner.skills {
            let isPinned = store.pinnedSkillPaths.contains(skill.path)
            let usage = store.usageBoost(for: "skill:\(skill.name)")
            if q.isEmpty {
                let s = (isPinned ? 60.0 : 0.0) + (skill.hasScripts ? 20.0 : 0.0) + usage + boost
                items.append(makeSkillItem(
                    skill: skill,
                    initialArg: initialArg,
                    score: s,
                    badge: isPinned ? "置顶" : (skill.hasScripts ? "可执行" : skill.sourceLabel)
                ))
            } else if let score = FuzzyMatcher.score(query: q, target: skill.name, aliases: [skill.description, skill.sourceLabel] + skill.scripts.map { $0.name }) {
                let final = score + boost + usage + (isPinned ? 22 : 0) + (skill.hasScripts ? 8 : 0)
                items.append(makeSkillItem(
                    skill: skill,
                    initialArg: initialArg,
                    score: final,
                    badge: skill.hasScripts ? "脚本·\(skill.scripts.count)" : skill.sourceLabel
                ))
            }
        }
        return items.sorted { $0.score > $1.score }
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

    private func clipboardItems(query: String) -> [SearchItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let df = RelativeDateTimeFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.unitsStyle = .short

        return clipboardManager.entries.compactMap { entry -> SearchItem? in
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

    private func snippetItems(query: String) -> [SearchItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let clipTop = clipboardManager.currentText()
        return store.snippets.compactMap { sn -> SearchItem? in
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

    private func projectItems(query: String) -> [SearchItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let editorApp = store.settings.projectEditorApp
        let editorName = ((editorApp as NSString).lastPathComponent as NSString).deletingPathExtension
        let fm = FileManager.default
        var items: [SearchItem] = []

        if q.isEmpty && fm.fileExists(atPath: editorApp) {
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

        for rawDir in store.settings.projectDirectories {
            let dir = (rawDir as NSString).expandingTildeInPath
            guard let children = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in children where !name.hasPrefix(".") {
                let full = (dir as NSString).appendingPathComponent(name)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue else { continue }

                let score: Double
                if q.isEmpty {
                    score = 100 + store.usageBoost(for: "proj:\(full)")
                } else if let s = FuzzyMatcher.score(query: q, target: name) {
                    score = s + store.usageBoost(for: "proj:\(full)")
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
            var index = trimmed.startIndex
            while index < trimmed.endIndex {
                let ch = trimmed[index]
                if ch == "{" || ch == "[" {
                    if let end = matchingBracketEnd(in: trimmed, from: index) {
                        parsed = decode(String(trimmed[index...end]))
                        if parsed != nil { break }
                    }
                }
                index = trimmed.index(after: index)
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
                let expanded = (rawIcon as NSString).expandingTildeInPath
                if expanded.hasPrefix("/") {
                    iconPath = expanded
                } else if !workflow.sourcePath.isEmpty {
                    iconPath = (workflow.sourcePath as NSString).appendingPathComponent(expanded)
                } else {
                    iconPath = expanded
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
