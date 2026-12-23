import SwiftUI

/// Galaxy's own colors and shapes, copied from the tokens in its galaxy.css.
enum GalaxyStyle {
    static let primary = color(0x9D72FF, 0x7849E8)
    static let onPrimary = color(0x151226, 0xFFFFFF)
    static let primaryContainer = color(0x9D72FF, 0x7849E8, 0.18, 0.12)
    static let onPrimaryContainer = color(0xEDE4FF, 0x471FA8)
    static let text = color(0xF4F3FA, 0x171526)
    static let muted = color(0xA6A3C2, 0x565275)
    static let warning = color(0xFFC878, 0x9E5D00)
    static let success = color(0x5CE8D9, 0x07756C)
    static let offline = color(0x8C89AA, 0x6C678C)
    static let card = color(0x18142C, 0xFFFFFF, 0.62, 0.78)
    static let border = color(0xFFFFFF, 0x7849E8, 0.13, 0.24)
    static let divider = color(0xFFFFFF, 0x7849E8, 0.07, 0.10)
    static let highlight = color(0xFFFFFF, 0xFFFFFF, 0.14, 0.8)
    static let background = color(0x070712, 0xEEF1FB)

    private static func color(_ dark: Int, _ light: Int, _ darkAlpha: CGFloat = 1, _ lightAlpha: CGFloat = 1) -> Color {
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let hex = isDark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255,
                           alpha: isDark ? darkAlpha : lightAlpha)
        })
    }
}

struct GalaxyBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.reduceGalacticalMotion) private var reduceMotion
    @State private var bright = false

    private static let small: [(CGFloat, CGFloat, CGFloat)] = [
        (30, 40, 1), (110, 220, 1), (200, 90, 1.5), (310, 340, 1.5), (410, 150, 1), (640, 110, 1.5), (890, 180, 1),
        (80, 140, 1.5), (240, 390, 2), (380, 60, 1.5), (560, 480, 2), (730, 220, 1.5)]
    private static let twinkling: [(CGFloat, CGFloat)] = [(0.14, 0.31), (0.83, 0.22), (0.62, 0.55), (0.27, 0.74), (0.91, 0.82)]

    var body: some View {
        let dark = scheme == .dark
        GeometryReader { area in
            let size = area.size
            ZStack {
                GalaxyStyle.background
                glow(dark ? 0x9D72FF : 0xB491FF, dark ? 0.22 : 0.28, UnitPoint(x: dark ? 0.15 : 0.2, y: 0.2), 0.55 * 1.2)
                glow(dark ? 0x552DB4 : 0x78DCEB, dark ? 0.18 : 0.22, UnitPoint(x: dark ? 0.85 : 0.8, y: dark ? 0.75 : 0.8), 0.6 * 1.2)
                glow(dark ? 0x4DE8E8 : 0xFFAAD2, dark ? 0.12 : 0.18, UnitPoint(x: dark ? 0.75 : 0.7, y: 0.15), 0.48)
                Canvas { context, size in
                    for (x, y, radius) in Self.small {
                        for row in 0...Int(size.height / 450) {
                            for column in 0...Int(size.width / 800) {
                                let point = CGPoint(x: x + CGFloat(column) * 800, y: y + CGFloat(row) * 450)
                                context.fill(Path(ellipseIn: CGRect(x: point.x - radius / 2, y: point.y - radius / 2, width: radius, height: radius)),
                                             with: .color(.white.opacity(0.7)))
                            }
                        }
                    }
                }.opacity(dark ? 1 : 0.12)
                ForEach(Self.twinkling.indices, id: \.self) { index in
                    Circle().fill(.white).frame(width: 2.5, height: 2.5).shadow(color: .white, radius: 3)
                        .scaleEffect(CGFloat(bright ? 1.2 : 0.9)).opacity(bright ? 1 : 0.3)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 3 + Double(index) * 0.7).repeatForever(autoreverses: true), value: bright)
                        .position(x: size.width * Self.twinkling[index].0, y: size.height * Self.twinkling[index].1)
                }.opacity(dark ? 1 : 0.12)
            }
        }
        .onAppear { bright = !reduceMotion }
        .onChange(of: reduceMotion) { _, reduced in bright = !reduced }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }

    private func glow(_ hex: Int, _ opacity: Double, _ center: UnitPoint, _ end: CGFloat) -> some View {
        let color = Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
        return EllipticalGradient(colors: [color.opacity(opacity), color.opacity(0)], center: center, startRadiusFraction: 0, endRadiusFraction: end)
    }
}

struct GalaxyTopFade: View {
    var body: some View {
        LinearGradient(stops: [.init(color: GalaxyStyle.background.opacity(0.92), location: 0), .init(color: GalaxyStyle.background.opacity(0.8), location: 0.7),
                               .init(color: GalaxyStyle.background.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
            .padding(.bottom, -16).ignoresSafeArea(edges: .top).allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct GalaxyCard: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var featured = false
    var padding: CGFloat = 18

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    shape.fill(GalaxyStyle.card)
                    if featured {
                        shape.fill(EllipticalGradient(colors: [GalaxyStyle.primaryContainer, .clear], center: .top, startRadiusFraction: 0, endRadiusFraction: 0.75))
                    }
                }.compositingGroup().shadow(color: scheme == .dark ? .black.opacity(0.22) : Color(red: 0.31, green: 0.24, blue: 0.55).opacity(0.1), radius: 6, y: 4)
            }
            .overlay(shape.strokeBorder(LinearGradient(colors: [GalaxyStyle.highlight, GalaxyStyle.border], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.12)))
                .overlay(shape.strokeBorder(GalaxyStyle.border)).allowsHitTesting(false))
            .foregroundStyle(GalaxyStyle.text)
    }
}

/// The dotted purple label Galaxy puts above a group and inside its main card.
struct GalaxyLabel: View {
    let title: Text
    var large = false
    init(_ title: LocalizedStringKey, large: Bool = false) { self.title = Text(title); self.large = large }
    init(verbatim title: String, large: Bool = false) { self.title = Text(verbatim: title); self.large = large }
    var body: some View {
        HStack(spacing: 8) {
            Circle().frame(width: 8, height: 8).accessibilityHidden(true)
            title.font((large ? Font.callout : .subheadline).weight(.bold))
        }.foregroundStyle(GalaxyStyle.primary).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

struct GalaxyStat: View {
    let value: String
    let label: LocalizedStringKey
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: value).font(.title2.weight(.bold)).monospacedDigit().foregroundStyle(GalaxyStyle.text).minimumScaleFactor(0.7).lineLimit(1)
            Text(label).font(.subheadline).foregroundStyle(GalaxyStyle.muted)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

struct GalaxyButton: ButtonStyle {
    var tonal = false
    var wide = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
            .padding(.horizontal, 20).frame(maxWidth: wide ? .infinity : nil, minHeight: 44)
            .foregroundStyle(tonal ? GalaxyStyle.onPrimaryContainer : GalaxyStyle.onPrimary)
            .background(tonal ? GalaxyStyle.primaryContainer : GalaxyStyle.primary, in: Capsule())
            .shadow(color: tonal || !enabled ? .clear : GalaxyStyle.primary.opacity(0.35), radius: 6, y: 4)
            .contentShape(Capsule()).opacity(enabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.96 : 1).animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}
