import SwiftUI

/// Glasoberfläche: auf macOS 26 natives Liquid Glass, sonst `.ultraThinMaterial` mit Hairline.
struct GlassSurface<S: Shape>: ViewModifier {
    var shape: S
    var interactive: Bool = false
    @Environment(\.themeContext) private var theme
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .modifier(GlassBackground(shape: shape, interactive: interactive))
            .overlay(
                shape.stroke(hairlineColor, lineWidth: 0.75)
            )
    }

    private var hairlineColor: Color {
        (colorScheme == .dark ? Color.white : Color.black).opacity(theme.hairline)
    }
}

private struct GlassBackground<S: Shape>: ViewModifier {
    var shape: S
    var interactive: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            content.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: shape)
            .shadow(color: .black.opacity(0.06), radius: 12, y: 4)
    }
}

extension View {
    func glassSurface<S: Shape>(_ shape: S, interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: shape, interactive: interactive))
    }

    func glassCapsule(interactive: Bool = false) -> some View {
        glassSurface(Capsule(), interactive: interactive)
    }

    func glassCard(radius: CGFloat = Theme.Radius.card) -> some View {
        glassSurface(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// Dezenter Schatten-Halo (Design-Entscheidung 4): gilt für Titel und Bubbles und skaliert mit der
/// Glow-Intensität aus den Einstellungen (0 = aus). Im Hellmodus ein weicher Schatten, im Dunkelmodus
/// ein sehr leiser heller Schein.
struct SoftHalo: ViewModifier {
    var style: HaloStyle
    @Environment(\.themeContext) private var theme
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let dark = colorScheme == .dark
        let base = dark ? Color.white : Color.black
        // Im Dunkelmodus wirkt ein heller Schein stärker – daher abgeschwächt.
        let intensity = theme.glowIntensity * (dark ? 0.55 : 1)
        content
            .shadow(color: base.opacity(style.innerOpacity * intensity),
                    radius: style.innerRadius * max(0.4, intensity),
                    y: dark ? 0 : style.yOffset * intensity)
            .shadow(color: base.opacity(style.outerOpacity * intensity),
                    radius: style.outerRadius * max(0.4, intensity),
                    y: dark ? 0 : style.yOffset * 1.6 * intensity)
    }
}

extension View {
    func softHalo(_ style: HaloStyle = Theme.Halo.bubble) -> some View { modifier(SoftHalo(style: style)) }

    /// Halo um Überschriften wie den App-Titel *Uni-Sheets*.
    func ambientGlow() -> some View { modifier(SoftHalo(style: Theme.Halo.title)) }
}
