import AppKit
// 生成 AppIcon.iconset：swift icon.swift <输出目录>
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] { for scale in [1, 2] {
    let px = base * scale, s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let box = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    NSGradient(starting: NSColor(red: 0.98, green: 0.42, blue: 0.36, alpha: 1), ending: NSColor(red: 0.80, green: 0.16, blue: 0.24, alpha: 1))!
        .draw(in: NSBezierPath(roundedRect: box, xRadius: s * 0.18, yRadius: s * 0.18), angle: -90)
    NSColor.white.setFill()
    for (i, h) in [0.16, 0.34, 0.48, 0.26, 0.40, 0.18].enumerated() {
        let w = s * 0.055, x = s * 0.225 + CGFloat(i) * s * 0.099
        NSBezierPath(roundedRect: NSRect(x: x, y: s / 2 - s * h / 2, width: w, height: s * h), xRadius: w / 2, yRadius: w / 2).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"))
} }
