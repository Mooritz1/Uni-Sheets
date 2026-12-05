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

/// Sanfter Ambient-Glow, z. B. um den App-Titel.
struct AmbientGlow: ViewModifier {
    @Environment(\.themeContext) private var theme
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let base = colorScheme == .dark ? Color.white : Color.black
        let intensity = theme.glowIntensity
        content
            .shadow(color: base.opacity(0.10 * intensity), radius: 18 * intensity)
            .shadow(color: base.opacity(0.06 * intensity), radius: 42 * intensity)
    }
}

extension View {
    func ambientGlow() -> some View { modifier(AmbientGlow()) }
}
