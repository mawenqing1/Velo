import Foundation
import AppKit
import Combine

/// 启动器核心状态机，协调检索、选中项、Skill 实时执行与动作菜单
public final class LauncherState: ObservableObject {
    @Published public var query = "" {
        didSet {
            if !suppressSearchUpdate {
                scheduleSearch(resetSelection: true)
            }
        }
    }
    @Published public var forcedMode: SearchMode = .all
    @Published public var activeMode: SearchMode = .all
    @Published public var results: [SearchItem] = []
    @Published public var selectedIndex = 0
    @Published public var showActionMenu = false
    @Published public var actionMenuIndex = 0
    @Published public var currentActions: [ActionItem] = []
    @Published public var toastMessage: String?
    @Published public var pendingConfirmItem: SearchItem?
    @Published public var isLoading = false
    @Published public var isScriptFilterLoading = false
    @Published public var scrollRequest = 0
    @Published public var scrollResetCounter = 0

    // Skill 右侧执行台交互状态
    @Published public var selectedSkillScriptPath = ""
    @Published public var skillArgsInput = ""
    @Published public var showOutputDrawer = false

    // 已扫描元数据供 UI 展示
    @Published public var allSkills: [SkillInfo] = []
    @Published public var detectedCLIs: [DetectedAICLI] = []
    @Published public var appCount = 0

    public let store: SettingsStore
    public let appScanner: AppScanner
    public let skillScanner: SkillScanner
    public let clipboardManager: ClipboardManager
    public let coordinator: SearchCoordinator
    public let runner: SkillRunner

    public var onHidePanel: (() -> Void)?
    public var onHidePanelForPaste: (() -> Void)?
    public var onOpenSettings: (() -> Void)?
    public var onFocusSearch: (() -> Void)?
    public var pendingConfirmHandler: (() -> Void)?
    public var searchFieldFocused = true
    public var pasteTargetApplication: NSRunningApplication?

    private var suppressSearchUpdate = false
    private var toastWorkItem: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()
    private let slowSearchQueue = DispatchQueue(label: "com.velo.search.slow", qos: .userInitiated, attributes: .concurrent)
    private let scriptFilterRunner = ScriptFilterRunner()
    private var searchGeneration = 0
    private var pendingSearchWork: DispatchWorkItem?
    private var lastIndexRefresh = Date()
    private var indexRefreshRemaining = 0
    private var indexRefreshGeneration = 0
    private var preparedWorkflowIDs = Set<String>()
    private var lastSyncedSkillPath: String?
    private var lastSyncedArg = ""
    private var liveWorkflowWorkItem: DispatchWorkItem?
    private var liveWorkflowID = UUID()

    public init(store: SettingsStore = .shared) {
        self.store = store
        self.appScanner = AppScanner()
        self.skillScanner = SkillScanner()
        self.clipboardManager = ClipboardManager(store: store)
        self.runner = SkillRunner()
        self.coordinator = SearchCoordinator(
            store: store,
            appScanner: appScanner,
            skillScanner: skillScanner,
            clipboardManager: clipboardManager
        )

        // 转发 runner / store / clipboard 变更以刷新界面
        runner.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        store.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        clipboardManager.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)

        refreshIndexes()
        clipboardManager.startMonitoring()
    }

    public var selectedItem: SearchItem? {
        guard !results.isEmpty, selectedIndex >= 0, selectedIndex < results.count else { return nil }
        return results[selectedIndex]
    }

    public var preferredCLI: DetectedAICLI? {
        if let found = detectedCLIs.first(where: { $0.command == store.settings.preferredAICLI }) {
            return found
        }
        return detectedCLIs.first
    }

    // MARK: - 索引

    public func refreshIndexes() {
        indexRefreshGeneration += 1
        let generation = indexRefreshGeneration
        lastIndexRefresh = Date()
        indexRefreshRemaining = 2
        appScanner.refresh { [weak self] apps in
            guard let self, self.indexRefreshGeneration == generation else { return }
            self.appCount = apps.count
            self.completeIndexRefresh(generation: generation)
        }
        skillScanner.refresh(directories: store.settings.skillDirectories) { [weak self] skills, clis in
            guard let self, self.indexRefreshGeneration == generation else { return }
            self.allSkills = skills
            self.detectedCLIs = clis
            if self.store.settings.preferredAICLI.isEmpty, let first = clis.first {
                self.store.settings.preferredAICLI = first.command
            }
            self.completeIndexRefresh(generation: generation)
        }
    }

    private func completeIndexRefresh(generation: Int) {
        guard indexRefreshGeneration == generation else { return }
        indexRefreshRemaining = max(0, indexRefreshRemaining - 1)
        guard indexRefreshRemaining == 0 else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty,
              forcedMode == .all,
              activeMode == .all,
              !isLoading,
              !isScriptFilterLoading,
              !showActionMenu,
              pendingConfirmItem == nil else { return }
        refreshResults(resetSelection: false)
    }

    public func refreshIndexesIfNeeded(maxAge: TimeInterval = 120) {
        if Date().timeIntervalSince(lastIndexRefresh) >= maxAge {
            refreshIndexes()
        }
    }

    public func prepareForHide() {
        cancelLiveWorkflow()
        cancelPendingConfirm()
        showActionMenu = false
    }

    public func shutdown() {
        cancelLiveWorkflow()
        cancelPendingConfirm()
        runner.cancel()
        clipboardManager.stopMonitoring()
        store.flush()
    }

    // MARK: - 面板生命周期

    public func prepareForShow(mode: SearchMode = .all, initialQuery: String = "") {
        pendingSearchWork?.cancel()
        pendingSearchWork = nil
        cancelLiveWorkflow()
        searchGeneration += 1
        showActionMenu = false
        actionMenuIndex = 0
        cancelPendingConfirm()
        toastWorkItem?.cancel()
        toastWorkItem = nil
        toastMessage = nil
        showOutputDrawer = false
        isLoading = false
        isScriptFilterLoading = false
        searchFieldFocused = true
        selectedIndex = 0
        selectedSkillScriptPath = ""
        skillArgsInput = ""
        lastSyncedSkillPath = nil
        lastSyncedArg = ""
        forcedMode = mode
        suppressSearchUpdate = true
        query = initialQuery
        suppressSearchUpdate = false
        scrollResetCounter += 1
        refreshResults(resetSelection: true)
        onFocusSearch?()
    }

    // MARK: - 检索调度

    private func scheduleSearch(resetSelection: Bool) {
        searchGeneration += 1
        let generation = searchGeneration
        pendingSearchWork?.cancel()
        pendingSearchWork = nil
        cancelLiveWorkflow()
        if pendingConfirmItem != nil {
            cancelPendingConfirm()
        }

        let q = query
        let mode = forcedMode
        let slow = SearchCoordinator.isSlowQuery(q, forcedMode: mode)
        isLoading = slow
        let delay: TimeInterval = slow ? 0.12 : 0.035

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.searchGeneration == generation else { return }
            if slow {
                let coordinator = self.coordinator
                let snapshot = coordinator.makeSnapshot()
                self.slowSearchQueue.async { [weak self] in
                    let outcome = coordinator.search(rawQuery: q, forcedMode: mode, snapshot: snapshot)
                    DispatchQueue.main.async {
                        guard let self, self.searchGeneration == generation else { return }
                        self.isLoading = false
                        self.applyOutcome(outcome, resetSelection: resetSelection)
                    }
                }
            } else {
                self.isLoading = false
                self.applyOutcome(self.coordinator.search(rawQuery: q, forcedMode: mode), resetSelection: resetSelection)
            }
        }
        pendingSearchWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    public func refreshResults(resetSelection: Bool = false) {
        searchGeneration += 1
        let generation = searchGeneration
        pendingSearchWork?.cancel()
        pendingSearchWork = nil
        cancelLiveWorkflow()
        let q = query
        let mode = forcedMode

        if SearchCoordinator.isSlowQuery(q, forcedMode: mode) {
            isLoading = true
            let coordinator = self.coordinator
            let snapshot = coordinator.makeSnapshot()
            slowSearchQueue.async { [weak self] in
                let outcome = coordinator.search(rawQuery: q, forcedMode: mode, snapshot: snapshot)
                DispatchQueue.main.async {
                    guard let self, self.searchGeneration == generation else { return }
                    self.isLoading = false
                    self.applyOutcome(outcome, resetSelection: resetSelection)
                }
            }
        } else {
            isLoading = false
            applyOutcome(coordinator.search(rawQuery: q, forcedMode: mode), resetSelection: resetSelection)
        }
    }

    private func applyOutcome(_ outcome: (mode: SearchMode, items: [SearchItem]), resetSelection: Bool) {
        activeMode = outcome.mode
        results = outcome.items
        if resetSelection || selectedIndex >= results.count {
            selectedIndex = 0
        }
        if resetSelection {
            scrollResetCounter += 1
        }
        syncSkillSelection()
        scheduleLiveScriptFilterIfNeeded()
    }

    /// 输入命中 Script Filter 关键字时自动防抖执行，实时刷新结果
    private func scheduleLiveScriptFilterIfNeeded() {
        liveWorkflowWorkItem?.cancel()
        liveWorkflowWorkItem = nil
        guard forcedMode == .all else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let mode = forcedMode
        let currentQuery = query
        for item in results {
            guard case .workflow(let wf, _) = item.payload, wf.isScriptFilter, wf.isEnabled else { continue }
            let keyword = wf.keyword.lowercased()
            let arg: String
            if lower == keyword {
                arg = ""
            } else if lower.hasPrefix(keyword + " ") {
                arg = String(trimmed.dropFirst(keyword.count + 1))
            } else {
                continue
            }
            guard !arg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let runID = UUID()
            liveWorkflowID = runID
            isScriptFilterLoading = true
            let work = DispatchWorkItem { [weak self] in
                guard let self,
                      self.liveWorkflowID == runID,
                      self.query == currentQuery,
                      self.forcedMode == mode else { return }
                self.executeScriptFilter(wf: wf, arg: arg, live: true, runID: runID)
            }
            liveWorkflowWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
            return
        }
    }

    private func cancelLiveWorkflow() {
        liveWorkflowWorkItem?.cancel()
        liveWorkflowWorkItem = nil
        liveWorkflowID = UUID()
        scriptFilterRunner.cancel()
        isScriptFilterLoading = false
    }

    private func executeScriptFilter(wf: WorkflowItem, arg: String, live: Bool, runID: UUID) {
        let startedQuery = query
        let startedMode = forcedMode
        let finalScript = SkillRunner.substituteWorkflowCommand(wf.script, query: arg, arg: arg)
        let environment = workflowEnvironment(for: wf)
        isScriptFilterLoading = true
        scriptFilterRunner.run(
            command: finalScript,
            shell: wf.shell,
            positionalArgs: [arg],
            environment: environment,
            workingDirectory: wf.sourcePath.isEmpty ? nil : wf.sourcePath,
            completion: { [weak self] code, stdout, stderr in
                guard let self,
                      self.liveWorkflowID == runID,
                      self.query == startedQuery,
                      self.forcedMode == startedMode else { return }
                self.liveWorkflowWorkItem = nil
                self.isScriptFilterLoading = false

                let cleanOutput = SkillRunner.stripANSI(stdout)
                let parsed = SearchCoordinator.parseScriptFilterItems(from: cleanOutput, workflow: wf)
                if let items = parsed, (code == 0 || !items.isEmpty) {
                    self.applyScriptFilterOutput(
                        items,
                        wf: wf,
                        sourceQuery: arg,
                        runID: runID,
                        startedQuery: startedQuery,
                        startedMode: startedMode
                    )
                    return
                }

                let errorText = [stderr, stdout]
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n")
                if YoudaoDictionaryService.isYoudaoWorkflow(wf) {
                    self.applyScriptFilterOutput(
                        [],
                        wf: wf,
                        sourceQuery: arg,
                        runID: runID,
                        startedQuery: startedQuery,
                        startedMode: startedMode,
                        failureFallback: (finalScript, errorText, code, live)
                    )
                } else {
                    self.handleScriptFilterFailure(wf: wf, command: finalScript, output: errorText, exitCode: code, live: live)
                }
            }
        )
    }

    private func handleScriptFilterFailure(wf: WorkflowItem, command: String, output: String, exitCode: Int32, live: Bool) {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if live {
            let firstLine = trimmed.split(separator: "\n").first.map(String.init) ?? "执行失败"
            showToast("「\(wf.name)」执行失败：\(String(firstLine.prefix(60)))")
        } else {
            let display = trimmed.isEmpty ? "工作流执行失败（退出码 \(exitCode)）" : trimmed
            runner.showExternalOutput(title: wf.name, command: command, output: display, exitCode: exitCode)
            showOutputDrawer = true
        }
    }

    private func applyScriptFilterOutput(
        _ items: [SearchItem],
        wf: WorkflowItem,
        sourceQuery: String,
        runID: UUID,
        startedQuery: String,
        startedMode: SearchMode,
        failureFallback: (command: String, output: String, exitCode: Int32, live: Bool)? = nil
    ) {
        showOutputDrawer = false
        activeMode = .workflow
        results = items
        selectedIndex = 0
        scrollResetCounter += 1
        syncSkillSelection()

        guard YoudaoDictionaryService.isYoudaoWorkflow(wf) else { return }
        let queryText = sourceQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !queryText.isEmpty else {
            if let fallback = failureFallback {
                handleScriptFilterFailure(wf: wf, command: fallback.command, output: fallback.output, exitCode: fallback.exitCode, live: fallback.live)
            }
            return
        }
        YoudaoDictionaryService.fetch(query: queryText) { [weak self] enrichment in
            guard let self,
                  self.liveWorkflowID == runID,
                  self.query == startedQuery,
                  self.forcedMode == startedMode else { return }
            if let enrichment, !enrichment.isEmpty {
                let merged = self.mergedWorkflowResults(
                    base: items,
                    enrichment: enrichment,
                    wf: wf,
                    sourceQuery: queryText
                )
                if !merged.isEmpty {
                    self.results = merged
                    if self.selectedIndex >= merged.count {
                        self.selectedIndex = 0
                    }
                    self.syncSkillSelection()
                    return
                }
            }
            if let fallback = failureFallback {
                self.handleScriptFilterFailure(
                    wf: wf,
                    command: fallback.command,
                    output: fallback.output,
                    exitCode: fallback.exitCode,
                    live: fallback.live
                )
            }
        }
    }

    private func mergedWorkflowResults(
        base: [SearchItem],
        enrichment: YoudaoDictionaryEnrichment,
        wf: WorkflowItem,
        sourceQuery: String
    ) -> [SearchItem] {
        var merged = base
        var usedIDs = Set(base.map { $0.id })
        let workflowID = wf.id.uuidString
        let iconPath = base.first?.iconPath

        // 有道开放接口限流时只返回错误项；词典数据可用则用词典结果兜底
        let nonErrorBase = base.filter { item in
            guard case .workflowResult(_, let arg, _, _) = item.payload else { return true }
            return !(arg == "Ooops..." || item.title.contains("翻译出错"))
        }
        if nonErrorBase.isEmpty && !enrichment.isEmpty && !enrichment.candidates.isEmpty {
            merged = []
            usedIDs = []
        } else if !nonErrorBase.isEmpty {
            merged = nonErrorBase
            usedIDs = Set(nonErrorBase.map { $0.id })
        }

        var baseArgs = Set<String>()
        for item in merged {
            if case .workflowResult(_, let arg, _, _) = item.payload {
                baseArgs.insert(arg.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            }
        }

        if let phonetic = enrichment.phonetic, !phonetic.isEmpty {
            let id = "wfr:\(workflowID):phonetic:\(sourceQuery)"
            if usedIDs.insert(id).inserted {
                merged.append(SearchItem(
                    id: id,
                    title: phonetic,
                    subtitle: "点击喇叭或 ⌥⏎ 听发音",
                    category: .workflow,
                    badge: "音标",
                    iconPath: iconPath,
                    symbolName: "speaker.wave.2.fill",
                    score: 0,
                    payload: .workflowPronunciation(
                        workflow: wf,
                        text: sourceQuery,
                        pronunciation: sourceQuery
                    )
                ))
            }
        }

        for (index, candidate) in enrichment.candidates.enumerated() {
            let value = candidate.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            if baseArgs.contains(value.lowercased()) { continue }
            let id = "wfr:\(workflowID):dict:\(index):\(value)"
            guard usedIDs.insert(id).inserted else { continue }
            let subtitle = candidate.note?.isEmpty == false ? candidate.note! : "其他翻译 · 来自有道词典"
            merged.append(SearchItem(
                id: id,
                title: value,
                subtitle: subtitle,
                category: .workflow,
                badge: "释义",
                iconPath: iconPath,
                symbolName: "text.book.closed",
                score: 0,
                payload: .workflowResult(
                    workflow: wf,
                    arg: value,
                    valid: true,
                    pronunciation: value
                )
            ))
        }

        for (index, definition) in enrichment.definitions.enumerated() {
            let text = definition.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let id = "wfr:\(workflowID):def:\(index)"
            guard usedIDs.insert(id).inserted else { continue }
            merged.append(SearchItem(
                id: id,
                title: text,
                subtitle: "词典释义 · 回车复制",
                category: .workflow,
                badge: "词典",
                iconPath: iconPath,
                symbolName: "book.closed.fill",
                score: 0,
                payload: .workflowResult(
                    workflow: wf,
                    arg: text,
                    valid: true,
                    pronunciation: nil
                )
            ))
        }

        return merged
    }

    public func switchMode(_ mode: SearchMode) {
        showActionMenu = false
        cancelPendingConfirm()
        let targetQuery: String
        switch mode {
        case .all:
            forcedMode = .all
            targetQuery = ""
        case .skills:
            forcedMode = .skills
            targetQuery = ""
        case .clipboard:
            forcedMode = .clipboard
            targetQuery = ""
        case .snippets:
            forcedMode = .all
            targetQuery = "sn "
        case .projects:
            forcedMode = .all
            targetQuery = "code "
        case .files:
            forcedMode = .all
            targetQuery = "~/"
        case .process:
            forcedMode = .all
            targetQuery = "kill "
        case .shell:
            forcedMode = .all
            targetQuery = ">"
        case .dictionary:
            forcedMode = .all
            targetQuery = "def "
        case .workflow:
            forcedMode = .all
            targetQuery = ""
        }
        selectedIndex = 0
        suppressSearchUpdate = true
        query = targetQuery
        suppressSearchUpdate = false
        refreshResults(resetSelection: true)
        onFocusSearch?()
    }

    public func toggleSkillsMode() {
        let entering = activeMode != .skills
        if entering {
            forcedMode = .skills
            var q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if q.hasPrefix("/") {
                q = String(q.dropFirst())
            } else if q.lowercased() == "sk" {
                q = ""
            } else if q.lowercased().hasPrefix("sk ") {
                q = String(q.dropFirst(3))
            }
            suppressSearchUpdate = true
            query = q
            suppressSearchUpdate = false
        } else {
            forcedMode = .all
            var q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if q.hasPrefix("/") {
                q = String(q.dropFirst())
            } else if q.lowercased() == "sk" {
                q = ""
            } else if q.lowercased().hasPrefix("sk ") {
                q = String(q.dropFirst(3))
            }
            suppressSearchUpdate = true
            query = q
            suppressSearchUpdate = false
        }
        refreshResults(resetSelection: true)
        onFocusSearch?()
    }

    // MARK: - 选择与路由

    public func moveSelection(delta: Int) {
        if showActionMenu {
            guard !currentActions.isEmpty else { return }
            actionMenuIndex = (actionMenuIndex + delta + currentActions.count) % currentActions.count
            return
        }
        guard !results.isEmpty else { return }
        selectedIndex = (selectedIndex + delta + results.count) % results.count
        scrollRequest += 1
        syncSkillSelection()
    }

    public func selectAndSync(index: Int) {
        guard index >= 0, index < results.count else { return }
        selectedIndex = index
        syncSkillSelection()
    }

    private func syncSkillSelection() {
        guard let item = selectedItem, case .skill(let skill, let arg) = item.payload else { return }
        if lastSyncedSkillPath != skill.path {
            lastSyncedSkillPath = skill.path
            lastSyncedArg = arg
            selectedSkillScriptPath = skill.scripts.first?.path ?? ""
            skillArgsInput = arg
            return
        }
        if !skill.scripts.contains(where: { $0.path == selectedSkillScriptPath }) {
            selectedSkillScriptPath = skill.scripts.first?.path ?? ""
        }
        if lastSyncedArg != arg {
            if skillArgsInput == lastSyncedArg || skillArgsInput.isEmpty {
                skillArgsInput = arg
            }
            lastSyncedArg = arg
        }
    }

    public func activateItemAt(_ index: Int, secondary: Bool = false) {
        selectAndSync(index: index)
        activateSelected(secondary: secondary)
    }

    /// 执行当前选中项的主/次操作
    public func activateSelected(secondary: Bool = false) {
        if showActionMenu {
            guard actionMenuIndex >= 0, actionMenuIndex < currentActions.count else { return }
            let action = currentActions[actionMenuIndex]
            showActionMenu = false
            action.handler()
            return
        }

        if let confirm = pendingConfirmItem {
            if secondary { return }
            let handler = pendingConfirmHandler
            pendingConfirmItem = nil
            pendingConfirmHandler = nil
            if let handler {
                handler()
            } else {
                performItem(confirm, secondary: false, confirmed: true)
            }
            return
        }

        guard let item = selectedItem else { return }
        performItem(item, secondary: secondary, confirmed: false)
    }

    public func cancelPendingConfirm() {
        pendingConfirmItem = nil
        pendingConfirmHandler = nil
    }

    public func performItem(_ item: SearchItem, secondary: Bool, confirmed: Bool) {
        switch item.payload {
        case .app(let path, let bundleId):
            if secondary {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                onHidePanel?()
            } else {
                store.recordUsage(for: "app:\(bundleId.isEmpty ? path : bundleId)")
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
                onHidePanel?()
            }

        case .skill(let skill, _):
            store.recordUsage(for: "skill:\(skill.name)")
            if secondary {
                NSWorkspace.shared.open(URL(fileURLWithPath: skill.path))
                onHidePanel?()
            } else if skill.hasScripts {
                let script = skill.scripts.first(where: { $0.path == selectedSkillScriptPath }) ?? skill.scripts[0]
                runSkillScript(skill: skill, script: script, args: skillArgsInput)
            } else if preferredCLI != nil || !store.settings.customAICLITemplate.isEmpty {
                runSkillWithAI(skill: skill, args: skillArgsInput)
            } else {
                copySkillPrompt(skill: skill, args: skillArgsInput)
            }

        case .calculator(_, let result, _):
            clipboardManager.copyToPasteboard(result)
            showToast("已复制：\(result)")
            if !secondary {
                onHidePanel?()
            }

        case .clipboard(let entry):
            clipboardManager.copyEntryToPasteboard(entry)
            if secondary {
                showToast("已复制剪贴板条目")
                onHidePanel?()
            } else {
                showToast("已复制并准备粘贴")
                hideAfterCopy(shouldPaste: store.settings.autoPasteOnSelect)
            }

        case .snippet(let sn, _):
            let expanded = WebSearchService.expandSnippet(sn.content, clipboardText: clipboardManager.currentText())
            clipboardManager.copyToPasteboard(expanded)
            showToast("已展开片段：\(sn.title)")
            if secondary {
                onHidePanel?()
            } else {
                hideAfterCopy(shouldPaste: sn.autoPaste && store.settings.autoPasteOnSelect)
            }

        case .file(let path, let isDirectory):
            if secondary {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                onHidePanel?()
            } else if isDirectory && activeMode == .files
                        && !query.hasPrefix("find ") && !query.hasPrefix("open ")
                        && SearchCoordinator.isFileBrowseQuery(query) {
                let next = path.hasSuffix("/") ? path : path + "/"
                query = next
            } else {
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
                onHidePanel?()
            }

        case .command(let commandId, let requiresConfirm):
            if commandId == "enter_skills" {
                switchMode(.skills)
                return
            }
            if commandId == "enter_clipboard" {
                switchMode(.clipboard)
                return
            }
            if commandId == "enter_snippets" {
                switchMode(.snippets)
                return
            }
            if commandId == "enter_projects" {
                switchMode(.projects)
                return
            }
            if commandId == "enter_files" {
                switchMode(.files)
                return
            }
            if commandId == "enter_process" {
                switchMode(.process)
                return
            }
            if commandId == "enter_shell" {
                switchMode(.shell)
                return
            }
            if requiresConfirm && !confirmed {
                pendingConfirmHandler = nil
                pendingConfirmItem = item
                return
            }
            store.recordUsage(for: "cmd:\(commandId)")
            if commandId != "settings" {
                onHidePanel?()
            }
            SystemCommands.execute(
                commandId: commandId,
                onOpenSettings: { [weak self] in self?.onOpenSettings?() },
                onMessage: { [weak self] msg in self?.showToast(msg) }
            )

        case .web(let urlString, _):
            guard WebSearchService.isAllowedWebURL(urlString), let url = URL(string: urlString) else {
                showToast("已拦截不安全的链接")
                return
            }
            NSWorkspace.shared.open(url)
            onHidePanel?()

        case .workflow(let wf, let arg):
            store.recordUsage(for: "wf:\(wf.id)")
            if wf.isScriptFilter {
                cancelLiveWorkflow()
                let runID = UUID()
                liveWorkflowID = runID
                executeScriptFilter(wf: wf, arg: arg, live: false, runID: runID)
            } else {
                let finalScript = SkillRunner.substituteWorkflowCommand(wf.script, query: arg, arg: arg)
                showOutputDrawer = true
                runner.executeShell(
                    title: wf.name,
                    command: finalScript,
                    shell: wf.shell,
                    positionalArgs: [arg],
                    environment: workflowEnvironment(for: wf)
                )
            }

        case .workflowPronunciation(_, _, let pronunciation):
            playPronunciation(pronunciation)

        case .workflowResult(let wf, let arg, let valid, let pronunciation):
            guard valid else {
                showToast("该工作流结果不可用")
                return
            }
            cancelLiveWorkflow()
            if let action = wf.actionScript, !action.isEmpty {
                let cmd = SkillRunner.substituteWorkflowCommand(action, query: arg, arg: arg)
                showOutputDrawer = true
                runner.executeShell(
                    title: "\(wf.name) · 动作",
                    command: cmd,
                    shell: wf.shell,
                    positionalArgs: [arg],
                    environment: workflowEnvironment(for: wf)
                )
            } else if !arg.isEmpty {
                clipboardManager.copyToPasteboard(arg)
                showToast("已复制结果：\(arg)")
                if !secondary {
                    onHidePanel?()
                }
            } else if let pronunciation, !pronunciation.isEmpty {
                playPronunciation(pronunciation)
            } else {
                showToast("该工作流结果没有可执行动作")
            }

        case .shell(let command):
            guard !command.isEmpty else { return }
            showOutputDrawer = true
            runner.executeShell(title: "终端命令", command: command)

        case .process(let pid, let name, _, _):
            if !confirmed {
                pendingConfirmHandler = nil
                pendingConfirmItem = item
                return
            }
            if SystemCommands.killProcess(pid: pid) {
                showToast("已结束进程：\(name) (\(pid))")
                refreshResults()
            } else {
                showToast("无法结束进程：\(name)")
            }

        case .dictionary(_, let definition):
            clipboardManager.copyToPasteboard(definition)
            showToast("已复制词典释义")

        case .project(let name, let path, let editorApp):
            if secondary {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                onHidePanel?()
            } else {
                store.recordUsage(for: "proj:\(path)")
                openProject(path: path, withApp: editorApp, name: name)
                onHidePanel?()
            }
        }
    }

    private func workflowEnvironment(for wf: WorkflowItem) -> [String: String] {
        var variables = wf.variables ?? [:]
        var version = wf.version
        if variables.isEmpty || version == nil, !wf.sourcePath.isEmpty {
            let meta = WorkflowImporter.loadWorkflowMetadata(from: wf.sourcePath)
            if variables.isEmpty { variables = meta.variables }
            if version == nil { version = meta.version }
        }
        let rawId = wf.bundleId.isEmpty ? wf.id.uuidString : wf.bundleId
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        let cleaned = String(rawId.filter { allowed.contains($0) })
        let workflowId = (cleaned.isEmpty || cleaned == "." || cleaned == "..") ? wf.id.uuidString : cleaned
        let dataDir = store.baseDirectory.appendingPathComponent("workflow_data/\(workflowId)", isDirectory: true)
        let cacheDir = store.baseDirectory.appendingPathComponent("workflow_cache/\(workflowId)", isDirectory: true)
        if preparedWorkflowIDs.insert(workflowId).inserted {
            try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        }
        variables["alfred_workflow_data"] = dataDir.path
        variables["alfred_workflow_cache"] = cacheDir.path
        variables["alfred_workflow_bundleid"] = workflowId
        variables["alfred_workflow_name"] = wf.name
        variables["alfred_workflow_version"] = version ?? "1.0.0"
        return variables
    }

    private func hideAfterCopy(shouldPaste: Bool) {
        if !shouldPaste {
            onHidePanel?()
            return
        }
        if ClipboardManager.isAccessibilityTrusted {
            if let restore = onHidePanelForPaste {
                restore()
            } else {
                onHidePanel?()
            }
            ClipboardManager.pasteIntoFrontmostAppWhenReady(target: pasteTargetApplication) { [weak self] success in
                if !success {
                    self?.showToast("已复制，但未能自动粘贴；请确认原应用可接收 ⌘V")
                }
            }
        } else {
            ClipboardManager.requestAccessibilityPrompt()
            showToast("已复制；未检测到辅助功能权限，若已授权请重启 Velo 后再试")
        }
    }

    // MARK: - 键盘动作

    public func handleTab() {
        guard let item = selectedItem else { return }
        switch item.payload {
        case .file(let path, let isDir):
            if isDir {
                query = path.hasSuffix("/") ? path : path + "/"
            } else {
                query = (path as NSString).deletingLastPathComponent + "/"
            }
        case .skill(let skill, _):
            if forcedMode == .skills {
                query = "\(skill.name) "
            } else if !query.hasPrefix("/\(skill.name)") {
                query = "/\(skill.name) "
            }
        default:
            break
        }
    }

    /// 分级 Escape：关闭确认 -> 关闭动作菜单 -> 关闭输出面板 -> 退出子模式 -> 返回上级目录 -> 清空输入 -> 隐藏面板
    public func handleEscape() {
        if pendingConfirmItem != nil {
            cancelPendingConfirm()
            return
        }
        if showActionMenu {
            showActionMenu = false
            return
        }
        if showOutputDrawer {
            runner.cancel()
            showOutputDrawer = false
            return
        }
        if forcedMode != .all {
            forcedMode = .all
            query = ""
            refreshResults(resetSelection: true)
            return
        }
        if isBrowseQuery(query), let parent = parentBrowseQuery(query) {
            query = parent
            return
        }
        if !query.isEmpty {
            query = ""
            return
        }
        onHidePanel?()
    }

    private func isBrowseQuery(_ raw: String) -> Bool {
        SearchCoordinator.isFileBrowseQuery(raw)
    }

    private func parentBrowseQuery(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isBrowseQuery(t) else { return nil }
        let expanded = (t as NSString).expandingTildeInPath
        let home = NSHomeDirectory()

        func display(_ path: String) -> String {
            if path == home { return "~/" }
            if path.hasPrefix(home + "/") { return "~" + String(path.dropFirst(home.count)) + "/" }
            return path.hasSuffix("/") ? path : path + "/"
        }

        if !t.hasSuffix("/") && t != "~" {
            let parent = (expanded as NSString).deletingLastPathComponent
            if parent.isEmpty || parent == "/" { return nil }
            return display(parent)
        }

        let basePath: String
        if t == "~" {
            basePath = home
        } else {
            var base = expanded
            if base.hasSuffix("/") && base.count > 1 { base.removeLast() }
            basePath = base
        }
        if basePath == "/" || basePath == home || basePath.isEmpty { return nil }
        let parent = (basePath as NSString).deletingLastPathComponent
        if parent == basePath || parent.isEmpty || parent == "/" { return nil }
        return display(parent)
    }

    public func toggleActionMenu() {
        if showActionMenu {
            showActionMenu = false
            return
        }
        currentActions = buildActions(for: selectedItem)
        actionMenuIndex = 0
        showActionMenu = !currentActions.isEmpty
    }

    public func buildActions(for item: SearchItem?) -> [ActionItem] {
        guard let item else { return [] }
        var actions: [ActionItem] = []

        switch item.payload {
        case .skill(let skill, _):
            let isPinned = store.pinnedSkillPaths.contains(skill.path)
            if let script = skill.scripts.first(where: { $0.path == selectedSkillScriptPath }) ?? skill.scripts.first {
                actions.append(ActionItem(title: "运行脚本 \(script.name)", symbolName: "play.fill", shortcutHint: "⏎") { [weak self] in
                    self?.runSkillScript(skill: skill, script: script, args: self?.skillArgsInput ?? "")
                })
            }
            actions.append(ActionItem(title: "用 AI CLI 执行此 Skill", symbolName: "sparkles", shortcutHint: "") { [weak self] in
                self?.runSkillWithAI(skill: skill, args: self?.skillArgsInput ?? "")
            })
            actions.append(ActionItem(title: "复制 Skill Prompt", symbolName: "doc.on.doc", shortcutHint: "") { [weak self] in
                self?.copySkillPrompt(skill: skill, args: self?.skillArgsInput ?? "")
            })
            actions.append(ActionItem(title: isPinned ? "取消置顶" : "置顶此 Skill", symbolName: isPinned ? "pin.slash" : "pin.fill") { [weak self] in
                self?.store.togglePinSkill(skill.path)
                self?.refreshResults()
            })
            actions.append(ActionItem(title: "打开 SKILL.md", symbolName: "doc.text", shortcutHint: "⌘⏎") { [weak self] in
                NSWorkspace.shared.open(URL(fileURLWithPath: skill.path))
                self?.onHidePanel?()
            })
            actions.append(ActionItem(title: "在访达中显示目录", symbolName: "folder") { [weak self] in
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: skill.directoryPath)])
                self?.onHidePanel?()
            })
            actions.append(ActionItem(title: "在终端打开目录", symbolName: "terminal") { [weak self] in
                self?.openInTerminal(skill.directoryPath)
                self?.onHidePanel?()
            })

        case .app(let path, _):
            actions.append(ActionItem(title: "打开应用", symbolName: "arrow.up.forward.app", shortcutHint: "⏎") { [weak self] in
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
                self?.onHidePanel?()
            })
            actions.append(ActionItem(title: "在访达中显示", symbolName: "folder", shortcutHint: "⌘⏎") { [weak self] in
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                self?.onHidePanel?()
            })
            actions.append(ActionItem(title: "复制路径", symbolName: "doc.on.doc") { [weak self] in
                self?.clipboardManager.copyToPasteboard(path)
                self?.showToast("已复制路径")
            })

        case .file(let path, _):
            actions.append(ActionItem(title: "打开", symbolName: "arrow.up.right.square", shortcutHint: "⏎") { [weak self] in
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
                self?.onHidePanel?()
            })
            actions.append(ActionItem(title: "在访达中显示", symbolName: "folder", shortcutHint: "⌘⏎") { [weak self] in
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                self?.onHidePanel?()
            })
            actions.append(ActionItem(title: "在终端打开", symbolName: "terminal") { [weak self] in
                let dir = (path as NSString).deletingLastPathComponent
                self?.openInTerminal(FileManager.default.fileExists(atPath: path) ? path : dir)
                self?.onHidePanel?()
            })
            actions.append(ActionItem(title: "复制路径", symbolName: "doc.on.doc") { [weak self] in
                self?.clipboardManager.copyToPasteboard(path)
                self?.showToast("已复制路径")
            })
            actions.append(ActionItem(title: "移到废纸篓", symbolName: "trash", isDestructive: true) { [weak self] in
                guard let self else { return }
                self.pendingConfirmHandler = { [weak self] in
                    guard let self else { return }
                    do {
                        try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
                        self.showToast("已移到废纸篓")
                        self.refreshResults()
                    } catch {
                        self.showToast("移到废纸篓失败：\(error.localizedDescription)")
                    }
                }
                self.pendingConfirmItem = item
            })

        case .clipboard(let entry):
            let primaryTitle = store.settings.autoPasteOnSelect ? "粘贴到前台应用" : "复制并关闭"
            actions.append(ActionItem(title: primaryTitle, symbolName: "doc.on.clipboard", shortcutHint: "⏎") { [weak self] in
                self?.performItem(item, secondary: false, confirmed: true)
            })
            actions.append(ActionItem(title: "仅复制", symbolName: "doc.on.doc", shortcutHint: "⌘⏎") { [weak self] in
                self?.performItem(item, secondary: true, confirmed: true)
            })
            actions.append(ActionItem(title: entry.isPinned ? "取消置顶" : "置顶条目", symbolName: entry.isPinned ? "pin.slash" : "pin") { [weak self] in
                guard let self else { return }
                self.clipboardManager.togglePin(id: entry.id)
                self.refreshAfterClipboardMutation(selecting: entry.id, fallbackIndex: self.selectedIndex)
            })
            actions.append(ActionItem(title: "删除此条", symbolName: "trash", isDestructive: true) { [weak self] in
                guard let self else { return }
                let fallback = self.selectedIndex
                self.clipboardManager.delete(id: entry.id)
                self.refreshAfterClipboardMutation(selecting: nil, fallbackIndex: fallback)
            })

        case .project(let name, let path, let editorApp):
            let editorName = ((editorApp as NSString).lastPathComponent as NSString).deletingPathExtension
            actions.append(ActionItem(title: "用 \(editorName) 打开", symbolName: "chevron.left.forwardslash.chevron.right", shortcutHint: "⏎") { [weak self] in
                self?.openProject(path: path, withApp: editorApp, name: name)
                self?.onHidePanel?()
            })
            let vscode = "/Applications/Visual Studio Code.app"
            if FileManager.default.fileExists(atPath: vscode) && editorApp != vscode {
                actions.append(ActionItem(title: "用 VS Code 打开", symbolName: "curlybraces") { [weak self] in
                    self?.openProject(path: path, withApp: vscode, name: name)
                    self?.onHidePanel?()
                })
            }
            actions.append(ActionItem(title: "在终端打开", symbolName: "terminal") { [weak self] in
                self?.openInTerminal(path)
                self?.onHidePanel?()
            })
            actions.append(ActionItem(title: "在访达中显示", symbolName: "folder", shortcutHint: "⌘⏎") { [weak self] in
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                self?.onHidePanel?()
            })
            actions.append(ActionItem(title: "复制项目路径", symbolName: "doc.on.doc") { [weak self] in
                self?.clipboardManager.copyToPasteboard(path)
                self?.showToast("已复制项目路径")
            })

        case .workflowPronunciation(let wf, let text, let pronunciation):
            actions.append(ActionItem(title: "播放读音：\(pronunciation)", symbolName: "speaker.wave.2.fill", shortcutHint: "⌥⏎") { [weak self] in
                self?.playPronunciation(pronunciation)
            })
            if !text.isEmpty {
                actions.append(ActionItem(title: "复制原词", symbolName: "doc.on.doc") { [weak self] in
                    self?.clipboardManager.copyToPasteboard(text)
                    self?.showToast("已复制：\(text)")
                })
            }
            actions.append(ActionItem(title: "复制工作流关键词", symbolName: "doc.text") { [weak self] in
                self?.clipboardManager.copyToPasteboard(wf.keyword)
                self?.showToast("已复制：\(wf.keyword)")
            })

        case .workflowResult(let wf, let arg, let valid, let pronunciation):
            if let pronunciation, !pronunciation.isEmpty {
                actions.append(ActionItem(title: "播放读音：\(pronunciation)", symbolName: "speaker.wave.2.fill", shortcutHint: "⌥⏎") { [weak self] in
                    self?.playPronunciation(pronunciation)
                })
            }
            if valid, let action = wf.actionScript, !action.isEmpty {
                actions.append(ActionItem(title: "执行工作流动作", symbolName: "play.fill", shortcutHint: "⏎") { [weak self] in
                    self?.performItem(item, secondary: false, confirmed: true)
                })
            }
            if valid, !arg.isEmpty {
                actions.append(ActionItem(title: "复制结果", symbolName: "doc.on.doc") { [weak self] in
                    self?.clipboardManager.copyToPasteboard(arg)
                    self?.showToast("已复制结果：\(arg)")
                })
            }
            if actions.isEmpty {
                actions.append(ActionItem(title: "执行", symbolName: "return", shortcutHint: "⏎") { [weak self] in
                    self?.performItem(item, secondary: false, confirmed: true)
                })
            }

        default:
            actions.append(ActionItem(title: "执行", symbolName: "return", shortcutHint: "⏎") { [weak self] in
                self?.performItem(item, secondary: false, confirmed: true)
            })
        }

        return actions
    }

    // MARK: - 剪贴板快捷操作

    @discardableResult
    public func copySelectedWorkflowResult() -> Bool {
        guard let item = selectedItem else { return false }
        switch item.payload {
        case .workflowResult(_, let arg, let valid, _):
            guard valid, !arg.isEmpty else { return false }
            clipboardManager.copyToPasteboard(arg)
            showToast("已复制结果：\(arg)")
            return true
        case .workflowPronunciation(_, let text, _):
            guard !text.isEmpty else { return false }
            clipboardManager.copyToPasteboard(text)
            showToast("已复制：\(text)")
            return true
        case .calculator(_, let result, _):
            guard !result.isEmpty else { return false }
            clipboardManager.copyToPasteboard(result)
            showToast("已复制结果：\(result)")
            return true
        case .clipboard(let entry):
            guard !entry.content.isEmpty else { return false }
            clipboardManager.copyToPasteboard(entry.content)
            showToast("已复制：\(entry.content.prefix(40))")
            return true
        case .dictionary(let word, let definition):
            let text = definition.isEmpty ? word : definition
            guard !text.isEmpty else { return false }
            clipboardManager.copyToPasteboard(text)
            showToast("已复制释义：\(text.prefix(40))")
            return true
        case .file(let path, _), .app(let path, _), .project(_, let path, _):
            guard !path.isEmpty else { return false }
            clipboardManager.copyToPasteboard(path)
            showToast("已复制路径")
            return true
        default:
            return false
        }
    }

    public func playPronunciation(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        showToast("播放读音：\(trimmed)")
        PronunciationPlayer.shared.speak(trimmed) { [weak self] success in
            if !success {
                self?.showToast("播放读音失败，请检查网络")
            }
        }
    }

    @discardableResult
    public func playSelectedWorkflowPronunciation() -> Bool {
        guard let item = selectedItem else { return false }
        switch item.payload {
        case .workflowResult(_, _, _, let pronunciation):
            guard let pronunciation, !pronunciation.isEmpty else { return false }
            playPronunciation(pronunciation)
            return true
        case .workflowPronunciation(_, _, let pronunciation):
            playPronunciation(pronunciation)
            return true
        default:
            return false
        }
    }

    private func refreshAfterClipboardMutation(selecting id: UUID?, fallbackIndex: Int) {
        refreshResults()
        if let id, let index = results.firstIndex(where: { item in
            if case .clipboard(let entry) = item.payload { return entry.id == id }
            return false
        }) {
            selectedIndex = index
        } else if !results.isEmpty {
            selectedIndex = min(max(0, fallbackIndex), results.count - 1)
        } else {
            selectedIndex = 0
        }
        scrollRequest += 1
        syncSkillSelection()
    }

    @discardableResult
    public func deleteSelectedClipboardEntry() -> Bool {
        guard let item = selectedItem, case .clipboard(let entry) = item.payload else { return false }
        let fallback = selectedIndex
        clipboardManager.delete(id: entry.id)
        refreshAfterClipboardMutation(selecting: nil, fallbackIndex: fallback)
        showToast("已删除剪贴板条目")
        return true
    }

    @discardableResult
    public func togglePinSelectedClipboardEntry() -> Bool {
        guard let item = selectedItem, case .clipboard(let entry) = item.payload else { return false }
        clipboardManager.togglePin(id: entry.id)
        refreshAfterClipboardMutation(selecting: entry.id, fallbackIndex: selectedIndex)
        showToast(entry.isPinned ? "已取消置顶" : "已置顶")
        return true
    }

    // MARK: - Skill / 项目

    public func runSkillScript(skill: SkillInfo, script: SkillScript, args: String) {
        showOutputDrawer = true
        store.recordUsage(for: "skill:\(skill.name)")
        runner.runScript(skill: skill, script: script, arguments: args) { [weak self] record in
            self?.store.addSkillRecord(record)
        }
    }

    public func runSkillWithAI(skill: SkillInfo, args: String) {
        showOutputDrawer = true
        store.recordUsage(for: "skill:\(skill.name)")
        runner.runWithAICLI(
            skill: skill,
            cli: preferredCLI,
            customTemplate: store.settings.customAICLITemplate,
            userArgs: args
        ) { [weak self] record in
            self?.store.addSkillRecord(record)
        }
    }

    public func copySkillPrompt(skill: SkillInfo, args: String) {
        let prompt = SkillRunner.buildSkillPrompt(skill: skill, userArgs: args)
        clipboardManager.copyToPasteboard(prompt)
        showToast("已复制「\(skill.name)」Prompt 到剪贴板")
    }

    public func openInTerminal(_ path: String) {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        let dir = isDir.boolValue ? path : (path as NSString).deletingLastPathComponent
        NSWorkspace.shared.open(
            [URL(fileURLWithPath: dir)],
            withApplicationAt: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"),
            configuration: NSWorkspace.OpenConfiguration()
        )
    }

    public func openProject(path: String, withApp appPath: String, name: String) {
        let appURL = URL(fileURLWithPath: appPath)
        let projURL = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: appPath) {
            NSWorkspace.shared.open([projURL], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
            let editorName = ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
            showToast("正在用 \(editorName) 打开 \(name)")
        } else {
            NSWorkspace.shared.open(projURL)
        }
    }

    public func showToast(_ message: String) {
        toastWorkItem?.cancel()
        toastMessage = message
        ToastHUD.shared.show(message)
        let item = DispatchWorkItem { [weak self] in
            self?.toastMessage = nil
        }
        toastWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: item)
    }
}
