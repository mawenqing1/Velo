import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ServiceManagement
import ApplicationServices

/// 原生多标签页设置中心
public struct SettingsView: View {
    @ObservedObject public var state: LauncherState
    @ObservedObject public var store: SettingsStore
    public var onHotKeyChanged: () -> String?

    @State private var selectedTab = 0
    @State private var newSkillDir = ""
    @State private var newEngineKeyword = ""
    @State private var newEngineName = ""
    @State private var newEngineURL = ""
    @State private var newEngineError = ""
    @State private var newSnippetKeyword = ""
    @State private var newSnippetTitle = ""
    @State private var newSnippetContent = ""
    @State private var newSnippetError = ""
    @State private var newProjectDir = ""
    @State private var importMessage = ""
    @State private var recordingTarget: HotKeyTarget?
    @State private var keyMonitor: Any?
    @State private var hotKeyWarning = ""
    @State private var clipboardConfirmClear = false
    @State private var launchAtLoginError = ""
    @State private var accessibilityTrusted = AXIsProcessTrusted()
    @State private var pendingDeleteTitle = ""
    @State private var pendingDeleteAction: (() -> Void)?
    @State private var showDeleteConfirm = false

    private enum HotKeyTarget { case main, clipboard }

    public init(state: LauncherState, onHotKeyChanged: @escaping () -> String?) {
        self.state = state
        self.store = state.store
        self.onHotKeyChanged = onHotKeyChanged
    }

    public var body: some View {
        TabView(selection: $selectedTab) {
            generalTab
                .tag(0)
                .tabItem { Label("通用", systemImage: "gearshape") }
            skillsTab
                .tag(1)
                .tabItem { Label("Skills", systemImage: "sparkles") }
            webSearchTab
                .tag(2)
                .tabItem { Label("网页搜索", systemImage: "globe") }
            snippetsTab
                .tag(3)
                .tabItem { Label("片段", systemImage: "text.insert") }
            clipboardTab
                .tag(4)
                .tabItem { Label("剪贴板", systemImage: "doc.on.clipboard") }
            workflowsTab
                .tag(5)
                .tabItem { Label("工作流", systemImage: "arrow.triangle.branch") }
            appearanceTab
                .tag(6)
                .tabItem { Label("外观", systemImage: "paintpalette") }
        }
        .frame(width: 660, height: 470)
        .onAppear {
            refreshSystemState()
        }
        .onChange(of: selectedTab) { _, _ in
            stopRecording()
        }
        .onDisappear {
            stopRecording()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSystemState()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            stopRecording()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in
            stopRecording()
        }
        .confirmationDialog(
            pendingDeleteTitle,
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                pendingDeleteAction?()
                pendingDeleteAction = nil
            }
            Button("取消", role: .cancel) {
                pendingDeleteAction = nil
            }
        }
    }

    private func requestDelete(title: String, action: @escaping () -> Void) {
        pendingDeleteTitle = title
        pendingDeleteAction = action
        showDeleteConfirm = true
    }

    private func refreshSystemState() {
        accessibilityTrusted = AXIsProcessTrusted()
        let status = SMAppService.mainApp.status
        if status == .enabled {
            store.settings.launchAtLogin = true
        } else if status == .notRegistered {
            store.settings.launchAtLogin = false
        }
    }

    private func updateHotKeys(main: HotKeyConfig, clipboard: HotKeyConfig) -> Bool {
        let oldMain = store.settings.mainHotKey
        let oldClipboard = store.settings.clipboardHotKey
        store.settings.mainHotKey = main
        store.settings.clipboardHotKey = clipboard
        if let error = onHotKeyChanged() {
            store.settings.mainHotKey = oldMain
            store.settings.clipboardHotKey = oldClipboard
            _ = onHotKeyChanged()
            hotKeyWarning = error
            return false
        }
        hotKeyWarning = ""
        return true
    }

    // MARK: - 通用

    private var generalTab: some View {
        Form {
            Section("全局快捷键") {
                HStack {
                    Text("唤起 Velo 主面板")
                    Spacer()
                    Button("双击 ⌘") {
                        stopRecording()
                        _ = updateHotKeys(main: .doubleTapCommand, clipboard: store.settings.clipboardHotKey)
                    }
                    Button(recordingTarget == .main ? "请按下组合键..." : store.settings.mainHotKey.displayText) {
                        startRecording(.main)
                    }
                }
                HStack {
                    Text("直接打开剪贴板历史")
                    Spacer()
                    Button(recordingTarget == .clipboard ? "请按下组合键..." : state.store.settings.clipboardHotKey.displayText) {
                        startRecording(.clipboard)
                    }
                }
                if !hotKeyWarning.isEmpty {
                    Text(hotKeyWarning)
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }

            Section("交互偏好") {
                Toggle("显示右侧详情与 Skill 执行栏", isOn: $store.settings.showPreviewPane)
                Toggle("选择剪贴板/片段后自动粘贴到前台应用", isOn: $store.settings.autoPasteOnSelect)
                Text("提示：自动粘贴需在「系统设置 → 隐私与安全性 → 辅助功能」中授予 Velo 权限。")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("辅助功能权限") {
                HStack {
                    Image(systemName: accessibilityTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundColor(accessibilityTrusted ? .green : .orange)
                    Text(accessibilityTrusted ? "已授权，自动粘贴可用" : "未授权，自动粘贴无法生效")
                    Spacer()
                    Button("刷新") {
                        refreshSystemState()
                    }
                    Button("打开系统设置") {
                        _ = ClipboardManager.requestAccessibilityPrompt()
                        openAccessibilitySettings()
                    }
                }
                Text("提示：若系统设置中已开启但此处仍显示未授权，请重启 Velo 后重试；首次授权时请先移除旧条目再重新添加。")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("登录与启动") {
                Toggle("登录时自动启动 Velo", isOn: Binding(
                    get: { store.settings.launchAtLogin },
                    set: { updateLaunchAtLogin($0) }
                ))
                if !launchAtLoginError.isEmpty {
                    Text(launchAtLoginError)
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }

            Section("code 项目快速打开") {
                HStack {
                    TextField("默认编辑器路径（留空使用系统默认应用）", text: $store.settings.projectEditorApp)
                        .font(.system(.body, design: .monospaced))
                    Button("选择...") {
                        chooseEditorApp()
                    }
                }
                ForEach(store.settings.projectDirectories, id: \.self) { dir in
                    HStack {
                        Text(dir).font(.system(.body, design: .monospaced))
                        Spacer()
                        Button(role: .destructive) {
                            requestDelete(title: "删除项目目录「\(dir)」？") {
                                store.settings.projectDirectories.removeAll { $0 == dir }
                            }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                HStack {
                    TextField("添加项目目录，例如 ~/my-projects", text: $newProjectDir)
                        .onSubmit { addProjectDirectory() }
                    Button("添加") {
                        addProjectDirectory()
                    }
                }
            }

            Section("索引状态") {
                HStack {
                    Text("已索引应用：\(state.appCount) 个  ·  已发现 Skills：\(state.allSkills.count) 个")
                    Spacer()
                    Button("立即重新索引") {
                        state.refreshIndexes()
                    }
                }
                if let err = store.lastError {
                    Text(err)
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    // MARK: - Skills 与 AI CLI

    private var skillsTab: some View {
        Form {
            Section("AI CLI 调用配置") {
                if state.detectedCLIs.isEmpty {
                    Text("未自动检测到常见 AI CLI，仍可直接运行脚本型 Skill 或复制 Prompt。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    Picker("默认 AI CLI", selection: $store.settings.preferredAICLI) {
                        ForEach(state.detectedCLIs) { cli in
                            Text("\(cli.name) (\(cli.command))").tag(cli.command)
                        }
                    }
                }
                TextField("自定义 CLI 模板（可选，支持 {bin} {skill} {skill_path} {args} {prompt}）", text: $store.settings.customAICLITemplate)
            }

            Section("Skill 扫描目录（\(state.allSkills.count) 个已发现）") {
                ForEach(state.store.settings.skillDirectories, id: \.self) { dir in
                    HStack {
                        Text(dir).font(.system(.body, design: .monospaced))
                        Spacer()
                        Button("移除") {
                            requestDelete(title: "移除 Skill 扫描目录「\(dir)」？") {
                                state.store.settings.skillDirectories.removeAll { $0 == dir }
                                state.refreshIndexes()
                            }
                        }
                        .foregroundColor(.red)
                    }
                }
                HStack {
                    TextField("添加自定义目录，例如 ~/my-skills", text: $newSkillDir)
                        .onSubmit { addSkillDirectory() }
                    Button("添加") {
                        addSkillDirectory()
                    }
                    Button("刷新") { state.refreshIndexes() }
                }
            }

            if !state.store.skillHistory.isEmpty {
                Section("最近 Skill 运行记录") {
                    ForEach(state.store.skillHistory.prefix(6)) { rec in
                        HStack {
                            Text(rec.skillName).fontWeight(.medium)
                            Spacer()
                            Text(rec.exitCode == 0 ? "成功" : "失败(\(rec.exitCode))")
                                .foregroundColor(rec.exitCode == 0 ? .green : .red)
                                .font(.caption)
                            Text("\(rec.durationMs)ms")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    // MARK: - 网页搜索

    private var webSearchTab: some View {
        Form {
            Section("搜索引擎列表（可直接编辑）") {
                ForEach($store.webEngines) { $engine in
                    HStack {
                        Toggle("", isOn: $engine.isEnabled).labelsHidden().accessibilityLabel("启用搜索引擎 \(engine.name)")
                        TextField("关键词", text: $engine.keyword)
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 56)
                        TextField("名称", text: $engine.name)
                            .frame(width: 110)
                        TextField("URL 模板（用 {query} 占位）", text: $engine.urlTemplate)
                        Spacer()
                        Button(role: .destructive) {
                            requestDelete(title: "删除搜索引擎「\(engine.name.isEmpty ? engine.keyword : engine.name)」？") {
                                state.store.webEngines.removeAll { $0.id == engine.id }
                            }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            Section("新增搜索引擎") {
                HStack {
                    TextField("关键词", text: $newEngineKeyword).frame(width: 70)
                        .onSubmit { addWebEngine() }
                    TextField("名称", text: $newEngineName).frame(width: 110)
                        .onSubmit { addWebEngine() }
                    TextField("URL 模板（用 {query} 占位）", text: $newEngineURL)
                        .onSubmit { addWebEngine() }
                    Button("添加") {
                        addWebEngine()
                    }
                }
                if !newEngineError.isEmpty {
                    Text(newEngineError)
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    // MARK: - Snippets

    private var snippetsTab: some View {
        Form {
            Section("已有片段（支持 {date} {time} {datetime} {uuid} {timestamp} {clipboard}）") {
                ForEach($store.snippets) { $sn in
                    HStack(alignment: .top) {
                        TextField("关键词", text: $sn.keyword)
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 64)
                        VStack(alignment: .leading) {
                            TextField("标题", text: $sn.title).fontWeight(.medium)
                            TextField("内容", text: $sn.content, axis: .vertical)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1...3)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            requestDelete(title: "删除片段「\(sn.title.isEmpty ? sn.keyword : sn.title)」？") {
                                state.store.snippets.removeAll { $0.id == sn.id }
                            }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            Section("新增片段") {
                HStack {
                    TextField("关键词", text: $newSnippetKeyword).frame(width: 70)
                        .onSubmit { addSnippet() }
                    TextField("标题", text: $newSnippetTitle).frame(width: 120)
                        .onSubmit { addSnippet() }
                    TextField("内容", text: $newSnippetContent, axis: .vertical)
                        .lineLimit(1...3)
                        .onSubmit { addSnippet() }
                    Button("添加") {
                        addSnippet()
                    }
                }
                if !newSnippetError.isEmpty {
                    Text(newSnippetError)
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    // MARK: - 剪贴板

    private var clipboardTab: some View {
        Form {
            Section("历史记录配置") {
                Toggle("启用剪贴板历史监控", isOn: $store.settings.clipboardEnabled)
                Stepper("最大保存条数：\(store.settings.maxClipboardItems)", value: $store.settings.maxClipboardItems, in: 50...1000, step: 50)
                HStack {
                    Text("当前已记录 \(state.clipboardManager.entries.count) 条")
                    Spacer()
                    Button("清空未置顶记录", role: .destructive) {
                        clipboardConfirmClear = true
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
        .confirmationDialog(
            "确定清空所有未置顶的剪贴板记录？此操作不可恢复。",
            isPresented: $clipboardConfirmClear,
            titleVisibility: .visible
        ) {
            Button("清空未置顶记录", role: .destructive) {
                state.clipboardManager.clearUnpinned()
                state.refreshResults()
            }
            Button("取消", role: .cancel) {}
        }
    }

    // MARK: - Alfred Workflow 兼容导入

    private var workflowsTab: some View {
        Form {
            Section("导入 Alfred 5 Workflow") {
                HStack {
                    Button("从本机 Alfred 5 扫描导入") {
                        let found = WorkflowImporter.scanInstalledAlfredWorkflows()
                        if found.isEmpty {
                            importMessage = "未在 Alfred 默认目录检测到可导入的 Keyword/Script Workflow。"
                        } else {
                            importWorkflows(found)
                        }
                    }
                    Button("选择 .alfredworkflow 文件导入") {
                        pickWorkflowArchive()
                    }
                }
                if !importMessage.isEmpty {
                    Text(importMessage)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Section("已导入工作流（\(state.store.workflows.count)）") {
                if state.store.workflows.isEmpty {
                    Text("暂无工作流。你可以导入 Alfred 5 的 .alfredworkflow 包，或直接用本机 Skills。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    ForEach($store.workflows) { $wf in
                        HStack {
                            Toggle("", isOn: $wf.isEnabled).labelsHidden().accessibilityLabel("启用工作流 \(wf.name)")
                            TextField("关键词", text: $wf.keyword)
                                .font(.system(.body, design: .monospaced))
                                .frame(width: 70)
                            VStack(alignment: .leading) {
                                TextField("名称", text: $wf.name).fontWeight(.medium)
                                TextField("描述", text: $wf.description)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                requestDelete(title: "删除工作流「\(wf.name)」？") {
                                    state.store.workflows.removeAll { $0.id == wf.id }
                                }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    // MARK: - 外观主题

    private var appearanceTab: some View {
        Form {
            Section("启动器主题") {
                Picker("配色风格", selection: $store.settings.theme) {
                    ForEach(ThemeStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.radioGroup)
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    // MARK: - Helpers

    private func startRecording(_ target: HotKeyTarget) {
        stopRecording()
        recordingTarget = target
        hotKeyWarning = ""
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // 输入法组词期间不拦截按键
            if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.hasMarkedText() {
                return event
            }
            if event.keyCode == 53 {
                stopRecording()
                return nil
            }
            if let cfg = HotKeyManager.hotKeyConfig(from: event) {
                if HotKeyManager.isReservedSystemHotKey(cfg) {
                    hotKeyWarning = "该组合键为系统常用快捷键，请更换"
                    return nil
                }
                let other = target == .main
                    ? state.store.settings.clipboardHotKey
                    : state.store.settings.mainHotKey
                if cfg == other {
                    hotKeyWarning = target == .main
                        ? "该快捷键已用于剪贴板历史，请更换组合键"
                        : "该快捷键已用于唤起主面板，请更换组合键"
                    return nil
                }
                let newMain = target == .main ? cfg : state.store.settings.mainHotKey
                let newClipboard = target == .clipboard ? cfg : state.store.settings.clipboardHotKey
                _ = updateHotKeys(main: newMain, clipboard: newClipboard)
                stopRecording()
                return nil
            }
            return event
        }
    }

    private func stopRecording() {
        recordingTarget = nil
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private func addProjectDirectory() {
        let trimmed = newProjectDir.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !store.settings.projectDirectories.contains(trimmed) else { return }
        store.settings.projectDirectories.append(trimmed)
        newProjectDir = ""
    }

    private func addSkillDirectory() {
        let trimmed = newSkillDir.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !state.store.settings.skillDirectories.contains(trimmed) else { return }
        state.store.settings.skillDirectories.append(trimmed)
        newSkillDir = ""
        state.refreshIndexes()
    }

    private func addWebEngine() {
        let keyword = newEngineKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = newEngineName.trimmingCharacters(in: .whitespacesAndNewlines)
        let template = newEngineURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty, !name.isEmpty else {
            newEngineError = "请填写关键词与名称"
            return
        }
        guard template.contains("{query}") else {
            newEngineError = "URL 模板必须包含 {query} 占位符"
            return
        }
        guard !store.webEngines.contains(where: { $0.keyword.lowercased() == keyword.lowercased() }) else {
            newEngineError = "关键词「\(keyword)」已存在"
            return
        }
        store.webEngines.append(WebSearchEngine(keyword: keyword, name: name, urlTemplate: template))
        newEngineKeyword = ""
        newEngineName = ""
        newEngineURL = ""
        newEngineError = ""
    }

    private func addSnippet() {
        let keyword = newSnippetKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = newSnippetTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let content = newSnippetContent
        guard !keyword.isEmpty, !title.isEmpty, !content.isEmpty else {
            newSnippetError = "请填写关键词、标题与内容"
            return
        }
        guard !store.snippets.contains(where: { $0.keyword.lowercased() == keyword.lowercased() }) else {
            newSnippetError = "关键词「\(keyword)」已存在"
            return
        }
        store.snippets.append(Snippet(keyword: keyword, title: title, content: content))
        newSnippetKeyword = ""
        newSnippetTitle = ""
        newSnippetContent = ""
        newSnippetError = ""
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            store.settings.launchAtLogin = enabled
            launchAtLoginError = ""
        } catch {
            launchAtLoginError = "设置失败：\(error.localizedDescription)"
        }
    }

    private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func chooseEditorApp() {
        stopRecording()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = "选择用于打开项目的默认编辑器应用"
        if panel.runModal() == .OK, let url = panel.url {
            store.settings.projectEditorApp = url.path
        }
    }

    private func pickWorkflowArchive() {
        stopRecording()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.item]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.message = "请选择 .alfredworkflow 文件"
        if panel.runModal() == .OK, let url = panel.url {
            importMessage = "正在后台校验并导入工作流..."
            WorkflowImporter.importArchiveAsync(at: url) { imported in
                if imported.isEmpty {
                    importMessage = "未能在所选文件中解析出支持的 Keyword/Script 工作流。"
                } else {
                    importWorkflows(imported)
                }
            }
        }
    }

    private func workflowKey(_ wf: WorkflowItem) -> String {
        if !wf.bundleId.isEmpty {
            return "\(wf.bundleId.lowercased()):\(wf.keyword.lowercased())"
        }
        return "\(wf.name.lowercased()):\(wf.keyword.lowercased())"
    }

    private func importWorkflows(_ incoming: [WorkflowItem]) {
        var added = 0
        var updated = 0
        for wf in incoming {
            let key = workflowKey(wf)
            if let idx = store.workflows.firstIndex(where: { workflowKey($0) == key }) {
                var merged = wf
                merged.id = store.workflows[idx].id
                merged.isEnabled = store.workflows[idx].isEnabled
                store.workflows[idx] = merged
                updated += 1
            } else {
                store.workflows.append(wf)
                added += 1
            }
        }
        importMessage = "导入完成：新增 \(added) 条，更新 \(updated) 条。"
        state.refreshResults()
    }
}
