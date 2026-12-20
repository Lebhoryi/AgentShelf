import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}
struct Palette {
    let dark: Bool
    let canvas, sidebar, surface, raised, text, secondary, muted, accent, onAccent, companion: Color
    var line: Color { text.opacity(dark ? 0.105 : 0.11) }
    var green: Color { Color(hex: dark ? 0x4edab0 : 0x138168) }
    var red: Color { Color(hex: dark ? 0xff888e : 0xb92e43) }
    init(_ dark: Bool, _ colors: UInt32...) {
        self.dark = dark
        let c = colors.map { Color(hex: $0) }
        (canvas, sidebar, surface, raised) = (c[0], c[1], c[2], c[3])
        (text, secondary, muted, accent, onAccent, companion) = (c[4], c[5], c[6], c[7], c[8], c[9])
    }
}
enum Theme: String, CaseIterable, Identifiable {
    case aurora, snow, pine, porcelain, dusk, sand
    var id: Self { self }
    var label: String {
        switch self {
        case .aurora: "极光蓝"
        case .snow: "月光白"
        case .pine: "深松绿"
        case .porcelain: "青瓷"
        case .dusk: "暮光紫"
        case .sand: "暖砂"
        }
    }
    var palette: Palette {
        switch self {
        case .aurora: Palette(true, 0x10131c, 0x141824, 0x191e2b, 0x222938, 0xf1f4ff, 0xb0b9d0, 0x939eb8, 0x96acff, 0x101b3e, 0x4fd4de)
        case .snow: Palette(false, 0xf5f7fc, 0xecf0f8, 0xffffff, 0xf2f5fa, 0x192642, 0x536481, 0x667691, 0x425dd8, 0xffffff, 0x4ea8e2)
        case .pine: Palette(true, 0x0c191a, 0x102020, 0x142626, 0x1a3332, 0xe6faf2, 0xa7c7c2, 0x8eb2a8, 0x71dfb4, 0x0b3427, 0x8ec7f3)
        case .porcelain: Palette(false, 0xf2f8f6, 0xe5f1ee, 0xffffff, 0xecf6f3, 0x153732, 0x486b66, 0x577670, 0x087e79, 0xffffff, 0x76b789)
        case .dusk: Palette(true, 0x181421, 0x21192d, 0x261f33, 0x342a46, 0xf8efff, 0xc5b4d8, 0xab98c1, 0xd3acff, 0x2c1347, 0xff87a4)
        case .sand: Palette(false, 0xf9f5ed, 0xf1eade, 0xfffdf8, 0xf6efe5, 0x3c2b23, 0x795e51, 0x846d5e, 0xb44b29, 0xffffff, 0xd59e42)
        }
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = Theme.aurora.palette
}
extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

struct ThemeMenu: View {
    @Environment(\.palette) var p
    @AppStorage("appearance") var current: Theme = .aurora
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(LinearGradient(colors: [p.companion, p.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Circle().trim(from: 0.03, to: 0.47).fill(p.canvas.opacity(0.65)).rotationEffect(.degrees(-46))
                }.frame(width: 20, height: 20).accessibilityHidden(true)
                Text("主题").font(.system(size: 13, weight: .medium))
                Spacer()
                Text(current.label).font(.system(size: 12)).foregroundStyle(p.secondary)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .medium)).foregroundStyle(p.secondary)
            }.padding(.horizontal, 11).frame(height: 38)
                .background(p.raised.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(p.line))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help("选择外观主题")
            .popover(isPresented: $open, arrowEdge: .trailing) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("外观主题").font(.headline)
                        Spacer()
                        Button("完成") { open = false }.font(.callout).buttonStyle(.borderless).foregroundStyle(p.accent)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(107), spacing: 12), count: 3), spacing: 16) {
                        ForEach(Theme.allCases) { theme in
                            Button { current = theme } label: {
                                VStack(spacing: 7) {
                                    ThemePreview(theme: theme)
                                        .padding(3)
                                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(current == theme ? p.accent : p.line, lineWidth: current == theme ? 2 : 1))
                                    HStack(spacing: 4) {
                                        if current == theme { Image(systemName: "checkmark.circle.fill").font(.caption) }
                                        Text(theme.label).font(.system(size: 12, weight: .medium))
                                    }.foregroundStyle(current == theme ? p.accent : p.secondary)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.padding(18).frame(width: 382).background(p.canvas)
                    .foregroundStyle(p.text).environment(\.colorScheme, p.dark ? .dark : .light)
            }
    }
}

private struct ThemePreview: View {
    let theme: Theme
    var body: some View {
        let c = theme.palette
        HStack(spacing: 0) {
            VStack(spacing: 5) {
                HStack(spacing: 2) {
                    ForEach(0..<3, id:\.self) { _ in Circle().fill(c.secondary.opacity(0.5)).frame(width: 3, height: 3) }
                }
                Capsule().fill(c.accent.opacity(0.45)).frame(width: 15,height: 4)
                Spacer()
            }.padding(.top,6).frame(width: 24).background(c.sidebar)
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(c.accent).frame(width: 20, height: 4)
                ForEach(0..<3, id:\.self) { _ in
                    HStack(spacing: 4) {
                        Circle().fill(c.companion).frame(width: 5,height: 5)
                        Capsule().fill(c.secondary.opacity(0.7)).frame(width: 22,height: 2)
                        Spacer()
                        Capsule().fill(c.accent).frame(width: 12,height: 4)
                    }.padding(3).background(c.surface, in: RoundedRectangle(cornerRadius: 3))
                }
            }.padding(6).background(c.canvas)
        }.frame(width: 101, height: 65).clipShape(RoundedRectangle(cornerRadius: 7))
    }
}

/// A static header graphic. No display link or background animation.
struct WaveArt: View {
    @Environment(\.palette) var p
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            for i in 0...40 {
                let t = CGFloat(i)/40
                var path = Path()
                path.move(to: CGPoint(x: 0, y: h*(0.56 + t*0.1)))
                path.addCurve(to: CGPoint(x: w*0.62, y: h*(0.46 + t*0.34)),
                              control1: CGPoint(x: w*0.32, y: h*(0.01 + t*0.56)),
                              control2: CGPoint(x: w*0.34, y: h*(1.34 - t*0.9)))
                path.addCurve(to: CGPoint(x: w*1.16, y: h*(0.22 + 0.22*t)),
                              control1: CGPoint(x: w*(0.84 - 0.11*t), y: h*(-0.25 + 0.8*t)),
                              control2: CGPoint(x: w*0.88, y: h*(0.67 - 0.4*t)))
                context.stroke(path, with: .linearGradient(Gradient(colors: [.clear, p.accent.opacity(0.13), p.companion.opacity(0.42), p.accent.opacity(0.38)]), startPoint: .zero, endPoint: CGPoint(x: w,y: 0)), lineWidth: 0.65)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
