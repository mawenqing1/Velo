import Foundation

/// 负责设置、剪贴板、片段、工作流、使用频率的本地 JSON 持久化（含防抖合并、权限加固与退出 flush）
public final class SettingsStore: ObservableObject {
    public static let shared = SettingsStore()

    @Published public var settings: AppSettings {
        didSet { if !suppressSaves { scheduleSave(settings, to: settingsURL) } }
    }
    @Published public var webEngines: [WebSearchEngine] {
        didSet { if !suppressSaves { scheduleSave(webEngines, to: enginesURL) } }
    }
    @Published public var snippets: [Snippet] {
        didSet { if !suppressSaves { scheduleSave(snippets, to: snippetsURL) } }
    }
    @Published public var workflows: [WorkflowItem] {
        didSet { if !suppressSaves { scheduleSave(workflows, to: workflowsURL) } }
    }
    @Published public var skillHistory: [SkillRunRecord] {
        didSet { if !suppressSaves { scheduleSave(skillHistory, to: skillHistoryURL, sensitive: true) } }
    }
    @Published public var pinnedSkillPaths: Set<String> {
        didSet { if !suppressSaves { scheduleSave(Array(pinnedSkillPaths), to: pinnedSkillsURL) } }
    }
    @Published public var usageCounts: [String: Int] {
        didSet { if !suppressSaves { scheduleSave(usageCounts, to: usageURL) } }
    }

    public private(set) var lastError: String?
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
    private let pendingLock = NSLock()
    private var pendingWrites: [URL: (item: DispatchWorkItem, write: () -> Void)] = [:]
    private var suppressSaves = false

    private let prettyEncoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return enc
    }()

    private let compactEncoder: JSONEncoder = {
        let enc = JSONEncoder()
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
        try? FileManager.default.createDirectory(
            at: self.baseDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        self.settings = AppSettings()
        self.webEngines = WebSearchEngine.defaults
        self.snippets = Snippet.defaults
        self.workflows = []
        self.skillHistory = []
        self.pinnedSkillPaths = []
        self.usageCounts = [:]

        suppressSaves = true
        self.settings = load(AppSettings.self, from: settingsURL) ?? AppSettings()
        self.webEngines = load([WebSearchEngine].self, from: enginesURL) ?? WebSearchEngine.defaults
        self.snippets = load([Snippet].self, from: snippetsURL) ?? Snippet.defaults
        self.workflows = load([WorkflowItem].self, from: workflowsURL) ?? []
        self.skillHistory = load([SkillRunRecord].self, from: skillHistoryURL) ?? []
        self.pinnedSkillPaths = Set(load([String].self, from: pinnedSkillsURL) ?? [])
        self.usageCounts = load([String: Int].self, from: usageURL) ?? [:]
        suppressSaves = false
    }

    /// 批量更新并只触发一次写入
    public func batchUpdate(_ block: () -> Void) {
        suppressSaves = true
        block()
        suppressSaves = false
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
        var next = skillHistory
        next.insert(record, at: 0)
        if next.count > 100 {
            next = Array(next.prefix(100))
        }
        skillHistory = next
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
        scheduleSave(entries, to: clipboardFileURL, compact: true, sensitive: true, delay: 0.35)
    }

    /// 应用退出前同步落盘所有防抖写入任务
    public func flush() {
        pendingLock.lock()
        let pending = Array(pendingWrites.values)
        pendingWrites.removeAll()
        pendingLock.unlock()

        for entry in pending {
            entry.item.cancel()
        }
        ioQueue.sync {
            for entry in pending {
                entry.write()
            }
        }
    }

    private func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            let msg = "配置 \(url.lastPathComponent) 解析失败，已备份原文件并回退默认设置"
            lastError = msg
            backupCorruptFile(at: url)
            return nil
        }
    }

    private func backupCorruptFile(at url: URL) {
        let fm = FileManager.default
        let backup = url.appendingPathExtension("bak-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(6))")
        try? fm.copyItem(at: url, to: backup)
    }

    private func scheduleSave<T: Encodable>(
        _ value: T,
        to url: URL,
        compact: Bool = false,
        sensitive: Bool = false,
        delay: TimeInterval = 0.25
    ) {
        let encoder = compact ? compactEncoder : prettyEncoder
        let writeBlock: () -> Void = { [weak self] in
            do {
                let data = try encoder.encode(value)
                var mutableURL = url
                try data.write(to: mutableURL, options: .atomic)
                if sensitive {
                    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: mutableURL.path)
                    var rv = URLResourceValues()
                    rv.isExcludedFromBackup = true
                    try? mutableURL.setResourceValues(rv)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.lastError = "保存 \(url.lastPathComponent) 失败：\(error.localizedDescription)"
                }
            }
        }

        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingLock.lock()
            self.pendingWrites.removeValue(forKey: url)
            self.pendingLock.unlock()
            writeBlock()
        }

        pendingLock.lock()
        pendingWrites[url]?.item.cancel()
        pendingWrites[url] = (workItem, writeBlock)
        pendingLock.unlock()

        ioQueue.asyncAfter(deadline: .now() + delay, execute: workItem)
    }
}
