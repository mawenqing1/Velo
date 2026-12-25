import SwiftUI
import AppKit

/// 主题色板定义
public struct ThemePalette {
    public let isDark: Bool
    public let material: NSVisualEffectView.Material
    public let backgroundTint: Color
    public let surface: Color
    public let surfaceElevated: Color
    public let accent: Color
    public let accentSoft: Color
    public let textPrimary: Color
    public let textSecondary: Color
    public let textTertiary: Color
    /// 主按钮在 accent 底色上的高对比前景色
    public let accentText: Color
    /// 关闭透明效果时的不透明背景
    public let opaqueBackground: Color
    public let border: Color
    public let terminalBG: Color
    public let terminalText: Color

    public static func palette(for style: ThemeStyle) -> ThemePalette {
        switch style {
        case .obsidian:
            return ThemePalette(
                isDark: true,
                material: .hudWindow,
                backgroundTint: Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.68),
                surface: Color.white.opacity(0.06),
                surfaceElevated: Color.white.opacity(0.11),
                accent: Color(red: 0.38, green: 0.65, blue: 1.0),
                accentSoft: Color(red: 0.38, green: 0.65, blue: 1.0).opacity(0.18),
                textPrimary: Color.white.opacity(0.95),
                textSecondary: Color.white.opacity(0.72),
                textTertiary: Color.white.opacity(0.56),
                accentText: Color.white,
                opaqueBackground: Color(red: 0.08, green: 0.09, blue: 0.12),
                border: Color.white.opacity(0.16),
                terminalBG: Color(red: 0.05, green: 0.06, blue: 0.08).opacity(0.88),
                terminalText: Color(red: 0.85, green: 0.91, blue: 0.98)
            )
        case .crystal:
            return ThemePalette(
                isDark: false,
                material: .sidebar,
                backgroundTint: Color(red: 0.97, green: 0.98, blue: 1.0).opacity(0.76),
                surface: Color.black.opacity(0.04),
                surfaceElevated: Color.black.opacity(0.07),
                accent: Color(red: 0.10, green: 0.45, blue: 0.95),
                accentSoft: Color(red: 0.10, green: 0.45, blue: 0.95).opacity(0.14),
                textPrimary: Color.black.opacity(0.90),
                textSecondary: Color.black.opacity(0.70),
                textTertiary: Color.black.opacity(0.56),
                accentText: Color.white,
                opaqueBackground: Color(red: 0.96, green: 0.97, blue: 0.99),
                border: Color.black.opacity(0.14),
                terminalBG: Color(red: 0.11, green: 0.13, blue: 0.16),
                terminalText: Color(red: 0.88, green: 0.94, blue: 0.98)
            )
        case .terminal:
            return ThemePalette(
                isDark: true,
                material: .hudWindow,
                backgroundTint: Color(red: 0.04, green: 0.07, blue: 0.05).opacity(0.86),
                surface: Color(red: 0.15, green: 0.90, blue: 0.48).opacity(0.06),
                surfaceElevated: Color(red: 0.15, green: 0.90, blue: 0.48).opacity(0.12),
                accent: Color(red: 0.22, green: 0.94, blue: 0.56),
                accentSoft: Color(red: 0.22, green: 0.94, blue: 0.56).opacity(0.18),
                textPrimary: Color(red: 0.88, green: 1.0, blue: 0.92),
                textSecondary: Color(red: 0.62, green: 0.86, blue: 0.70),
                textTertiary: Color(red: 0.48, green: 0.72, blue: 0.56),
                accentText: Color(red: 0.02, green: 0.10, blue: 0.05),
                opaqueBackground: Color(red: 0.04, green: 0.07, blue: 0.05),
                border: Color(red: 0.22, green: 0.94, blue: 0.56).opacity(0.26),
                terminalBG: Color(red: 0.02, green: 0.04, blue: 0.03).opacity(0.92),
                terminalText: Color(red: 0.32, green: 0.98, blue: 0.62)
            )
        case .emerald:
            return ThemePalette(
                isDark: true,
                material: .hudWindow,
                backgroundTint: Color(red: 0.05, green: 0.11, blue: 0.12).opacity(0.76),
                surface: Color.white.opacity(0.06),
                surfaceElevated: Color.white.opacity(0.12),
                accent: Color(red: 0.20, green: 0.84, blue: 0.72),
                accentSoft: Color(red: 0.20, green: 0.84, blue: 0.72).opacity(0.20),
                textPrimary: Color.white.opacity(0.95),
                textSecondary: Color.white.opacity(0.74),
                textTertiary: Color.white.opacity(0.58),
                accentText: Color(red: 0.02, green: 0.10, blue: 0.08),
                opaqueBackground: Color(red: 0.05, green: 0.11, blue: 0.12),
                border: Color(red: 0.20, green: 0.84, blue: 0.72).opacity(0.26),
                terminalBG: Color(red: 0.03, green: 0.07, blue: 0.08).opacity(0.90),
                terminalText: Color(red: 0.76, green: 0.98, blue: 0.93)
            )
        }
    }
}

/// 原生毛玻璃背景封装
public struct VisualEffectBackground: NSViewRepresentable {
    public let material: NSVisualEffectView.Material
    public let blendingMode: NSVisualEffectView.BlendingMode

    public init(material: NSVisualEffectView.Material = .hudWindow, blendingMode: NSVisualEffectView.BlendingMode = .behindWindow) {
        self.material = material
        self.blendingMode = blendingMode
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

/// 应用与文件图标缓存
public final class IconCache {
    public static let shared = IconCache()
    private let cache = NSCache<NSString, NSImage>()

    public func icon(for path: String) -> NSImage {
        let key = path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = NSSize(width: 64, height: 64)
        cache.setObject(img, forKey: key)
        return img
    }
}

/// 搜索结果图标（真实应用/文件图标或 SF Symbol 徽标）
public struct ItemIconView: View {
    public let item: SearchItem
    public let palette: ThemePalette
    public var size: CGFloat = 28

    public var body: some View {
        if let path = item.iconPath, FileManager.default.fileExists(atPath: path) {
            Image(nsImage: IconCache.shared.icon(for: path))
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(tintColor.opacity(0.18))
                Image(systemName: item.symbolName)
                    .font(.system(size: size * 0.50, weight: .semibold))
                    .foregroundColor(tintColor)
            }
            .frame(width: size, height: size)
        }
    }

    private var tintColor: Color {
        switch item.category {
        case .skill: return Color(red: 0.72, green: 0.52, blue: 1.0)
        case .calculator: return Color(red: 1.0, green: 0.68, blue: 0.24)
        case .clipboard: return Color(red: 0.28, green: 0.78, blue: 0.72)
        case .snippet: return Color(red: 0.96, green: 0.45, blue: 0.62)
        case .command: return palette.accent
        case .web: return Color(red: 0.30, green: 0.66, blue: 1.0)
        case .workflow: return Color(red: 0.40, green: 0.85, blue: 0.56)
        case .shell: return Color(red: 0.28, green: 0.92, blue: 0.54)
        case .process: return Color(red: 0.96, green: 0.42, blue: 0.38)
        case .dictionary: return Color(red: 0.88, green: 0.72, blue: 0.32)
        default: return palette.accent
        }
    }
}

/// 快捷键键帽标签
public struct KeyCapView: View {
    public let text: String
    public let palette: ThemePalette

    public var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundColor(palette.textSecondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(palette.surfaceElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(palette.border, lineWidth: 0.5)
            )
    }
}

/// 本地图片文件缓存，避免 SwiftUI body 反复同步解码
public final class ImageFileCache {
    public static let shared = ImageFileCache()
    private let cache = NSCache<NSString, NSImage>()

    private init() {}

    public func image(at path: String) -> NSImage? {
        let key = path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let image = NSImage(contentsOfFile: path) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}
