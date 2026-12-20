// Run with "xcrun swift Scripts/Icon.swift <output.iconset>" and convert with iconutil.
import AppKit

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func gradient(_ path: NSBezierPath, _ stops: [Int], angle: CGFloat = -75) {
    NSGradient(colors: stops.map { color($0) })!.draw(in: path, angle: angle)
}

func shadow(_ path: NSBezierPath, radius: CGFloat, offset: CGFloat, tint: NSColor) {
    NSGraphicsContext.saveGraphicsState()
    let effect = NSShadow()
    effect.shadowColor = tint
    effect.shadowOffset = CGSize(width: 0, height: offset)
    effect.shadowBlurRadius = radius
    effect.set()
    color(0x302878).setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()
}

func tile(_ y: CGFloat) -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: CGPoint(x: 252, y: y + 34))
    p.line(to: CGPoint(x: 460, y: y + 151))
    p.curve(to: CGPoint(x: 564, y: y + 151), controlPoint1: CGPoint(x: 494, y: y + 170),
            controlPoint2: CGPoint(x: 530, y: y + 170))
    p.line(to: CGPoint(x: 772, y: y + 34))
    p.curve(to: CGPoint(x: 772, y: y - 34), controlPoint1: CGPoint(x: 813, y: y + 11),
            controlPoint2: CGPoint(x: 813, y: y - 11))
    p.line(to: CGPoint(x: 564, y: y - 151))
    p.curve(to: CGPoint(x: 460, y: y - 151), controlPoint1: CGPoint(x: 530, y: y - 170),
            controlPoint2: CGPoint(x: 494, y: y - 170))
    p.line(to: CGPoint(x: 252, y: y - 34))
    p.curve(to: CGPoint(x: 252, y: y + 34), controlPoint1: CGPoint(x: 211, y: y - 11),
            controlPoint2: CGPoint(x: 211, y: y + 11))
    p.close()
    return p
}

func render(side: Int) throws -> Data {
    let scale = CGFloat(side) / 1024
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                  isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: scale, y: scale)

    let base = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                            xRadius: 188, yRadius: 188)
    shadow(base, radius: 18 * scale, offset: -12 * scale, tint: color(0x08062C, 0.36))
    gradient(base, [0x938AFF, 0x5955E8, 0x31359D], angle: -58)
    color(0xFFFFFF, 0.22).setStroke()
    base.lineWidth = 4
    base.stroke()

    func layer(_ y: CGFloat, face: [Int], edge: [Int]) {
        let rim = tile(y - 22)
        shadow(rim, radius: 24 * scale, offset: -16 * scale, tint: color(0x130D56, 0.45))
        gradient(rim, edge, angle: 0)
        let top = tile(y)
        gradient(top, face)
        color(0xFFFFFF, 0.52).setStroke()
        top.lineWidth = 4
        top.stroke()
    }
    layer(400, face: [0x90FFF1, 0x52E0D3], edge: [0x22B8C3, 0x5AFFF2, 0x19AFC0])
    layer(526, face: [0xD3CEFF, 0xAEA6FF], edge: [0x7471EA, 0xA499FF, 0x6862E6])
    layer(652, face: [0xFFFFFF, 0xECEFFF], edge: [0xADB8F6, 0xDBDEFF, 0x96A3E5])

    let prompt = NSBezierPath()
    prompt.move(to: NSPoint(x: 423, y: 702))
    prompt.line(to: NSPoint(x: 492, y: 653))
    prompt.line(to: NSPoint(x: 423, y: 604))
    prompt.move(to: NSPoint(x: 538, y: 604))
    prompt.line(to: NSPoint(x: 610, y: 604))
    prompt.lineCapStyle = .round
    prompt.lineJoinStyle = .round
    prompt.lineWidth = side < 48 ? 44 : 34
    color(0x4542BC).setStroke()
    prompt.stroke()
    context.flushGraphics()
    guard let result = bitmap.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    return result
}

guard CommandLine.arguments.count == 2, CommandLine.arguments[1].hasSuffix(".iconset") else {
    fatalError("Expected an output .iconset directory")
}
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for density in 1...2 {
        let filename = "icon_\(points)x\(points)\(density == 1 ? "" : "@2x").png"
        try render(side: points * density).write(to: output.appendingPathComponent(filename), options: .atomic)
    }
}
