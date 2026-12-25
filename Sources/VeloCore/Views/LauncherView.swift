import SwiftUI
import AppKit

/// Velo 主悬浮窗界面
public struct LauncherView: View {
    @ObservedObject public var state: LauncherState
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isSearchFocused: Bool
    @State private var scrollWindowTop = 0
    private let visibleRows = 8

    public init(state: LauncherState) {
        self.state = state
    }

    private var palette: ThemePalette {
        ThemePalette.palette(for: state.store.settings.theme)
    }

    private var showRightPane: Bool {
        state.store.settings.showPreviewPane || state.showOutputDrawer
    }

    public var body: some View {
        ZStack {
            // 原生毛玻璃与主题着色层；降低透明度开启时改用不透明底色
            if reduceTransparency {
                palette.opaqueBackground
            } else {
                VisualEffectBackground(material: palette.material)
                palette.backgroundTint
            }

            VStack(spacing: 0) {
                searchHeader
                if shouldShowModeBar {
                    modeBar
                }
                Divider().overlay(palette.border)

                HStack(spacing: 0) {
                    resultList
                        .frame(width: showRightPane ? 380 : nil)
                        .frame(maxWidth: showRightPane ? 380 : .infinity, maxHeight: .infinity)

                    if showRightPane {
                        Divider().overlay(palette.border)
                        DetailPaneView(state: state, palette: palette)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }

                Divider().overlay(palette.border)
                footerBar
            }

            // ⌘K 动作菜单浮层
            if state.showActionMenu {
                actionMenuOverlay
            }

            // 危险操作二次确认浮层
            if let confirmItem = state.pendingConfirmItem {
                confirmOverlay(item: confirmItem)
            }
        }
        .background(WindowSizeSyncView(size: CGSize(width: showRightPane ? 840 : 620, height: 520)))
        .frame(width: showRightPane ? 840 : 620, height: 520)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(palette.border, lineWidth: 1)
        )
        .preferredColorScheme(palette.isDark ? .dark : .light)
        .onAppear {
            state.onFocusSearch = {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                    isSearchFocused = true
                }
            }
            isSearchFocused = true
            state.searchFieldFocused = true
        }
        .onChange(of: isSearchFocused) { _, focused in
            state.searchFieldFocused = focused
        }
        .onChange(of: state.showActionMenu) { _, _ in
            syncFocusForOverlay()
        }
        .onChange(of: state.pendingConfirmItem?.id) { _, _ in
            syncFocusForOverlay()
        }
        .onChange(of: state.showOutputDrawer) { _, _ in
            syncFocusForOverlay()
        }
    }

    private func syncFocusForOverlay() {
        let overlayOpen = state.showActionMenu || state.pendingConfirmItem != nil || state.showOutputDrawer
        if overlayOpen {
            isSearchFocused = false
        } else {
            state.onFocusSearch?()
        }
    }

    // MARK: - 顶部搜索栏

    private var searchPlaceholder: String {
        switch state.activeMode {
        case .skills:
            return "搜索 Skills 名称/描述，⏎ 运行或 AI 调用..."
        case .clipboard:
            return "搜索剪贴板历史（⌘⌫ 删除 · ⌘P 置顶）..."
        case .snippets:
            return "搜索文本片段..."
        case .projects:
            return "搜索项目名称，⏎ 用默认编辑器打开..."
        case .files:
            return "输入 ~/、/Applications 等路径浏览目录，或输入关键词搜索文件..."
        case .process:
            return "搜索进程名或路径..."
        case .shell:
            return "输入 Shell 命令，⏎ 在面板内执行..."
        case .dictionary:
            return "输入 def 英文单词查询词典释义..."
        case .workflow:
            return "选择工作流结果项，⏎ 执行后续动作..."
        case .all:
            return "搜索应用、文件、计算、剪贴板，或输入 / 直接调用 Skill（! 强制综合搜索）..."
        }
    }

    private var searchHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: state.activeMode.symbolName)
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(state.activeMode == .skills ? Color(red: 0.78, green: 0.60, blue: 1.0) : palette.accent)
                .frame(width: 24)

            if state.activeMode != .all {
                Text(state.activeMode.badgeText)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(palette.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(palette.accentSoft)
                    .cornerRadius(6)
            }

            TextField(searchPlaceholder, text: $state.query)
                .textFieldStyle(.plain)
                .font(.system(size: 19, weight: .regular))
                .foregroundColor(palette.textPrimary)
                .focused($isSearchFocused)
                .accessibilityLabel("搜索")

            if state.isLoading || state.isScriptFilterLoading {
                ProgressView()
                    .scaleEffect(0.55)
                    .frame(width: 16, height: 16)
            }

            if !state.query.isEmpty {
                Button {
                    state.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundColor(palette.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")
            }

            // 快速切换 Skills 模式徽标（保留当前输入关键词）
            Button {
                state.toggleSkillsMode()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                    Text("\(state.allSkills.count)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                }
                .foregroundColor(state.activeMode == .skills ? .white : palette.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(state.activeMode == .skills ? Color(red: 0.46, green: 0.28, blue: 0.82) : palette.surfaceElevated)
                )
            }
            .buttonStyle(.plain)
            .help("浏览与直接调用本机 AI Skills (输入 / 或 sk)")
            .accessibilityLabel("切换 Skills 模式，共 \(state.allSkills.count) 个")
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private var shouldShowModeBar: Bool {
        state.query.isEmpty && state.forcedMode == .all && state.activeMode == .all
    }

    // MARK: - 模式切换条

    private var modeChips: [(id: String, mode: SearchMode, title: String)] {
        [
            ("all", .all, "全部"),
            ("skills", .skills, "Skills"),
            ("clipboard", .clipboard, "剪贴板"),
            ("snippets", .snippets, "片段"),
            ("projects", .projects, "项目"),
            ("files", .files, "文件"),
            ("process", .process, "进程"),
            ("shell", .shell, "终端")
        ]
    }

    private func isActiveChip(_ mode: SearchMode) -> Bool {
        if mode == .all {
            return state.activeMode == .all && state.forcedMode == .all
        }
        return state.activeMode == mode
    }

    private var modeBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(modeChips, id: \.id) { chip in
                    let active = isActiveChip(chip.mode)
                    Button {
                        state.switchMode(chip.mode)
                    } label: {
                        Text(chip.title)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(active ? palette.accent : palette.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(active ? palette.accentSoft : palette.surface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .stroke(active ? palette.accent.opacity(0.45) : Color.clear, lineWidth: 0.6)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("切换到\(chip.title)模式")
                }
            }
            .padding(.horizontal, 18)
        }
        .padding(.bottom, 8)
    }

    private var emptyHint: String {
        switch state.activeMode {
        case .skills:
            return "输入 / 或 sk 搜索并运行本机 Skill"
        case .clipboard:
            return "输入 cb 或按剪贴板快捷键打开历史"
        case .snippets:
            return "输入 sn 展开日期、UUID、时间戳或自定义模板"
        case .projects:
            return "输入 code 关键词搜索项目目录"
        case .files:
            return "输入 ~/ 或 /Applications 浏览目录，find 关键词调用 Spotlight"
        case .process:
            return "输入 kill 关键词过滤进程"
        case .shell:
            return "输入 > 命令，回车直接执行"
        case .dictionary:
            return "输入 def 单词查询系统词典"
        case .workflow:
            return "该工作流没有返回可选项"
        case .all:
            return "试试 /skills、cb 剪贴板、sn 片段、> 命令；! 可绕过前缀冲突"
        }
    }

    // MARK: - 左侧结果列表

    private var resultList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    if state.results.isEmpty {
                        VStack(spacing: 8) {
                            if state.isLoading {
                                ProgressView()
                                    .scaleEffect(0.8)
                                Text("正在搜索...")
                                    .font(.system(size: 13))
                                    .foregroundColor(palette.textSecondary)
                            } else {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 24))
                                    .foregroundColor(palette.textTertiary)
                                Text("没有匹配的结果")
                                    .font(.system(size: 13))
                                    .foregroundColor(palette.textSecondary)
                                Text(emptyHint)
                                    .font(.system(size: 11))
                                    .foregroundColor(palette.textTertiary)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 90)
                    } else {
                        ForEach(Array(state.results.enumerated()), id: \.element.id) { index, item in
                            resultRow(index: index, item: item, isSelected: index == state.selectedIndex)
                                .id(item.id)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }
            .coordinateSpace(name: "resultScroll")
            .onPreferenceChange(RowOffsetPreferenceKey.self) { offsets in
                let visibleTop = offsets
                    .filter { $0.value + 46 > 0 }
                    .min { $0.key < $1.key }?
                    .key ?? 0
                if visibleTop != scrollWindowTop {
                    scrollWindowTop = visibleTop
                }
            }
            .onChange(of: state.scrollResetCounter) { _, _ in
                scrollWindowTop = 0
                DispatchQueue.main.async {
                    if let firstID = state.results.first?.id {
                        proxy.scrollTo(firstID, anchor: .top)
                    }
                }
            }
            .onChange(of: state.scrollRequest) { _, _ in
                guard !state.results.isEmpty else { return }
                let index = state.selectedIndex
                let count = state.results.count
                if index < scrollWindowTop {
                    scrollWindowTop = index
                    scrollRow(proxy: proxy, id: state.results[index].id)
                } else if index >= scrollWindowTop + visibleRows {
                    let newTop = max(0, min(index - visibleRows + 1, max(0, count - visibleRows)))
                    scrollWindowTop = newTop
                    scrollRow(proxy: proxy, id: state.results[newTop].id)
                }
            }
        }
    }

    private func scrollRow(proxy: ScrollViewProxy, id: String) {
        if reduceMotion {
            proxy.scrollTo(id, anchor: .top)
        } else {
            withAnimation(.easeOut(duration: 0.08)) {
                proxy.scrollTo(id, anchor: .top)
            }
        }
    }

    private func pronunciation(for item: SearchItem) -> String? {
        switch item.payload {
        case .workflowPronunciation(_, _, let pronunciation):
            return pronunciation.isEmpty ? nil : pronunciation
        case .workflowResult(_, _, _, let pronunciation):
            guard let pronunciation, !pronunciation.isEmpty else { return nil }
            return pronunciation
        default:
            return nil
        }
    }

    private func resultRow(index: Int, item: SearchItem, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                ItemIconView(item: item, palette: palette, size: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                        .foregroundColor(palette.textPrimary)
                        .lineLimit(1)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.system(size: 11))
                            .foregroundColor(palette.textSecondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)
            }
            .overlay(
                RowClickCatcher(
                    onSingle: {
                        if state.selectedIndex != index {
                            state.selectAndSync(index: index)
                        }
                    },
                    onDouble: {
                        state.activateItemAt(index, secondary: false)
                    }
                )
                .accessibilityHidden(true)
            )
            .accessibilityElement(children: .combine)
            .accessibilityLabel(item.subtitle.isEmpty ? item.title : "\(item.title)，\(item.subtitle)")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])

            if let pronunciation = pronunciation(for: item) {
                let showLabel = pronunciation != item.title && pronunciation.count <= 18
                Button {
                    state.playPronunciation(pronunciation)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 10, weight: .semibold))
                        if showLabel {
                            Text(pronunciation)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .lineLimit(1)
                        }
                    }
                    .foregroundColor(palette.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(palette.accentSoft))
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("点击播放读音：\(pronunciation)")
                .accessibilityLabel("播放读音 \(pronunciation)")
            }

            if !item.badge.isEmpty {
                Text(item.badge)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(isSelected ? palette.accent : palette.textTertiary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(isSelected ? palette.accentSoft : palette.surface)
                    )
            }

            if index < 9 {
                Text("⌘\(index + 1)")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundColor(palette.textTertiary.opacity(isSelected ? 0.9 : 0.55))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? palette.surfaceElevated : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(isSelected ? palette.accent.opacity(0.4) : Color.clear, lineWidth: 0.7)
        )
        .background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: RowOffsetPreferenceKey.self,
                    value: [index: geo.frame(in: .named("resultScroll")).minY]
                )
            }
        )
    }

    // MARK: - 底部快捷键提示条

    private var footerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                Circle()
                    .fill(state.runner.isRunning ? Color.orange : Color.green)
                    .frame(width: 6, height: 6)
                Text("Velo")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(palette.textSecondary)
                Text("· \(state.appCount) 应用 · \(state.allSkills.count) Skills")
                    .font(.system(size: 10.5))
                    .foregroundColor(palette.textTertiary)
                    .lineLimit(1)
            }

            Spacer()

            if state.activeMode == .clipboard {
                hintPair(key: "⌘⌫", label: "删除")
                hintPair(key: "⌘P", label: "置顶")
            }
            hintPair(key: "⏎", label: "执行")
            hintPair(key: "⌘⏎", label: "次操作")
            hintPair(key: "⌘K", label: "动作")

            Button {
                state.onOpenSettings?()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12))
                    .foregroundColor(palette.textSecondary)
            }
            .buttonStyle(.plain)
            .help("打开设置 (⌘,)")
            .accessibilityLabel("打开设置")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(palette.surface.opacity(0.5))
    }

    private func hintPair(key: String, label: String) -> some View {
        HStack(spacing: 4) {
            KeyCapView(text: key, palette: palette)
            Text(label)
                .font(.system(size: 10.5))
                .foregroundColor(palette.textTertiary)
        }
    }

    // MARK: - ⌘K 动作菜单

    private var actionMenuOverlay: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.black.opacity(0.28)
                .onTapGesture { state.showActionMenu = false }

            VStack(alignment: .leading, spacing: 2) {
                Text("快捷动作")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(palette.textTertiary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)

                ForEach(Array(state.currentActions.enumerated()), id: \.element.id) { idx, action in
                    let selected = idx == state.actionMenuIndex
                    Button {
                        state.showActionMenu = false
                        action.handler()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: action.symbolName)
                                .font(.system(size: 12))
                                .foregroundColor(action.isDestructive ? .red : palette.accent)
                                .frame(width: 18)
                            Text(action.title)
                                .font(.system(size: 12.5))
                                .foregroundColor(action.isDestructive ? .red : palette.textPrimary)
                            Spacer()
                            if !action.shortcutHint.isEmpty {
                                KeyCapView(text: action.shortcutHint, palette: palette)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(selected ? palette.surfaceElevated : Color.clear)
                        .cornerRadius(7)
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        if hovering {
                            state.actionMenuIndex = idx
                        }
                    }
                }
            }
            .padding(8)
            .frame(width: 260)
            .background(
                VisualEffectBackground(material: .menu, blendingMode: .withinWindow)
                    .overlay(palette.backgroundTint.opacity(0.85))
            )
            .cornerRadius(12)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.border, lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
            .padding(.trailing, 18)
            .padding(.bottom, 42)
        }
    }

    // MARK: - 危险操作二次确认

    private func confirmOverlay(item: SearchItem) -> some View {
        ZStack {
            Color.black.opacity(0.4)
                .onTapGesture { state.cancelPendingConfirm() }

            VStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 28))
                    .foregroundColor(.orange)
                Text("确认执行「\(item.title)」？")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(palette.textPrimary)
                Text(item.subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(palette.textSecondary)
                    .frame(maxWidth: 360)
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button("取消 (Esc)") {
                        state.cancelPendingConfirm()
                    }
                    .buttonStyle(.bordered)
                    Button("确认执行 (⏎)") {
                        state.activateSelected(secondary: false)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }
            }
            .padding(24)
            .background(
                VisualEffectBackground(material: .hudWindow, blendingMode: .withinWindow)
                    .overlay(palette.backgroundTint)
            )
            .frame(maxWidth: 420)
            .cornerRadius(14)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.border, lineWidth: 1))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("确认执行 \(item.title)")
        }
    }
}

private struct RowOffsetPreferenceKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct WindowSizeSyncView: NSViewRepresentable {
    let size: CGSize

    func makeNSView(context: Context) -> NSView {
        NSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let window = nsView.window else { return }
            let target = NSSize(width: size.width, height: size.height)
            let current = window.contentRect(forFrameRect: window.frame).size
            guard abs(current.width - target.width) > 0.5 || abs(current.height - target.height) > 0.5 else { return }
            let oldFrame = window.frame
            window.setContentSize(target)
            var frame = window.frame
            frame.origin.x = oldFrame.midX - frame.width / 2
            frame.origin.y = oldFrame.maxY - frame.height
            window.setFrame(frame, display: true)
        }
    }
}

/// 用 AppKit 点击事件区分单击/双击，避免 SwiftUI 双击手势拖慢单击选中
private struct RowClickCatcher: NSViewRepresentable {
    let onSingle: () -> Void
    let onDouble: () -> Void

    func makeNSView(context: Context) -> RowClickView {
        let view = RowClickView()
        view.onSingle = onSingle
        view.onDouble = onDouble
        return view
    }

    func updateNSView(_ nsView: RowClickView, context: Context) {
        nsView.onSingle = onSingle
        nsView.onDouble = onDouble
    }
}

private final class RowClickView: NSView {
    var onSingle: (() -> Void)?
    var onDouble: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            onDouble?()
        } else {
            onSingle?()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }
}
