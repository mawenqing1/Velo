import AppKit
import Foundation

// 直接生成严格像素尺寸的多分辨率 macOS AppIcon.icns
guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: make_icon.swift <output.icns>\n", stderr)
    exit(1)
}

func renderPNG(pixelSize: Int) -> Data? {
    let s = CGFloat(pixelSize)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = ctx

    let rect = NSRect(x: s * 0.08, y: s * 0.08, width: s * 0.84, height: s * 0.84)
    let bgPath = NSBezierPath(roundedRect: rect, xRadius: s * 0.21, yRadius: s * 0.21)

    let gradient = NSGradient(colors: [
        NSColor(red: 0.12, green: 0.16, blue: 0.34, alpha: 1.0),
        NSColor(red: 0.32, green: 0.22, blue: 0.62, alpha: 1.0),
        NSColor(red: 0.16, green: 0.50, blue: 0.94, alpha: 1.0)
    ])
    gradient?.draw(in: bgPath, angle: 45)

    // 内描边高光
    NSColor.white.withAlphaComponent(0.24).setStroke()
    bgPath.lineWidth = max(1.0, s * 0.015)
    bgPath.stroke()

    if let symbol = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil) {
        let config = NSImage.SymbolConfiguration(pointSize: s * 0.44, weight: .bold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        if let styled = symbol.withSymbolConfiguration(config) {
            let imgSize = styled.size
            let drawRect = NSRect(
                x: (s - imgSize.width) / 2,
                y: (s - imgSize.height) / 2,
                width: imgSize.width,
                height: imgSize.height
            )
            styled.draw(in: drawRect)
        }
    }

    ctx.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

func appendUInt32BE(_ data: inout Data, _ value: UInt32) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

// Apple ICNS 支持 PNG 直接封装的各尺寸块
let entries: [(type: String, size: Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("ic11", 32),
    ("icp6", 64),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
    ("ic10", 1024)
]

var body = Data()
for entry in entries {
    guard let png = renderPNG(pixelSize: entry.size) else {
        fputs("Failed to render \(entry.size)px icon\n", stderr)
        exit(1)
    }
    body.append(entry.type.data(using: .ascii)!)
    appendUInt32BE(&body, UInt32(png.count + 8))
    body.append(png)
}

var icns = Data()
icns.append("icns".data(using: .ascii)!)
appendUInt32BE(&icns, UInt32(body.count + 8))
icns.append(body)

let outputPath = CommandLine.arguments[1]
try icns.write(to: URL(fileURLWithPath: outputPath))
