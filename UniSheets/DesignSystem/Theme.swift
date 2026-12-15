import AppKit
import SwiftUI

/// Design-Tokens „Himmlisch Clean“. Alle Views beziehen Abstände, Radien und Farben von hier,
/// damit Phase 3 (Design-Feinschliff) nur an dieser Stelle drehen muss.
enum Theme {
    enum Spacing {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let s: CGFloat = 12
        static let m: CGFloat = 16
        static let l: CGFloat = 24
        static let xl: CGFloat = 36
        static let xxl: CGFloat = 56
    }

    enum Radius {
        static let pill: CGFloat = 999
        static let card: CGFloat = 20
        static let control: CGFloat = 12
    }

    /// Glas-Pillen: Höhe fest je Größe, Breite folgt der Titellänge (bis `maxWidth`).
    enum Bubble {
        static let columns = 5
        static let gridSpacing: CGFloat = 18
        static let gridCellWidth: CGFloat = 164
    }

    enum Motion {
        static let arrange = Animation.spring(response: 0.7, dampingFraction: 0.82)
        static let hover = Animation.spring(response: 0.28, dampingFraction: 0.78)
        static let signal = Animation.easeInOut(duration: 0.6)
        /// Zoom in eine Bubble hinein bzw. zurück heraus.
        static let zoom = Animation.spring(response: 0.52, dampingFraction: 0.9)
        static let gridAppear = Animation.spring(response: 0.5, dampingFraction: 0.86)
    }

    /// Halo-Schatten (dezent, skaliert mit der Glow-Intensität aus den Einstellungen).
    enum Halo {
        /// Bubbles: enger, weicher Schatten.
        static let bubble = HaloStyle(innerOpacity: 0.07, innerRadius: 8, outerOpacity: 0.05, outerRadius: 22, yOffset: 4)
        /// Hervorgehobene Bubble (Hover/Drag).
        static let lifted = HaloStyle(innerOpacity: 0.10, innerRadius: 12, outerOpacity: 0.07, outerRadius: 34, yOffset: 8)
        /// Titel: breiter, sehr weicher Halo.
        static let title = HaloStyle(innerOpacity: 0.10, innerRadius: 14, outerOpacity: 0.06, outerRadius: 40, yOffset: 2)
    }

    static func accentColor(_ choice: AccentChoice) -> Color {
        switch choice {
        case .monochrome: .primary
        case .graphite: Color(white: 0.42)
        case .blue: Color(red: 0.20, green: 0.45, blue: 0.95)
        case .indigo: Color(red: 0.36, green: 0.34, blue: 0.86)
        case .teal: Color(red: 0.10, green: 0.55, blue: 0.58)
        case .green: Color(red: 0.22, green: 0.62, blue: 0.38)
        case .orange: Color(red: 0.95, green: 0.55, blue: 0.20)
        case .rose: Color(red: 0.88, green: 0.36, blue: 0.48)
        }
    }

    /// Tint für Systemsteuerelemente (Schalter, Fortschritt, Auswahl). Bei „Monochrom“ ein konkretes Schwarz bzw. im
    /// Dunkelmodus ein mittleres Grau statt `.primary`: Sonst wären eingeschaltete Schalter im Dunkelmodus weiß auf weiß.
    static func controlTint(_ choice: AccentChoice) -> Color {
        guard choice == .monochrome else { return accentColor(choice) }
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
                ? NSColor(white: 0.48, alpha: 1) : NSColor(white: 0.1, alpha: 1)
        })
    }

    static func colorScheme(_ mode: AppearanceMode) -> ColorScheme? {
        switch mode {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// Deckkraft der Hairline-Konturen je Kontraststufe.
    static func hairlineOpacity(_ contrast: ContrastLevel) -> Double {
        switch contrast {
        case .soft: 0.08
        case .standard: 0.14
        case .high: 0.32
        }
    }

    static func secondaryTextOpacity(_ contrast: ContrastLevel) -> Double {
        switch contrast {
        case .soft: 0.5
        case .standard: 0.62
        case .high: 0.85
        }
    }
}

/// Parameter eines zweilagigen Schatten-Halos.
struct HaloStyle: Equatable, Sendable {
    var innerOpacity: Double
    var innerRadius: CGFloat
    var outerOpacity: Double
    var outerRadius: CGFloat
    var yOffset: CGFloat
}

/// Größen der Glas-Pillen.
enum PillSize: Sendable {
    /// System-Bubbles auf dem Start-Canvas („Timer Optionen“, „Unterlagen“).
    case large
    /// Unter-Bubbles auf dem Canvas.
    case regular
    /// Raster der Ebenen-Ansichten.
    case grid
    /// „App-Einstellungen“ unten links.
    case compact

    var height: CGFloat {
        switch self {
        case .large: 54
        case .regular: 40
        case .grid: 46
        case .compact: 36
        }
    }

    var fontSize: CGFloat {
        switch self {
        case .large: 16
        case .regular: 13
        case .grid: 14
        case .compact: 12.5
        }
    }

    var iconSize: CGFloat { fontSize * 0.95 }

    /// Durchmesser der runden Glas-Bubbles auf dem Start-Canvas (Feedback Moritz: dort rund).
    var orbDiameter: CGFloat {
        switch self {
        case .large: 138
        case .regular: 102
        case .grid: 110
        case .compact: 84
        }
    }
    var horizontalPadding: CGFloat { height * 0.42 }
    var maxWidth: CGFloat {
        switch self {
        case .large: 300
        case .regular: 240
        case .grid: Theme.Bubble.gridCellWidth
        case .compact: 220
        }
    }
}

/// Theme-Werte, die über die Umgebung an alle Views weitergegeben werden.
struct ThemeContext: Equatable {
    var accent: Color = .primary
    /// Akzent „Monochrom“ (Schriftfarbe): Hervorgehobenes braucht dann umgekehrte Farben, siehe `AccentProminentButtonStyle`.
    var accentIsMonochrome = true
    var contrast: ContrastLevel = .standard
    var glowIntensity: Double = 0.6
    var reduceMotion = false
    /// Bubbles auf dem Start-Canvas schweben im Ruhezustand ganz leicht.
    var idleMotion = true

    var hairline: Double { Theme.hairlineOpacity(contrast) }
}

extension EnvironmentValues {
    @Entry var themeContext = ThemeContext()
}
