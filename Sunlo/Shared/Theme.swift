import SwiftUI
import UIKit

/// Sunlo's look: a dark-first palette (near-black canvas, soft grey text,
/// barely-there borders, 4-point spacing, quick-in / gentle-out motion),
/// with Liquid Glass cards floating over a warm sunset glow.
enum Theme {
    // Colours: light value, dark value.
    static let background = Color(light: 0xF4F1EE, dark: 0x121212)
    static let surface = Color(light: 0xFFFFFF, dark: 0x000000)
    static let border = Color(light: 0xE2DDD7, dark: 0x292929)
    static let textPrimary = Color(light: 0x121212, dark: 0xFFFFFF)
    static let textSecondary = Color(light: 0x5C5752, dark: 0xB3B3B3)

    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    enum Radius {
        static let small: CGFloat = 8
        static let card: CGFloat = 22
    }

    /// cubic-bezier(0.3, 0, 0, 1): snappy start, gentle finish.
    static let motion = Animation.timingCurve(0.3, 0, 0, 1, duration: 0.22)
    static let motionSlow = Animation.timingCurve(0.3, 0, 0, 1, duration: 0.5)
}

extension Color {
    /// A colour that switches between light and dark mode.
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
                           green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255,
                           alpha: 1)
        })
    }
}

/// Dark / Light / System, chosen in Settings.
enum Appearance: String, CaseIterable, Identifiable {
    case dark, light, system

    var id: String { rawValue }

    var label: String {
        switch self {
        case .dark: "Dark"
        case .light: "Light"
        case .system: "Automatic"
        }
    }

    var symbol: String {
        switch self {
        case .dark: "moon.fill"
        case .light: "sun.max.fill"
        case .system: "circle.lefthalf.filled"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .dark: .dark
        case .light: .light
        case .system: nil
        }
    }
}

/// The canvas behind every screen: a flat base with two soft glows, so the
/// glass on top has something to blur.
struct AppBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            Theme.background
            Circle()
                .fill(Color.accentColor.opacity(dark ? 0.38 : 0.26))
                .frame(width: 440, height: 440)
                .blur(radius: 120)
                .offset(x: -160, y: -340)
            Circle()
                .fill(Color(red: 0.58, green: 0.13, blue: 0.36).opacity(dark ? 0.30 : 0.14))
                .frame(width: 400, height: 400)
                .blur(radius: 130)
                .offset(x: 180, y: 300)
        }
        .ignoresSafeArea()
    }
}

struct GlassCard: ViewModifier {
    var padding: CGFloat = Theme.Space.l
    var radius: CGFloat = Theme.Radius.card

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

extension View {
    func glassCard(padding: CGFloat = Theme.Space.l, radius: CGFloat = Theme.Radius.card) -> some View {
        modifier(GlassCard(padding: padding, radius: radius))
    }

    /// Puts the glow background behind a screen and hides the default grey.
    func appScreen() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background { AppBackground() }
    }

    /// Big pill-shaped main button.
    func primaryButton() -> some View {
        self
            .buttonStyle(.glassProminent)
            .tint(Color.accentColor)
            .controlSize(.large)
    }
}

/// Section titles: bold, like headings in the design system.
struct SectionTitle: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.title3.weight(.bold))
            .foregroundStyle(Theme.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Theme.Space.s)
    }
}
