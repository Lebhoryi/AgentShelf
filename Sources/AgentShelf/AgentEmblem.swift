import SwiftUI
import AppKit

/// The artwork uses a 42-point grid so the thinnest features survive at 1×.
struct AgentEmblem: View {
    let kind: AgentKind

    private var palette: [Int] {
        switch kind {
        case .codex: [0x51AEFF, 0x2877F5, 0x1D4ECC]
        case .claude: [0xE99A77, 0xD97757, 0xC15F3C]
        case .hermes: [0xFFBA47, 0xF88922, 0xDD5011]
        case .pi: [0xB68BFF, 0x8955EF, 0x5B31BE]
        case .dsh: [0x4590F9, 0x325AED, 0x1935A8]
        case .antigravity: [0x3B404A, 0x22242B, 0x14151B]
        case .custom: [0x2BB8AE, 0x0B8686, 0x06555F]
        }
    }

    var body: some View {
        Group {
            if let image = officialImage {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(.white.opacity(0.16), lineWidth: 0.7)
                    }
            } else {
                fallbackArtwork
            }
        }
        .frame(width: 42, height: 42)
        .shadow(color: rgb(palette.last!).opacity(0.18), radius: 1.5, y: 1.25)
        .accessibilityHidden(true)
    }

    private static let officialImages: [String: NSImage] = {
        let files = ["codex": "Codex", "hermes": "Hermes", "pi": "Pi",
                     "dsh": "DeepSeek", "antigravity": "Antigravity"]
        return files.compactMapValues { filename in
            guard let url = Bundle.main.url(forResource: filename, withExtension: "png", subdirectory: "AgentIcons") else { return nil }
            return NSImage(contentsOf: url)
        }
    }()

    private var officialImage: NSImage? { Self.officialImages[kind.rawValue] }

    private var fallbackArtwork: some View {
        let tile = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return ZStack {
            tile.fill(LinearGradient(colors: palette.map(rgb), startPoint: .topLeading, endPoint: .bottomTrailing))
            tile.strokeBorder(LinearGradient(colors: [.white.opacity(0.42), .clear, .black.opacity(0.12)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
            Canvas { context, _ in
                switch kind {
                case .codex: cloud(&context)
                case .claude:
                    context.translateBy(x: 21, y: 21)
                    for _ in 0..<12 {
                        var ray = Path()
                        ray.move(to: .zero)
                        ray.addLine(to: pt(0, -13))
                        context.stroke(ray, with: .color(.white), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                        context.rotate(by: .degrees(30))
                    }
                case .hermes: wing(&context)
                case .pi: pi(&context)
                case .dsh: whale(&context)
                case .antigravity: arch(&context)
                case .custom: prompt(&context)
                }
            }
            .shadow(color: .black.opacity(0.13), radius: 0.85, y: 0.75)
        }
    }

    private func rgb(_ value: Int) -> Color {
        Color(red: Double(value >> 16) / 255,
              green: Double(value >> 8 & 255) / 255,
              blue: Double(value & 255) / 255)
    }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    private func cloud(_ c: inout GraphicsContext) {
        var p = Path()
        p.move(to: pt(14, 30.5))
        p.addCurve(to: pt(12.1, 16), control1: pt(4.5, 30.5), control2: pt(3.4, 18))
        p.addCurve(to: pt(30.9, 17.2), control1: pt(15.1, 6.8), control2: pt(29, 7.8))
        p.addCurve(to: pt(29.1, 30.5), control1: pt(39.1, 19.6), control2: pt(37.8, 30.5))
        p.closeSubpath()
        c.fill(p, with: .color(.white))
        var glyph = Path()
        glyph.move(to: pt(15.1, 18.1))
        glyph.addLine(to: pt(19.6, 21.9))
        glyph.addLine(to: pt(15.1, 25.7))
        glyph.move(to: pt(22.6, 25.7))
        glyph.addLine(to: pt(27.3, 25.7))
        c.stroke(glyph, with: .color(rgb(0x2160E1)), style: StrokeStyle(lineWidth: 2.55, lineCap: .round, lineJoin: .round))
    }

    private func wing(_ c: inout GraphicsContext) {
        var p = Path()
        p.move(to: pt(8, 32.8))
        p.addCurve(to: pt(16.1, 15.9), control1: pt(11.1, 27.1), control2: pt(11.9, 19.1))
        p.addCurve(to: pt(35.1, 8.8), control1: pt(21.2, 12), control2: pt(27.8, 13.3))
        p.addCurve(to: pt(18.2, 20.8), control1: pt(31, 19.3), control2: pt(24.3, 16.3))
        p.addCurve(to: pt(30.4, 18.1), control1: pt(22.4, 19.9), control2: pt(27, 20.1))
        p.addCurve(to: pt(16, 25.8), control1: pt(27.6, 25.4), control2: pt(20.6, 23.1))
        p.addCurve(to: pt(24.4, 25), control1: pt(18.2, 25.6), control2: pt(21.6, 26.1))
        p.addCurve(to: pt(8, 32.8), control1: pt(21.1, 32), control2: pt(15.5, 27.1))
        c.fill(p, with: .color(.white))
    }

    private func pi(_ c: inout GraphicsContext) {
        var p = Path()
        p.move(to: pt(10.5, 17.1))
        p.addQuadCurve(to: pt(16, 13.6), control: pt(12.2, 13.6))
        p.addLine(to: pt(31.2, 13.6))
        p.move(to: pt(17.9, 14.3))
        p.addCurve(to: pt(13, 29.8), control1: pt(17.5, 22), control2: pt(16.5, 27.2))
        p.move(to: pt(25.8, 14.2))
        p.addCurve(to: pt(30.7, 27.9), control1: pt(24.4, 23.5), control2: pt(23.7, 33.5))
        c.stroke(p, with: .color(.white), style: StrokeStyle(lineWidth: 4, lineCap: .round))
    }

    private func whale(_ c: inout GraphicsContext) {
        var p = Path()
        p.move(to: pt(29, 22.8))
        p.addCurve(to: pt(7, 23.1), control1: pt(19.8, 11.2), control2: pt(7.8, 16.2))
        p.addCurve(to: pt(32.9, 20.6), control1: pt(8.8, 33.6), control2: pt(29, 36.8))
        p.addQuadCurve(to: pt(36.5, 14.1), control: pt(36.8, 18.4))
        p.addQuadCurve(to: pt(31.2, 16.2), control: pt(33.2, 13.7))
        p.addQuadCurve(to: pt(26, 12.9), control: pt(29.7, 13.5))
        p.addQuadCurve(to: pt(30.2, 20.2), control: pt(26.3, 18.2))
        p.addQuadCurve(to: pt(29, 22.8), control: pt(30, 21.9))
        c.fill(p, with: .color(.white))
        c.fill(Path(ellipseIn: CGRect(x: 11.6, y: 20.6, width: 2.7, height: 2.7)), with: .color(rgb(0x2449C7)))
        var spray = Path()
        spray.move(to: pt(16.7, 13))
        spray.addQuadCurve(to: pt(13.2, 10), control: pt(15.9, 10.3))
        spray.move(to: pt(19.8, 13))
        spray.addQuadCurve(to: pt(23.1, 10.1), control: pt(21, 10.3))
        c.stroke(spray, with: .color(rgb(0xB8F4FF)), style: StrokeStyle(lineWidth: 2.25, lineCap: .round))
    }

    private func arch(_ c: inout GraphicsContext) {
        var p = Path()
        p.move(to: pt(8.8, 29.2))
        p.addCurve(to: pt(21, 11.1), control1: pt(15.7, 26.8), control2: pt(15.2, 11.1))
        p.addCurve(to: pt(33.2, 29.2), control1: pt(26.8, 11.1), control2: pt(26.3, 26.8))
        let hues = [0xFF6475, 0xFFBD41, 0xFFF19A, 0x43E7A0, 0x51C3FF, 0x8F8BFF]
        c.stroke(p, with: .linearGradient(Gradient(colors: hues.map(rgb)), startPoint: pt(9, 26), endPoint: pt(33, 26)),
                 style: StrokeStyle(lineWidth: 5.1, lineCap: .round))
    }

    private func prompt(_ c: inout GraphicsContext) {
        var p = Path()
        p.move(to: pt(10.4, 13.1))
        p.addLine(to: pt(18.2, 21))
        p.addLine(to: pt(10.4, 28.9))
        p.move(to: pt(22.2, 28.9))
        p.addLine(to: pt(31, 28.9))
        c.stroke(p, with: .color(.white), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
    }
}
