import Foundation

/// 负责设置、剪贴板、片段、工作流、使用频率的本地 JSON 持久化
public final class SettingsStore: ObservableObject {
    public static let shared = SettingsStore()

    @Published public var settings: AppSettings {
        didSet { save(settings, to: settingsURL) }
    }
    @Published public var webEngines: [WebSearchEngine] {
        didSet { save(webEngines, to: enginesURL) }
    }
    @Published public var snippets: [Snippet] {
        didSet { save(snippets, to: snippetsURL) }
    }
    @Published public var workflows: [WorkflowItem] {
        didSet { save(workflows, to: workflowsURL) }
    }
    @Published public var skillHistory: [SkillRunRecord] {
        didSet { save(skillHistory, to: skillHistoryURL) }
    }
    @Published public var pinnedSkillPaths: Set<String> {
        didSet { save(Array(pinnedSkillPaths), to: pinnedSkillsURL) }
    }
    @Published public var usageCounts: [String: Int] {
        didSet { save(usageCounts, to: usageURL) }
    }

    public let baseDirectory: URL
    public var clipboardFileURL: URL { baseDirectory.appendingPathComponent("clipboard.json") }
    private var settingsURL: URL { baseDirectory.appendingPathComponent("settings.json") }
    private var enginesURL: URL { baseDirectory.appendingPathComponent("web_engines.json") }
    private var snippetsURL: URL { baseDirectory.appendingPathComponent("snippets.json") }
    private var workflowsURL: URL { baseDirectory.appendingPathComponent("workflows.json") }
    private var skillHistoryURL: URL { baseDirectory.appendingPathComponent("skill_history.json") }
    private var pinnedSkillsURL: URL { baseDirectory.appendingPathComponent("pinned_skills.json") }
    private var usageURL: URL { baseDirectory.appendingPathComponent("usage.json") }

    private let ioQueue = DispatchQueue(label: "com.velo.store.io", qos: .utility)
    private let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return enc
    }()

    private let decoder: JSONDecoder = {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }()

    public init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.baseDirectory = appSupport.appendingPathComponent("Velo", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.baseDirectory, withIntermediateDirectories: true)

        self.settings = AppSettings()
        self.webEngines = WebSearchEngine.defaults
        self.snippets = Snippet.defaults
        self.workflows = []
        self.skillHistory = []
        self.pinnedSkillPaths = []
        self.usageCounts = [:]

        self.settings = load(AppSettings.self, from: settingsURL) ?? AppSettings()
        self.webEngines = load([WebSearchEngine].self, from: enginesURL) ?? WebSearchEngine.defaults
        self.snippets = load([Snippet].self, from: snippetsURL) ?? Snippet.defaults
        self.workflows = load([WorkflowItem].self, from: workflowsURL) ?? []
        self.skillHistory = load([SkillRunRecord].self, from: skillHistoryURL) ?? []
        self.pinnedSkillPaths = Set(load([String].self, from: pinnedSkillsURL) ?? [])
        self.usageCounts = load([String: Int].self, from: usageURL) ?? [:]
    }

    public func recordUsage(for key: String) {
        usageCounts[key, default: 0] += 1
    }

    public func usageBoost(for key: String) -> Double {
        let count = usageCounts[key, default: 0]
        guard count > 0 else { return 0 }
        return min(35.0, log2(Double(count) + 1.0) * 8.0)
    }

    public func addSkillRecord(_ record: SkillRunRecord) {
        skillHistory.insert(record, at: 0)
        if skillHistory.count > 100 {
            skillHistory = Array(skillHistory.prefix(100))
        }
    }

    public func togglePinSkill(_ path: String) {
        if pinnedSkillPaths.contains(path) {
            pinnedSkillPaths.remove(path)
        } else {
            pinnedSkillPaths.insert(path)
        }
    }

    public func loadClipboard() -> [ClipboardEntry] {
        load([ClipboardEntry].self, from: clipboardFileURL) ?? []
    }

    public func saveClipboard(_ entries: [ClipboardEntry]) {
        save(entries, to: clipboardFileURL)
    }

    private func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            backupCorruptFile(at: url)
            return nil
        }
    }

    private func backupCorruptFile(at url: URL) {
        let fm = FileManager.default
        let backup = url.appendingPathExtension("bak-\(Int(Date().timeIntervalSince1970))")
        try? fm.copyItem(at: url, to: backup)
    }

    private func save<T: Encodable>(_ value: T, to url: URL) {
        let encoder = self.encoder
        ioQueue.async {
            guard let data = try? encoder.encode(value) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }
}
