import SwiftUI
import AppKit

/// 右侧智能预览与 Skill 实时执行抽屉
public struct DetailPaneView: View {
    @ObservedObject public var state: LauncherState
    public let palette: ThemePalette
    @FocusState private var skillArgsFocused: Bool
    @State private var consoleAtBottom = true

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if state.showOutputDrawer {
                outputConsoleView
            } else if let item = state.selectedItem {
                switch item.payload {
                case .skill(let skill, _):
                    skillDetailView(skill)
                case .calculator(let expr, let result, let details):
                    calculatorDetailView(expression: expr, result: result, details: details)
                case .clipboard(let entry):
                    clipboardDetailView(entry)
                case .snippet(let sn, let expanded):
                    snippetDetailView(sn, expanded: expanded)
                case .file(let path, let isDir):
                    fileDetailView(path: path, isDirectory: isDir, item: item)
                case .app(let path, let bundleId):
                    appDetailView(path: path, bundleId: bundleId, item: item)
                case .shell(let command):
                    shellPreviewView(command: command)
                case .workflow(let wf, let arg):
                    workflowDetailView(wf, arg: arg)
                case .workflowResult(let wf, let arg, let valid, let pronunciation):
                    workflowResultDetailView(wf: wf, arg: arg, valid: valid, pronunciation: pronunciation, item: item)
                case .workflowPronunciation(let wf, let text, let pronunciation):
                    workflowPronunciationDetailView(wf: wf, text: text, pronunciation: pronunciation, item: item)
                case .dictionary(let word, let def):
                    dictionaryDetailView(word: word, definition: def)
                case .process(let pid, let name, let cpu, let memory):
                    processDetailView(pid: pid, name: name, cpu: cpu, memory: memory)
                case .project(let name, let path, let editorApp):
                    projectDetailView(name: name, path: path, editorApp: editorApp, item: item)
                default:
                    genericDetailView(item)
                }
            } else {
                emptyDetailView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Skill 交互执行台

    private func skillDetailView(_ skill: SkillInfo) -> some View {
        let isPinned = state.store.pinnedSkillPaths.contains(skill.path)
        let activeScript = skill.scripts.first(where: { $0.path == state.selectedSkillScriptPath }) ?? skill.scripts.first
        let busy = state.runner.isRunning
        let canRunAI = state.preferredCLI != nil || !state.store.settings.customAICLITemplate.isEmpty

        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color(red: 0.72, green: 0.52, blue: 1.0).opacity(0.20))
                        Image(systemName: skill.hasScripts ? "wand.and.stars" : "sparkles")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(Color(red: 0.78, green: 0.60, blue: 1.0))
                    }
                    .frame(width: 40, height: 40)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(skill.name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(palette.textPrimary)
                            tagBadge(skill.sourceLabel)
                            if skill.hasScripts {
                                tagBadge("\(skill.scripts.count) 个脚本", tint: Color.green)
                            }
                        }
                        Text(skill.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(palette.textTertiary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        state.store.togglePinSkill(skill.path)
                        state.refreshResults()
                    } label: {
                        Image(systemName: isPinned ? "pin.fill" : "pin")
                            .foregroundColor(isPinned ? palette.accent : palette.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help(isPinned ? "取消置顶" : "置顶此 Skill")
                    .accessibilityLabel(isPinned ? "取消置顶此 Skill" : "置顶此 Skill")
                }

                if !skill.description.isEmpty {
                    Text(skill.description)
                        .font(.system(size: 12))
                        .foregroundColor(palette.textSecondary)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // 脚本选择与子命令快捷填充
                if !skill.scripts.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("可执行脚本")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(palette.textTertiary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(skill.scripts) { script in
                                    let selected = script.path == activeScript?.path
                                    Button {
                                        state.selectedSkillScriptPath = script.path
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "terminal")
                                                .font(.system(size: 10))
                                            Text(script.name)
                                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(selected ? palette.accentSoft : palette.surfaceElevated)
                                        .foregroundColor(selected ? palette.accent : palette.textPrimary)
                                        .cornerRadius(6)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6)
                                                .stroke(selected ? palette.accent.opacity(0.6) : palette.border, lineWidth: 0.7)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        if let script = activeScript {
                            if !script.hint.isEmpty {
                                Text(script.hint)
                                    .font(.system(size: 11))
                                    .foregroundColor(palette.textTertiary)
                            }
                            if !script.subcommands.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 5) {
                                        ForEach(script.subcommands, id: \.self) { sub in
                                            Button {
                                                state.skillArgsInput = sub + " "
                                                skillArgsFocused = true
                                            } label: {
                                                Text(sub)
                                                    .font(.system(size: 10, design: .monospaced))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(palette.surface)
                                                    .foregroundColor(palette.textSecondary)
                                                    .cornerRadius(4)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // 参数 / 任务输入框
                VStack(alignment: .leading, spacing: 5) {
                    Text(skill.hasScripts ? "脚本参数 / AI 任务描述" : "任务描述 / 参数")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(palette.textTertiary)
                    TextField(
                        skill.hasScripts ? "例如：shorturl https://example.com 或 --help" : "输入要交给该 Skill 处理的任务...",
                        text: $state.skillArgsInput
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(palette.textPrimary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(palette.terminalBG.opacity(0.6))
                    .cornerRadius(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(palette.border, lineWidth: 0.7)
                    )
                    .focused($skillArgsFocused)
                    .onSubmit {
                        if let script = activeScript {
                            state.runSkillScript(skill: skill, script: script, args: state.skillArgsInput)
                        } else {
                            state.runSkillWithAI(skill: skill, args: state.skillArgsInput)
                        }
                    }
                }

                // 操作按钮栏
                HStack(spacing: 8) {
                    if let script = activeScript {
                        actionButton(title: "运行脚本", icon: "play.fill", primary: true, disabled: busy) {
                            state.runSkillScript(skill: skill, script: script, args: state.skillArgsInput)
                        }
                    }
                    actionButton(
                        title: canRunAI ? "AI CLI 调用" : "复制 Prompt",
                        icon: "sparkles",
                        primary: activeScript == nil,
                        disabled: busy
                    ) {
                        if state.preferredCLI != nil || !state.store.settings.customAICLITemplate.isEmpty {
                            state.runSkillWithAI(skill: skill, args: state.skillArgsInput)
                        } else {
                            state.copySkillPrompt(skill: skill, args: state.skillArgsInput)
                        }
                    }
                    actionButton(title: "Prompt", icon: "doc.on.doc", primary: false) {
                        state.copySkillPrompt(skill: skill, args: state.skillArgsInput)
                    }
                    actionButton(title: "文档", icon: "doc.text", primary: false) {
                        NSWorkspace.shared.open(URL(fileURLWithPath: skill.path))
                        state.onHidePanel?()
                    }
                }

                if let cli = state.preferredCLI {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundColor(.green)
                        Text("当前 AI CLI：\(cli.name)")
                            .font(.system(size: 10))
                            .foregroundColor(palette.textTertiary)
                    }
                }

                // 文档正文节选预览
                if !skill.body.isEmpty {
                    Divider().overlay(palette.border)
                    Text("SKILL.md 摘要")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(palette.textTertiary)
                    Text(String(skill.body.prefix(900)))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(palette.textSecondary)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                }
            }
            .padding(14)
        }
    }

    // MARK: - 内置终端实时输出抽屉

    private var outputConsoleView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    state.showOutputDrawer = false
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(palette.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回详情")

                Text(state.runner.activeTitle.isEmpty ? "执行输出" : state.runner.activeTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(palette.textPrimary)
                    .lineLimit(1)

                Spacer()

                if state.runner.isRunning {
                    ProgressView()
                        .scaleEffect(0.6)
                    Button("中止") {
                        state.runner.cancel()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundColor(.red)
                } else if let code = state.runner.lastExitCode {
                    Text(code == 0 ? "成功" : "退出码 \(code)")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background((code == 0 ? Color.green : Color.red).opacity(0.2))
                        .foregroundColor(code == 0 ? .green : .red)
                        .cornerRadius(4)
                }

                if let ms = state.runner.durationMs {
                    Text("\(ms)ms")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(palette.textTertiary)
                }

                Button {
                    guard !state.runner.output.isEmpty else { return }
                    state.clipboardManager.copyToPasteboard(state.runner.output)
                    state.showToast("已复制输出内容")
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11))
                        .foregroundColor(palette.textSecondary)
                }
                .buttonStyle(.plain)
                .disabled(state.runner.output.isEmpty)
                .opacity(state.runner.output.isEmpty ? 0.4 : 1)
                .help("复制输出")
                .accessibilityLabel("复制输出")
            }

            if !state.runner.lastCommand.isEmpty {
                Text("$ \(state.runner.lastCommand)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(palette.textTertiary)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }

            GeometryReader { outer in
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(state.runner.output.isEmpty ? (state.runner.isRunning ? "正在执行..." : "（无输出）") : state.runner.output)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundColor(palette.terminalText)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .padding(10)
                            Color.clear
                                .frame(height: 1)
                                .id("consoleBottom")
                                .background(
                                    GeometryReader { geo in
                                        Color.clear.preference(
                                            key: ConsoleBottomOffsetKey.self,
                                            value: geo.frame(in: .named("consoleScroll")).maxY
                                        )
                                    }
                                )
                        }
                    }
                    .coordinateSpace(name: "consoleScroll")
                    .onPreferenceChange(ConsoleBottomOffsetKey.self) { bottomY in
                        let nearBottom = bottomY <= outer.size.height + 24
                        if nearBottom != consoleAtBottom {
                            consoleAtBottom = nearBottom
                        }
                    }
                    .onChange(of: state.runner.output) { _, _ in
                        if consoleAtBottom {
                            proxy.scrollTo("consoleBottom", anchor: .bottom)
                        }
                    }
                    .onAppear {
                        consoleAtBottom = true
                        proxy.scrollTo("consoleBottom", anchor: .bottom)
                    }
                }
            }
            .background(palette.terminalBG)
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(palette.border, lineWidth: 0.7)
            )
        }
        .padding(14)
    }

    // MARK: - 计算器 / 换算详情

    private func calculatorDetailView(expression: String, result: String, details: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(expression)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(palette.textSecondary)
                Text(result)
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundColor(palette.textPrimary)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(palette.surfaceElevated)
            .cornerRadius(12)

            if expression.hasPrefix("#"), let color = nsColor(fromHex: expression) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(nsColor: color))
                    .frame(height: 52)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.border, lineWidth: 1))
            }

            metaRows(details)

            actionButton(title: "复制结果", icon: "doc.on.doc", primary: true) {
                state.clipboardManager.copyToPasteboard(result)
                state.showToast("已复制：\(result)")
            }
            Spacer()
        }
        .padding(14)
    }

    // MARK: - 剪贴板预览

    private func clipboardDetailView(_ entry: ClipboardEntry) -> some View {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let kindText: String
        switch entry.kind {
        case .url: kindText = "链接"
        case .color: kindText = "颜色"
        case .code: kindText = "代码"
        case .image: kindText = "图片"
        case .file: kindText = "文件"
        default: kindText = "文本"
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                tagBadge(entry.isPinned ? "已置顶" : kindText)
                if !entry.sourceApp.isEmpty {
                    Text("来自 \(entry.sourceApp)")
                        .font(.system(size: 11))
                        .foregroundColor(palette.textTertiary)
                }
                Spacer()
                Text(df.string(from: entry.createdAt))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(palette.textTertiary)
            }

            if entry.kind == .image, let path = entry.imagePath, let image = ImageFileCache.shared.image(at: path) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 180)
                    .background(palette.surface)
                    .cornerRadius(10)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.border, lineWidth: 0.6))
            } else if entry.kind == .color, let nsColor = nsColor(fromHex: entry.content.trimmingCharacters(in: .whitespacesAndNewlines)) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(nsColor: nsColor))
                    .frame(height: 60)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.border, lineWidth: 1))
            }

            ScrollView {
                Text(entry.content)
                    .font(.system(size: 12, design: (entry.kind == .code || entry.kind == .file) ? .monospaced : .default))
                    .foregroundColor(palette.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(10)
            }
            .background(palette.surface)
            .cornerRadius(10)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.border, lineWidth: 0.6))

            HStack(spacing: 8) {
                Text("\(entry.content.count) 字符")
                    .font(.system(size: 10))
                    .foregroundColor(palette.textTertiary)
                Spacer()
                actionButton(title: entry.isPinned ? "取消置顶" : "置顶", icon: entry.isPinned ? "pin.slash" : "pin", primary: false) {
                    _ = state.togglePinSelectedClipboardEntry()
                }
                actionButton(title: "复制", icon: "doc.on.doc", primary: true) {
                    state.clipboardManager.copyEntryToPasteboard(entry)
                    state.showToast("已复制")
                }
            }

            Text("\(state.store.settings.autoPasteOnSelect ? "⏎ 粘贴到前台应用" : "⏎ 复制并关闭") · ⌘⏎ 仅复制 · ⌘⌫ 删除 · ⌘P 置顶")
                .font(.system(size: 10))
                .foregroundColor(palette.textTertiary)
        }
        .padding(14)
    }

    // MARK: - 其他预览卡片

    private func snippetDetailView(_ sn: Snippet, expanded: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(sn.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(palette.textPrimary)
                    Spacer()
                    tagBadge(sn.keyword)
                }
                metaRows([("分类", sn.category), ("原始模板", sn.content)])
                Text("展开预览")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(palette.textTertiary)
                Text(expanded)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(palette.textPrimary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.surfaceElevated)
                    .cornerRadius(10)
                    .textSelection(.enabled)
            }
            .padding(14)
        }
    }

    private func fileDetailView(path: String, isDirectory: Bool, item: SearchItem) -> some View {
        let meta = FileSearchService.fileMetadata(at: path)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ItemIconView(item: item, palette: palette, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(palette.textPrimary)
                    Text(isDirectory ? "文件夹" : "文件")
                        .font(.system(size: 11))
                        .foregroundColor(palette.textTertiary)
                }
                Spacer()
            }
            metaRows(meta)
            HStack(spacing: 8) {
                actionButton(title: "打开", icon: "arrow.up.right.square", primary: true) {
                    NSWorkspace.shared.open(URL(fileURLWithPath: path))
                    state.onHidePanel?()
                }
                actionButton(title: "访达", icon: "folder", primary: false) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    state.onHidePanel?()
                }
                actionButton(title: "终端", icon: "terminal", primary: false) {
                    state.openInTerminal(path)
                    state.onHidePanel?()
                }
            }
            Spacer()
        }
        .padding(14)
    }

    private func appDetailView(path: String, bundleId: String, item: SearchItem) -> some View {
        let count = state.store.usageCounts["app:\(bundleId.isEmpty ? path : bundleId)", default: 0]
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ItemIconView(item: item, palette: palette, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(palette.textPrimary)
                    if !bundleId.isEmpty {
                        Text(bundleId)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(palette.textTertiary)
                    }
                }
                Spacer()
            }
            metaRows([
                ("应用路径", path),
                ("使用次数", "\(count) 次")
            ])
            HStack(spacing: 8) {
                actionButton(title: "启动", icon: "arrow.up.forward.app", primary: true) {
                    state.performItem(item, secondary: false, confirmed: true)
                }
                actionButton(title: "在访达中显示", icon: "folder", primary: false) {
                    state.performItem(item, secondary: true, confirmed: true)
                }
            }
            Spacer()
        }
        .padding(14)
    }

    private func shellPreviewView(command: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("内置终端执行", systemImage: "terminal.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(palette.textPrimary)
            Text("按回车即可在 Velo 内部直接运行以下命令并实时流式查看输出，无需切换终端窗口。")
                .font(.system(size: 12))
                .foregroundColor(palette.textSecondary)
            Text(command.isEmpty ? "> ls -la" : "$ \(command)")
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(palette.terminalText)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.terminalBG)
                .cornerRadius(10)
            Spacer()
        }
        .padding(14)
    }

    private func workflowDetailView(_ wf: WorkflowItem, arg: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(wf.name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(palette.textPrimary)
            metaRows([
                ("触发关键词", wf.keyword),
                ("参数", arg.isEmpty ? "（无）" : arg),
                ("类型", wf.isScriptFilter ? "Script Filter" : "Keyword Script")
            ])
            Text("脚本内容")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(palette.textTertiary)
            ScrollView {
                Text(wf.script)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(palette.terminalText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(palette.terminalBG)
            .cornerRadius(8)
        }
        .padding(14)
    }

    private func workflowResultDetailView(wf: WorkflowItem, arg: String, valid: Bool, pronunciation: String?, item: SearchItem) -> some View {
        var hints: [String] = []
        if valid {
            if let action = wf.actionScript, !action.isEmpty {
                hints.append("⏎ 执行动作")
            } else if !arg.isEmpty {
                hints.append("⏎ 复制并关闭")
            }
            if !arg.isEmpty { hints.append("⌘C 复制") }
        }
        if let pronunciation, !pronunciation.isEmpty {
            hints.append("⌥⏎ 读音")
        }
        let hintText = hints.joined(separator: " · ")
        let samePronunciation = pronunciation != nil && pronunciation == arg

        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ItemIconView(item: item, palette: palette, size: 42)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(palette.textPrimary)
                            .textSelection(.enabled)
                        if !item.subtitle.isEmpty {
                            Text(item.subtitle)
                                .font(.system(size: 12))
                                .foregroundColor(palette.textSecondary)
                                .textSelection(.enabled)
                        }
                    }
                    Spacer()
                    tagBadge(valid ? wf.name : "不可用", tint: valid ? palette.accent : .orange)
                }

                if let pronunciation, !pronunciation.isEmpty, !samePronunciation {
                    HStack(spacing: 8) {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(palette.accent)
                        Text("读音：\(pronunciation)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(palette.textPrimary)
                            .lineLimit(2)
                            .textSelection(.enabled)
                        Spacer()
                        actionButton(title: "播放读音", icon: "speaker.wave.2.fill", primary: false) {
                            state.playPronunciation(pronunciation)
                        }
                    }
                    .padding(10)
                    .background(palette.surface)
                    .cornerRadius(8)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border, lineWidth: 0.6))
                }

                if !arg.isEmpty {
                    Text("结果内容（可复制）")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(palette.textTertiary)
                    Text(arg)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(palette.textPrimary)
                        .textSelection(.enabled)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.surfaceElevated)
                        .cornerRadius(10)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.border, lineWidth: 0.6))
                    HStack(spacing: 8) {
                        if valid {
                            actionButton(title: "复制结果", icon: "doc.on.doc", primary: true) {
                                state.clipboardManager.copyToPasteboard(arg)
                                state.showToast("已复制结果：\(arg)")
                            }
                        }
                        if samePronunciation, let pronunciation {
                            actionButton(title: "播放读音", icon: "speaker.wave.2.fill", primary: false) {
                                state.playPronunciation(pronunciation)
                            }
                        }
                        if !hintText.isEmpty {
                            Text(hintText)
                                .font(.system(size: 10))
                                .foregroundColor(palette.textTertiary)
                        }
                    }
                } else {
                    Text("该结果没有可复制的参数")
                        .font(.system(size: 11))
                        .foregroundColor(palette.textTertiary)
                }
            }
            .padding(14)
        }
    }

    private func workflowPronunciationDetailView(wf: WorkflowItem, text: String, pronunciation: String, item: SearchItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ItemIconView(item: item, palette: palette, size: 42)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(palette.textPrimary)
                            .textSelection(.enabled)
                        Text(text)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(palette.textSecondary)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    tagBadge(wf.name)
                }

                HStack(spacing: 8) {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(palette.accent)
                    Text("读音：\(pronunciation)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(palette.textPrimary)
                    Spacer()
                    actionButton(title: "播放读音", icon: "speaker.wave.2.fill", primary: true) {
                        state.playPronunciation(pronunciation)
                    }
                }
                .padding(12)
                .background(palette.surfaceElevated)
                .cornerRadius(10)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.border, lineWidth: 0.6))

                if !text.isEmpty {
                    HStack(spacing: 8) {
                        actionButton(title: "复制原词", icon: "doc.on.doc", primary: false) {
                            state.clipboardManager.copyToPasteboard(text)
                            state.showToast("已复制：\(text)")
                        }
                        Text("⏎ 播放读音 · ⌘C 复制原词 · ⌥⏎ 读音")
                            .font(.system(size: 10))
                            .foregroundColor(palette.textTertiary)
                    }
                }
            }
            .padding(14)
        }
    }

    private func dictionaryDetailView(word: String, definition: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(word)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(palette.textPrimary)
                Text(definition)
                    .font(.system(size: 12.5))
                    .foregroundColor(palette.textSecondary)
                    .lineSpacing(4)
                    .textSelection(.enabled)
            }
            .padding(14)
        }
    }

    private func processDetailView(pid: Int32, name: String, cpu: String, memory: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(name)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(palette.textPrimary)
            metaRows([
                ("进程 PID", "\(pid)"),
                ("CPU 占用", "\(cpu)%"),
                ("内存占用", "\(memory)%")
            ])
            Text("按回车后需再次确认，将发送 SIGTERM 安全终止该进程。")
                .font(.system(size: 11))
                .foregroundColor(palette.textTertiary)
            Spacer()
        }
        .padding(14)
    }

    private func projectDetailView(name: String, path: String, editorApp: String, item: SearchItem) -> some View {
        let editorName = ((editorApp as NSString).lastPathComponent as NSString).deletingPathExtension
        let count = state.store.usageCounts["proj:\(path)", default: 0]
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ItemIconView(item: item, palette: palette, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(palette.textPrimary)
                    Text("默认使用 \(editorName) 打开")
                        .font(.system(size: 11))
                        .foregroundColor(palette.textTertiary)
                }
                Spacer()
            }
            metaRows([
                ("项目路径", path),
                ("编辑器", editorApp),
                ("打开次数", "\(count) 次")
            ])
            HStack(spacing: 8) {
                actionButton(title: "用 \(editorName) 打开", icon: "chevron.left.forwardslash.chevron.right", primary: true) {
                    state.store.recordUsage(for: "proj:\(path)")
                    state.openProject(path: path, withApp: editorApp, name: name)
                    state.onHidePanel?()
                }
                actionButton(title: "终端", icon: "terminal", primary: false) {
                    state.openInTerminal(path)
                    state.onHidePanel?()
                }
                actionButton(title: "访达", icon: "folder", primary: false) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    state.onHidePanel?()
                }
            }
            Spacer()
        }
        .padding(14)
    }

    private func genericDetailView(_ item: SearchItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ItemIconView(item: item, palette: palette, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(palette.textPrimary)
                        Text(item.category.displayName)
                            .font(.system(size: 11))
                            .foregroundColor(palette.textTertiary)
                    }
                }
                Text(item.subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(palette.textSecondary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
    }

    private var emptyDetailView: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 28))
                .foregroundColor(palette.textTertiary)
            Text("Velo · 新一代效率启动器")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(palette.textSecondary)
            Text("输入 / 或 sk 直接调用本机 AI Skills")
                .font(.system(size: 11))
                .foregroundColor(palette.textTertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func metaRows(_ rows: [(String, String)]) -> some View {
        VStack(spacing: 6) {
            ForEach(rows, id: \.0) { row in
                HStack(alignment: .top) {
                    Text(row.0)
                        .font(.system(size: 11))
                        .foregroundColor(palette.textTertiary)
                        .frame(width: 72, alignment: .leading)
                    Text(row.1)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(palette.textSecondary)
                        .lineLimit(3)
                        .textSelection(.enabled)
                        .help(row.1)
                    Spacer()
                }
            }
        }
        .padding(10)
        .background(palette.surface)
        .cornerRadius(8)
    }

    private func tagBadge(_ text: String, tint: Color? = nil) -> some View {
        let color = tint ?? palette.accent
        return Text(text)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.16))
            .foregroundColor(color)
            .cornerRadius(4)
    }

    private func actionButton(title: String, icon: String, primary: Bool, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(primary ? palette.accent : palette.surfaceElevated)
            .foregroundColor(primary ? palette.accentText : palette.textPrimary)
            .cornerRadius(7)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
    }

    private func nsColor(fromHex raw: String) -> NSColor? {
        var hex = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("#") { hex.removeFirst() }
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard hex.count == 6, let val = UInt32(hex, radix: 16) else { return nil }
        return NSColor(
            red: CGFloat((val >> 16) & 0xFF) / 255.0,
            green: CGFloat((val >> 8) & 0xFF) / 255.0,
            blue: CGFloat(val & 0xFF) / 255.0,
            alpha: 1.0
        )
    }
}

private struct ConsoleBottomOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}
