import SwiftUI

/// Raven's ink-and-gold palette, defined once so the popup and dashboard stay in step.
extension Color {
    /// Accent for selection, pins, and status. Deepens in light mode so strokes and icons stay legible on white.
    static let gold = Color(nsColor: NSColor(name: "RavenGold") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.831, green: 0.651, blue: 0.290, alpha: 1)
            : NSColor(srgbRed: 0.690, green: 0.514, blue: 0.180, alpha: 1)
    })
    /// Text and glyphs on gold fills. White on gold is too faint to read.
    static let ink = Color(.sRGB, red: 0.090, green: 0.090, blue: 0.102)
    fileprivate static let goldLeafTop = Color(.sRGB, red: 0.890, green: 0.737, blue: 0.400)
    fileprivate static let goldLeafBottom = Color(.sRGB, red: 0.788, green: 0.604, blue: 0.239)
}

extension ShapeStyle where Self == LinearGradient {
    /// A solid gold fill with a slight top light, for primary buttons and pin badges.
    static var goldLeaf: LinearGradient {
        LinearGradient(colors: [.goldLeafTop, .goldLeafBottom], startPoint: .top, endPoint: .bottom)
    }
}

/// The single primary action in a view: gold leaf with ink text.
struct GoldButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    func makeBody(configuration: Configuration) -> some View {
        let large = controlSize == .large
        configuration.label
            .font(.system(size: large ? 13 : 12, weight: .semibold))
            .foregroundStyle(Color.ink)
            .padding(.horizontal, large ? 16 : 14)
            .padding(.vertical, large ? 6 : 4)
            .background(.goldLeaf, in: .capsule)
            .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
            .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
            .contentShape(.capsule)
    }
}

extension ButtonStyle where Self == GoldButtonStyle {
    static var gold: GoldButtonStyle { GoldButtonStyle() }
}
