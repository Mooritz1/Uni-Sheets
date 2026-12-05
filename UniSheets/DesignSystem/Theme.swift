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

    enum Bubble {
        static let systemDiameter: CGFloat = 150
        static let childDiameter: CGFloat = 118
        static let gridDiameter: CGFloat = 132
        static let columns = 5
    }

    enum Motion {
        static let arrange = Animation.spring(response: 0.7, dampingFraction: 0.82)
        static let hover = Animation.easeOut(duration: 0.18)
        static let signal = Animation.easeInOut(duration: 0.6)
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

/// Theme-Werte, die über die Umgebung an alle Views weitergegeben werden.
struct ThemeContext: Equatable {
    var accent: Color = .primary
    var contrast: ContrastLevel = .standard
    var glowIntensity: Double = 0.6
    var reduceMotion = false

    var hairline: Double { Theme.hairlineOpacity(contrast) }
}

extension EnvironmentValues {
    @Entry var themeContext = ThemeContext()
}
