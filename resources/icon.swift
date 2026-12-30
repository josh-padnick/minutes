// Draws the app icon: two speakers' bars, the same picture as the timeline. Usage: icon.swift OUT.iconset
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1)
}
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        let unit = Double(pixels) / 1024
        let tile = NSBezierPath(roundedRect: NSRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit), xRadius: 186 * unit, yRadius: 186 * unit)
        NSGradient(starting: color(0x2F8069), ending: color(0x1D5647))!.draw(in: tile, angle: -90)
        let bars: [(x: Double, y: Double, w: Double, c: Int)] = [
            (250, 620, 300, 0xFFFFFF), (610, 620, 164, 0xFFFFFF), (330, 472, 444, 0xF0B27A), (250, 324, 210, 0xFFFFFF), (520, 324, 150, 0xFFFFFF),
        ]
        for bar in bars {
            color(bar.c).setFill()
            NSBezierPath(roundedRect: NSRect(x: bar.x * unit, y: bar.y * unit, width: bar.w * unit, height: 80 * unit), xRadius: 40 * unit, yRadius: 40 * unit).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        try image.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
    }
}
