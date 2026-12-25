import AppKit

/// 独立于启动器面板的轻量 HUD，面板隐藏后仍能看到反馈
public final class ToastHUD {
    public static let shared = ToastHUD()

    private var panel: NSPanel?
    private var dismissWork: DispatchWorkItem?

    private init() {}

    public func show(_ message: String, duration: TimeInterval = 2.2) {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        dismissWork?.cancel()
        ensurePanel()
        guard let panel, let label = panel.contentView?.subviews.compactMap({ $0 as? NSTextField }).first else {
            return
        }
        label.stringValue = text
        let maxWidth: CGFloat = 560
        let attr = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white
        ])
        let bounding = attr.boundingRect(
            with: NSSize(width: maxWidth, height: 200),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let labelWidth = ceil(min(maxWidth, bounding.width)) + 2
        let labelHeight = ceil(bounding.height) + 2
        let panelSize = NSSize(width: labelWidth + 28, height: labelHeight + 14)
        panel.setContentSize(panelSize)
        label.frame = NSRect(x: 14, y: 7, width: labelWidth, height: labelHeight)
        label.maximumNumberOfLines = 3
        label.lineBreakMode = .byWordWrapping

        if let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main {
            let visible = screen.visibleFrame
            let x = visible.midX - panelSize.width / 2
            // 启动器面板可见时放到屏幕底部，避免遮挡顶部搜索框
            let panelVisible = NSApp.windows.contains { $0 is LauncherPanel && $0.isVisible }
            let y = panelVisible ? visible.minY + 80 : visible.maxY - panelSize.height - 28
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in
            self?.panel?.orderOut(nil)
        }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func ensurePanel() {
        guard panel == nil else { return }
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 42),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 42))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.80).cgColor
        container.layer?.cornerRadius = 10
        container.layer?.masksToBounds = true
        let label = NSTextField(wrappingLabelWithString: "")
        label.isEditable = false
        label.isSelectable = false
        label.drawsBackground = false
        label.isBordered = false
        label.textColor = .white
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.alignment = .center
        label.autoresizingMask = [.width, .height]
        container.addSubview(label)
        p.contentView = container
        panel = p
    }
}
