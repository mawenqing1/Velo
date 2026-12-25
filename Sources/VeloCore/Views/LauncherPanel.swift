import AppKit
import SwiftUI

/// 无边框浮动启动器面板（支持毛玻璃、失焦自动隐藏、鼠标所在屏幕居中）
public final class LauncherPanel: NSPanel {
    public var onHideRequested: (() -> Void)?

    public init<Content: View>(rootView: Content) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 840, height: 520),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        animationBehavior = .utilityWindow

        let host = NSHostingView(rootView: rootView)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        host.layer?.cornerRadius = 18
        host.layer?.masksToBounds = true
        contentView = host
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }

    public override func resignKey() {
        super.resignKey()
        guard isVisible else { return }
        onHideRequested?()
    }

    /// 展示前同步目标尺寸，避免先按默认宽度显示再闪跳
    public func syncContentSize(showRightPane: Bool) {
        let target = NSSize(width: showRightPane ? 840 : 620, height: 520)
        guard abs(frame.width - target.width) > 0.5 || abs(frame.height - target.height) > 0.5 else { return }
        setContentSize(target)
    }

    public func positionOnActiveScreen() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let margin: CGFloat = 20
        let x = min(max(visible.minX + margin, visible.midX - frame.width / 2), max(visible.minX + margin, visible.maxX - frame.width - margin))
        let preferredY = visible.maxY - frame.height - visible.height * 0.14
        let minY = visible.minY + 40
        let maxY = max(minY, visible.maxY - frame.height - margin)
        let y = min(max(minY, preferredY), maxY)
        setFrameOrigin(NSPoint(x: x, y: y))
    }
}
