import Foundation
import AppKit
import CryptoKit

/// 启动器主题风格
public enum ThemeStyle: String, Codable, CaseIterable, Identifiable {
    case obsidian = "obsidian"
    case crystal = "crystal"
    case terminal = "terminal"
    case emerald = "emerald"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .obsidian: return "暗夜毛玻璃"
        case .crystal: return "纯净浅色"
        case .terminal: return "极客终端"
        case .emerald: return "翡翠森林"
        }
    }
}

/// 搜索结果分类
public enum SearchCategory: String, Codable, CaseIterable {
    case skill
    case app
    case calculator
    case clipboard
    case snippet
    case file
    case command
    case web
    case workflow
    case shell
    case process
    case dictionary

    public var displayName: String {
        switch self {
        case .skill: return "Skill"
        case .app: return "应用"
        case .calculator: return "计算"
        case .clipboard: return "剪贴板"
        case .snippet: return "片段"
        case .file: return "文件"
        case .command: return "系统"
        case .web: return "网页"
        case .workflow: return "工作流"
        case .shell: return "终端"
        case .process: return "进程"
        case .dictionary: return "词典"
        }
    }

    public var symbolName: String {
        switch self {
        case .skill: return "sparkles"
        case .app: return "app.fill"
        case .calculator: return "function"
        case .clipboard: return "doc.on.clipboard"
        case .snippet: return "text.insert"
        case .file: return "doc.fill"
        case .command: return "gearshape.fill"
        case .web: return "globe"
        case .workflow: return "arrow.triangle.branch"
        case .shell: return "terminal.fill"
        case .process: return "cpu"
        case .dictionary: return "book.closed.fill"
        }
    }
}

/// 快捷键配置（Carbon keyCode + modifiers，或 modifier 双击如双击 ⌘）
public struct HotKeyConfig: Codable, Equatable {
    public var keyCode: UInt32
    public var modifiers: UInt32
    public var displayText: String
    public var isDoubleTapModifier: Bool

    public init(keyCode: UInt32, modifiers: UInt32, displayText: String, isDoubleTapModifier: Bool = false) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.displayText = displayText
        self.isDoubleTapModifier = isDoubleTapModifier
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.keyCode = try container.decode(UInt32.self, forKey: .keyCode)
        self.modifiers = try container.decode(UInt32.self, forKey: .modifiers)
        self.displayText = try container.decode(String.self, forKey: .displayText)
        self.isDoubleTapModifier = try container.decodeIfPresent(Bool.self, forKey: .isDoubleTapModifier) ?? false
    }

    /// 默认主热键 ⌥Space
    public static let defaultMain = HotKeyConfig(keyCode: 49, modifiers: 2048, displayText: "⌥Space")
    /// 双击 ⌘（与本机 Alfred 5 一致）
    public static let doubleTapCommand = HotKeyConfig(keyCode: 0, modifiers: 256, displayText: "双击 ⌘", isDoubleTapModifier: true)
    /// 默认剪贴板热键 ⌥⌘V
    public static let defaultClipboard = HotKeyConfig(keyCode: 9, modifiers: 256 + 2048, displayText: "⌥⌘V")
}

/// 自定义网页搜索引擎
public struct WebSearchEngine: Codable, Identifiable, Equatable {
    public var id: UUID
    public var keyword: String
    public var name: String
    public var urlTemplate: String
    public var symbolName: String
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        keyword: String,
        name: String,
        urlTemplate: String,
        symbolName: String = "magnifyingglass",
        isEnabled: Bool = true
    ) {
        self.id = id
        self.keyword = keyword
        self.name = name
        self.urlTemplate = urlTemplate
        self.symbolName = symbolName
        self.isEnabled = isEnabled
    }

    public static let defaults: [WebSearchEngine] = [
        WebSearchEngine(keyword: "g", name: "Google 搜索", urlTemplate: "https://www.google.com/search?q={query}", symbolName: "globe"),
        WebSearchEngine(keyword: "bd", name: "百度搜索", urlTemplate: "https://www.baidu.com/s?wd={query}", symbolName: "magnifyingglass.circle"),
        WebSearchEngine(keyword: "gh", name: "GitHub 搜索", urlTemplate: "https://github.com/search?q={query}", symbolName: "chevron.left.forwardslash.chevron.right"),
        WebSearchEngine(keyword: "so", name: "StackOverflow", urlTemplate: "https://stackoverflow.com/search?q={query}", symbolName: "questionmark.circle"),
        WebSearchEngine(keyword: "zh", name: "知乎搜索", urlTemplate: "https://www.zhihu.com/search?type=content&q={query}", symbolName: "text.bubble"),
        WebSearchEngine(keyword: "b", name: "B站搜索", urlTemplate: "https://search.bilibili.com/all?keyword={query}", symbolName: "play.rectangle"),
        WebSearchEngine(keyword: "yt", name: "YouTube 搜索", urlTemplate: "https://www.youtube.com/results?search_query={query}", symbolName: "play.circle")
    ]
}

/// 文本片段（支持动态占位符）
public struct Snippet: Codable, Identifiable, Equatable {
    public var id: UUID
    public var keyword: String
    public var title: String
    public var content: String
    public var category: String
    public var autoPaste: Bool

    public init(
        id: UUID = UUID(),
        keyword: String,
        title: String,
        content: String,
        category: String = "通用",
        autoPaste: Bool = true
    ) {
        self.id = id
        self.keyword = keyword
        self.title = title
        self.content = content
        self.category = category
        self.autoPaste = autoPaste
    }

    public static let defaults: [Snippet] = [
        Snippet(keyword: "date", title: "当前日期", content: "{date}", category: "时间"),
        Snippet(keyword: "time", title: "当前时间", content: "{time}", category: "时间"),
        Snippet(keyword: "dt", title: "完整日期时间", content: "{datetime}", category: "时间"),
        Snippet(keyword: "uuid", title: "生成 UUID", content: "{uuid}", category: "开发"),
        Snippet(keyword: "ts", title: "Unix 时间戳（秒）", content: "{timestamp}", category: "开发"),
        Snippet(keyword: "tsms", title: "Unix 时间戳（毫秒）", content: "{timestamp_ms}", category: "开发")
    ]
}

/// 剪贴板记录类型
public enum ClipboardKind: String, Codable {
    case text
    case url
    case color
    case code
    case image
    case file
}

/// 剪贴板历史条目
public struct ClipboardEntry: Codable, Identifiable, Equatable {
    public var id: UUID
    public var content: String
    public var kind: ClipboardKind
    public var sourceApp: String
    public var createdAt: Date
    public var isPinned: Bool
    public var imagePath: String?
    public var filePaths: [String]?

    public init(
        id: UUID = UUID(),
        content: String,
        kind: ClipboardKind,
        sourceApp: String = "",
        createdAt: Date = Date(),
        isPinned: Bool = false,
        imagePath: String? = nil,
        filePaths: [String]? = nil
    ) {
        self.id = id
        self.content = content
        self.kind = kind
        self.sourceApp = sourceApp
        self.createdAt = createdAt
        self.isPinned = isPinned
        self.imagePath = imagePath
        self.filePaths = filePaths
    }
}

/// Skill 可执行脚本及子命令描述
public struct SkillScript: Identifiable, Hashable {
    public var id: String { path }
    public var name: String
    public var path: String
    public var runtime: String
    public var subcommands: [String]
    public var hint: String

    public init(name: String, path: String, runtime: String, subcommands: [String] = [], hint: String = "") {
        self.name = name
        self.path = path
        self.runtime = runtime
        self.subcommands = subcommands
        self.hint = hint
    }
}

/// 本机发现的 AI Skill 信息
public struct SkillInfo: Identifiable, Hashable {
    public var id: String { path }
    public var name: String
    public var description: String
    public var path: String
    public var directoryPath: String
    public var sourceLabel: String
    public var body: String
    public var allowedTools: String
    public var scripts: [SkillScript]
    public var references: [String]

    public init(
        name: String,
        description: String,
        path: String,
        directoryPath: String,
        sourceLabel: String,
        body: String,
        allowedTools: String = "",
        scripts: [SkillScript] = [],
        references: [String] = []
    ) {
        self.name = name
        self.description = description
        self.path = path
        self.directoryPath = directoryPath
        self.sourceLabel = sourceLabel
        self.body = body
        self.allowedTools = allowedTools
        self.scripts = scripts
        self.references = references
    }

    public var hasScripts: Bool { !scripts.isEmpty }
}

/// Skill 运行历史记录
public struct SkillRunRecord: Codable, Identifiable, Equatable {
    public var id: UUID
    public var skillName: String
    public var command: String
    public var outputPreview: String
    public var exitCode: Int32
    public var durationMs: Int
    public var executedAt: Date

    public init(
        id: UUID = UUID(),
        skillName: String,
        command: String,
        outputPreview: String,
        exitCode: Int32,
        durationMs: Int,
        executedAt: Date = Date()
    ) {
        self.id = id
        self.skillName = skillName
        self.command = command
        self.outputPreview = outputPreview
        self.exitCode = exitCode
        self.durationMs = durationMs
        self.executedAt = executedAt
    }
}

/// 工作流条目（支持自定义与从 Alfred 5 workflow 导入）
public struct WorkflowItem: Codable, Identifiable, Equatable {
    public var id: UUID
    public var bundleId: String
    public var name: String
    public var keyword: String
    public var description: String
    public var script: String
    public var shell: String
    public var isScriptFilter: Bool
    public var sourcePath: String
    public var isEnabled: Bool
    public var actionScript: String?
    public var variables: [String: String]?
    public var version: String?

    public init(
        id: UUID = UUID(),
        bundleId: String = "",
        name: String,
        keyword: String,
        description: String = "",
        script: String,
        shell: String = "/bin/zsh",
        isScriptFilter: Bool = false,
        sourcePath: String = "",
        isEnabled: Bool = true,
        actionScript: String? = nil,
        variables: [String: String]? = nil,
        version: String? = nil
    ) {
        self.id = id
        self.bundleId = bundleId
        self.name = name
        self.keyword = keyword
        self.description = description
        self.script = script
        self.shell = shell
        self.isScriptFilter = isScriptFilter
        self.sourcePath = sourcePath
        self.isEnabled = isEnabled
        self.actionScript = actionScript
        self.variables = variables
        self.version = version
    }

    private enum CodingKeys: String, CodingKey {
        case id, bundleId, name, keyword, description, script, shell
        case isScriptFilter, sourcePath, isEnabled, actionScript, variables, version
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedID = try c.decodeIfPresent(UUID.self, forKey: .id)
        self.bundleId = try c.decodeIfPresent(String.self, forKey: .bundleId) ?? ""
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.keyword = try c.decodeIfPresent(String.self, forKey: .keyword) ?? ""
        self.description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        self.script = try c.decodeIfPresent(String.self, forKey: .script) ?? ""
        self.shell = try c.decodeIfPresent(String.self, forKey: .shell) ?? "/bin/zsh"
        self.isScriptFilter = try c.decodeIfPresent(Bool.self, forKey: .isScriptFilter) ?? false
        self.sourcePath = try c.decodeIfPresent(String.self, forKey: .sourcePath) ?? ""
        self.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.actionScript = try c.decodeIfPresent(String.self, forKey: .actionScript)
        self.variables = try c.decodeIfPresent([String: String].self, forKey: .variables)
        self.version = try c.decodeIfPresent(String.self, forKey: .version)
        self.id = decodedID ?? Self.stableUUID(for: [bundleId, keyword, name, sourcePath].joined(separator: "|"))
    }

    /// 缺失 id 的旧数据用内容哈希生成稳定 UUID，避免每次重启丢失使用统计
    private static func stableUUID(for seed: String) -> UUID {
        let digest = Array(SHA256.hash(data: Data(seed.utf8)).prefix(16))
        let bytes: [UInt8] = [
            digest[0], digest[1], digest[2], digest[3],
            digest[4], digest[5], (digest[6] & 0x0F) | 0x40, digest[7],
            (digest[8] & 0x3F) | 0x80, digest[9], digest[10], digest[11],
            digest[12], digest[13], digest[14], digest[15]
        ]
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

/// 检测到的本地 AI CLI 工具
public struct DetectedAICLI: Identifiable, Hashable, Codable {
    public var id: String { command }
    public var name: String
    public var command: String
    public var argumentTemplate: String

    public init(name: String, command: String, argumentTemplate: String) {
        self.name = name
        self.command = command
        self.argumentTemplate = argumentTemplate
    }
}

/// 全局应用设置
public struct AppSettings: Codable, Equatable {
    public var mainHotKey: HotKeyConfig
    public var clipboardHotKey: HotKeyConfig
    public var theme: ThemeStyle
    public var maxClipboardItems: Int
    public var clipboardEnabled: Bool
    public var autoPasteOnSelect: Bool
    public var skillDirectories: [String]
    public var preferredAICLI: String
    public var customAICLITemplate: String
    public var launchAtLogin: Bool
    public var showPreviewPane: Bool
    public var projectDirectories: [String]
    public var projectEditorApp: String
    public var skillDirectoryDefaultsVersion: Int

    public init(
        mainHotKey: HotKeyConfig = .defaultMain,
        clipboardHotKey: HotKeyConfig = .defaultClipboard,
        theme: ThemeStyle = .obsidian,
        maxClipboardItems: Int = 300,
        clipboardEnabled: Bool = true,
        autoPasteOnSelect: Bool = true,
        skillDirectories: [String] = AppSettings.defaultSkillDirectories,
        preferredAICLI: String = "",
        customAICLITemplate: String = "",
        launchAtLogin: Bool = false,
        showPreviewPane: Bool = true,
        projectDirectories: [String] = AppSettings.defaultProjectDirectories,
        projectEditorApp: String = AppSettings.defaultProjectEditorApp,
        skillDirectoryDefaultsVersion: Int = AppSettings.currentSkillDirectoryDefaultsVersion
    ) {
        self.mainHotKey = mainHotKey
        self.clipboardHotKey = clipboardHotKey
        self.theme = theme
        self.maxClipboardItems = maxClipboardItems
        self.clipboardEnabled = clipboardEnabled
        self.autoPasteOnSelect = autoPasteOnSelect
        self.skillDirectories = skillDirectories
        self.preferredAICLI = preferredAICLI
        self.customAICLITemplate = customAICLITemplate
        self.launchAtLogin = launchAtLogin
        self.showPreviewPane = showPreviewPane
        self.projectDirectories = projectDirectories
        self.projectEditorApp = projectEditorApp
        self.skillDirectoryDefaultsVersion = skillDirectoryDefaultsVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.mainHotKey = try c.decodeIfPresent(HotKeyConfig.self, forKey: .mainHotKey) ?? .defaultMain
        self.clipboardHotKey = try c.decodeIfPresent(HotKeyConfig.self, forKey: .clipboardHotKey) ?? .defaultClipboard
        self.theme = try c.decodeIfPresent(ThemeStyle.self, forKey: .theme) ?? .obsidian
        self.maxClipboardItems = try c.decodeIfPresent(Int.self, forKey: .maxClipboardItems) ?? 300
        self.clipboardEnabled = try c.decodeIfPresent(Bool.self, forKey: .clipboardEnabled) ?? true
        self.autoPasteOnSelect = try c.decodeIfPresent(Bool.self, forKey: .autoPasteOnSelect) ?? true
        var dirs = try c.decodeIfPresent([String].self, forKey: .skillDirectories) ?? AppSettings.defaultSkillDirectories
        let defaultsVersion = try c.decodeIfPresent(Int.self, forKey: .skillDirectoryDefaultsVersion) ?? 1
        if defaultsVersion < AppSettings.currentSkillDirectoryDefaultsVersion {
            // 旧版本配置补齐新增的常见 Skill 目录，保留已有顺序与自定义目录
            for dir in AppSettings.defaultSkillDirectories where !dirs.contains(dir) {
                dirs.append(dir)
            }
        }
        self.skillDirectories = dirs
        self.skillDirectoryDefaultsVersion = AppSettings.currentSkillDirectoryDefaultsVersion
        self.preferredAICLI = try c.decodeIfPresent(String.self, forKey: .preferredAICLI) ?? ""
        self.customAICLITemplate = try c.decodeIfPresent(String.self, forKey: .customAICLITemplate) ?? ""
        self.launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        self.showPreviewPane = try c.decodeIfPresent(Bool.self, forKey: .showPreviewPane) ?? true
        self.projectDirectories = try c.decodeIfPresent([String].self, forKey: .projectDirectories) ?? AppSettings.defaultProjectDirectories
        self.projectEditorApp = try c.decodeIfPresent(String.self, forKey: .projectEditorApp) ?? AppSettings.defaultProjectEditorApp
    }

    public static var defaultProjectDirectories: [String] {
        [
            "~/Developer",
            "~/Projects"
        ]
    }

    /// 自动探测本机常见编辑器，未安装时返回空（使用系统默认应用打开）
    public static var defaultProjectEditorApp: String {
        let candidates = [
            "/Applications/Visual Studio Code.app",
            "/Applications/Cursor.app",
            "/Applications/Zed.app",
            "/Applications/Sublime Text.app",
            "/Applications/Xcode.app"
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0) } ?? ""
    }

    public static let currentSkillDirectoryDefaultsVersion = 2

    public static var defaultSkillDirectories: [String] {
        [
            "~/.gemini/config/skills",
            "~/.agents/skills",
            "~/.gemini/antigravity/builtin/skills",
            "~/.claude/skills",
            "~/.codex/skills",
            "~/.cursor/skills",
            "~/.codebuddy/skills",
            "~/.workbuddy/skills",
            "~/.trae-cn/skills",
            "~/.copilot/skills",
            "~/.qoder/skills",
            "~/.dsh/skills",
            "~/.gemini/antigravity-ide/skills",
            "~/.gemini/antigravity/skills"
        ]
    }
}

/// 搜索结果附带的结构化详情载荷
public enum SearchPayload {
    case app(path: String, bundleId: String)
    case skill(SkillInfo, initialArg: String)
    case calculator(expression: String, result: String, detailLines: [(String, String)])
    case clipboard(ClipboardEntry)
    case snippet(Snippet, expandedPreview: String)
    case file(path: String, isDirectory: Bool)
    case command(commandId: String, requiresConfirm: Bool)
    case web(url: String, engineName: String)
    case workflow(WorkflowItem, arg: String)
    case workflowResult(workflow: WorkflowItem, arg: String, valid: Bool, pronunciation: String?)
    case workflowPronunciation(workflow: WorkflowItem, text: String, pronunciation: String)
    case shell(command: String)
    case process(pid: Int32, name: String, cpu: String, memory: String)
    case dictionary(word: String, definition: String)
    case project(name: String, path: String, editorApp: String)
}

/// 统一搜索结果项
public struct SearchItem: Identifiable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let category: SearchCategory
    public let badge: String
    public let iconPath: String?
    public let symbolName: String
    public let score: Double
    public let payload: SearchPayload

    public init(
        id: String,
        title: String,
        subtitle: String,
        category: SearchCategory,
        badge: String = "",
        iconPath: String? = nil,
        symbolName: String? = nil,
        score: Double = 0,
        payload: SearchPayload
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.badge = badge
        self.iconPath = iconPath
        self.symbolName = symbolName ?? category.symbolName
        self.score = score
        self.payload = payload
    }
}

/// ⌘K 动作菜单项
public struct ActionItem: Identifiable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let symbolName: String
    public let shortcutHint: String
    public let isDestructive: Bool
    public let handler: () -> Void

    public init(
        id: String = UUID().uuidString,
        title: String,
        subtitle: String = "",
        symbolName: String,
        shortcutHint: String = "",
        isDestructive: Bool = false,
        handler: @escaping () -> Void
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.symbolName = symbolName
        self.shortcutHint = shortcutHint
        self.isDestructive = isDestructive
        self.handler = handler
    }
}
