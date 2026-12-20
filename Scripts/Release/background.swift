import AppKit

// Draw in Finder points. dmgbuild combines both scales into a Retina TIFF.
let canvas = NSRect(x: 0, y: 0, width: 640, height: 356)
let directory = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
for scale in 1...2 {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 640 * scale, pixelsHigh: 356 * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    bitmap.size = canvas.size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGradient(colors: [
        NSColor(srgbRed: 0.88, green: 0.96, blue: 1, alpha: 1),
        .white, NSColor(srgbRed: 0.92, green: 0.92, blue: 1, alpha: 1)
    ])!.draw(in: canvas, angle: -32)

    // Keep the dashboard traces below the Finder labels.
    for (index, color) in [NSColor.systemBlue, .systemCyan].enumerated() {
        let line = NSBezierPath()
        line.lineJoinStyle = .round
        line.lineWidth = 2
        for x in stride(from: 0, through: 640, by: 4) {
            let t = Double(x + index * 36)
            let base = 23 - Double(index * 10) + 4 * sin(t / 19) + 2 * cos(t / 5)
            let spike = 16 * exp(-pow((t - 102) / 10, 2)) + 15 * exp(-pow((t - 521) / 9, 2))
            let point = NSPoint(x: Double(x), y: base + spike)
            if x == 0 { line.move(to: point) } else { line.line(to: point) }
        }
        color.withAlphaComponent(0.38).setStroke()
        line.stroke()
        line.line(to: NSPoint(x: 640, y: 0))
        line.line(to: .zero)
        color.withAlphaComponent(0.10).setFill()
        line.fill()
    }

    for (text, y, font) in [
        ("VaultMonitor", 300.0, NSFont.systemFont(ofSize: 28, weight: .bold)),
        ("Drag VaultMonitor to Applications", 72.0, NSFont.systemFont(ofSize: 16, weight: .medium))
    ] {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: NSColor(srgbRed: 0.12, green: 0.18, blue: 0.29, alpha: 1)
        ]
        let size = text.size(withAttributes: attributes)
        text.draw(at: NSPoint(x: (canvas.width - size.width) / 2, y: y - size.height / 2),
                  withAttributes: attributes)
    }
    let arrow = NSBezierPath()
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.lineWidth = 6
    arrow.move(to: NSPoint(x: 284, y: 194))
    arrow.line(to: NSPoint(x: 356, y: 194))
    arrow.move(to: NSPoint(x: 337, y: 213))
    arrow.line(to: NSPoint(x: 356, y: 194))
    arrow.line(to: NSPoint(x: 337, y: 175))
    NSColor(srgbRed: 0.15, green: 0.46, blue: 0.97, alpha: 1).setStroke()
    arrow.stroke()
    NSGraphicsContext.restoreGraphicsState()
    let path = directory.appending(path: scale == 1 ? "background.png" : "background@2x.png")
    try bitmap.representation(using: .png, properties: [:])!.write(to: path)
}
