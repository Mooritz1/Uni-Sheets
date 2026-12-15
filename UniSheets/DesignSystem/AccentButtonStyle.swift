import AppKit
import SwiftUI

/// Hervorgehobene Schaltfläche mit garantiert lesbarer Schrift, in jeder Akzentfarbe und in Hell wie Dunkel.
/// Ersetzt `.borderedProminent`: Bei der Akzentfarbe „Monochrom“ (Tint `.primary`) zeichnete macOS dort
/// schwarze Schrift auf schwarzem Grund (bzw. weiß auf weiß im Dunkelmodus).
struct AccentProminentButtonStyle: ButtonStyle {
    @Environment(\.themeContext) private var theme
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        let (fill, text) = colors
        configuration.label
            .font(font)
            .lineLimit(1)
            .foregroundStyle(text)
            .padding(.horizontal, padding.h)
            .padding(.vertical, padding.v)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white.opacity(colorScheme == .dark ? 0.08 : 0.15), lineWidth: 0.5))
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// Hintergrund und Schrift: Monochrom = Schriftfarbe als Fläche mit Fensterfarbe als Schrift (kehrt sich im Dunkelmodus um),
    /// Graphit und Farben = Akzent mit weißer Schrift.
    private var colors: (Color, Color) {
        if theme.accentIsMonochrome {
            return (Color(nsColor: .labelColor), Color(nsColor: .windowBackgroundColor))
        }
        return (theme.accent, .white)
    }

    private var font: Font {
        switch controlSize {
        case .mini, .small: .callout.weight(.medium)
        case .large, .extraLarge: .body.weight(.semibold)
        default: .body.weight(.medium)
        }
    }

    private var padding: (h: CGFloat, v: CGFloat) {
        switch controlSize {
        case .mini, .small: (8, 2)
        case .large, .extraLarge: (16, 7)
        default: (11, 4)
        }
    }

    private var radius: CGFloat { controlSize == .large || controlSize == .extraLarge ? 8 : 6 }
}

extension ButtonStyle where Self == AccentProminentButtonStyle {
    /// Hervorgehobene Schaltfläche in der Akzentfarbe mit lesbarer Schrift (statt `.borderedProminent`).
    static var accentProminent: AccentProminentButtonStyle { AccentProminentButtonStyle() }
}
