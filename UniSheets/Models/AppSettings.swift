import Foundation

enum AppearanceMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "System"
        case .light: "Hell"
        case .dark: "Dunkel"
        }
    }
}

enum ContrastLevel: String, Codable, Sendable, CaseIterable, Identifiable {
    case soft, standard, high
    var id: String { rawValue }
    var label: String {
        switch self {
        case .soft: "Sanft"
        case .standard: "Standard"
        case .high: "Hoch"
        }
    }
}

/// Akzentfarbe. Standard ist monochrom (Schwarz/Weiß je nach Erscheinungsbild).
enum AccentChoice: String, Codable, Sendable, CaseIterable, Identifiable {
    case monochrome, graphite, blue, indigo, teal, green, orange, rose
    var id: String { rawValue }
    var label: String {
        switch self {
        case .monochrome: "Monochrom"
        case .graphite: "Graphit"
        case .blue: "Blau"
        case .indigo: "Indigo"
        case .teal: "Petrol"
        case .green: "Grün"
        case .orange: "Orange"
        case .rose: "Rosé"
        }
    }
}

/// Was beim App-Start angezeigt wird.
enum StartScreen: Codable, Sendable, Hashable {
    case canvas
    case lastOpened
    case node(UUID)
}

enum TimerSignal: String, Codable, Sendable, CaseIterable, Identifiable {
    case visual, acoustic, audiovisual
    var id: String { rawValue }
    var label: String {
        switch self {
        case .visual: "Visuell"
        case .acoustic: "Akustisch"
        case .audiovisual: "Audiovisuell"
        }
    }
    var playsSound: Bool { self != .visual }
    var showsVisual: Bool { self != .acoustic }
}

struct TimerSettings: Codable, Sendable, Equatable {
    var focusMinutes: Int = 45
    var pauseMinutes: Int = 10
    /// Nach so vielen Lerneinheiten folgt eine lange Pause (0 = deaktiviert).
    var longPauseEvery: Int = 0
    var longPauseMinutes: Int = 25
    var signal: TimerSignal = .audiovisual
    /// Name eines System-Sounds (`NSSound(named:)`), z. B. „Glass“, „Tink“, „Hero“.
    var soundName: String = "Glass"
    /// Nächste Phase automatisch starten.
    var autoStartNextPhase: Bool = true

    static let availableSounds = ["Glass", "Tink", "Hero", "Ping", "Pop", "Purr", "Submarine", "Blow", "Bottle", "Frog", "Funk", "Morse", "Sosumi", "Basso"]
}

/// Alle Nutzereinstellungen. Gespeichert unter `~/Library/Application Support/UniSheets/settings.json`
/// (bewusst nicht in UserDefaults, damit alle Nutzerdaten an einem Ort liegen).
struct AppSettings: Codable, Sendable, Equatable {
    static let currentSchemaVersion = 1

    var schemaVersion = AppSettings.currentSchemaVersion
    var appearance: AppearanceMode = .light
    var accent: AccentChoice = .monochrome
    var contrast: ContrastLevel = .standard
    /// Intensität des Ambient-Glows um den Titel (0 = aus, 1 = maximal).
    var glowIntensity: Double = 0.6
    var startScreen: StartScreen = .canvas
    var lastOpenedNodeID: UUID?
    /// Animationen reduzieren (zusätzlich zur System-Einstellung).
    var reduceMotion: Bool = false
    /// Bubbles auf dem Start-Canvas schweben im Ruhezustand ganz leicht.
    var canvasIdleMotion: Bool = true
    /// Sammel-Bubble „Dateien“ für lose Dateien im Uni-Ordner auf dem Start-Canvas zeigen.
    var canvasShowsLooseFiles: Bool = true
    /// Abgelegte Position der „Dateien“-Bubble als Versatz (pt) zur Haupt-Bubble; `nil` = automatisch.
    var canvasLooseFilesOffset: CanvasPoint?
    /// Zoom und Ausschnitt des Start-Canvas; `nil` = 100 %, unverschoben.
    var canvasView: CanvasViewState?
    var timer = TimerSettings()
    /// Neu hinzugefügte Dateien automatisch im Hintergrund analysieren.
    var liveSyncEnabled: Bool = true
    /// Optionalen lokalen KI-Hook (FoundationModels) nutzen, falls verfügbar.
    var useLocalAIIfAvailable: Bool = false
    /// Lernnotizen (Überblick, Themen-Kurzfassungen) nach der Analyse automatisch mit Apple Intelligence
    /// verfeinern, falls auf dem Mac verfügbar. Die deterministischen Notizen bleiben immer erhalten.
    var aiNotesEnabled: Bool = true
    /// Bei Fehlern nach einem anonymen Bericht fragen (nie automatisch senden).
    var askToReportErrors: Bool = true
    /// Vor „Aus Uni-Sheets entfernen“ nachfragen (im Dialog mit „Nicht wieder anzeigen“ abschaltbar).
    var confirmBubbleRemoval: Bool = true
    /// Dateiendungen in Bubble-Titeln ausblenden („Skript“ statt „Skript.pdf“).
    var hideFileExtensions: Bool = true
    /// Modul-Viewer: Stichpunkt-Karte im Split-Screen neben dem Dokument zeigen.
    var moduleShowsKeyPointCard: Bool = false
    /// Modul-Viewer: Breitenanteil der Stichpunkt-Karte (0,25…0,65).
    var moduleCardFraction: Double = 0.4
    /// Modul-Viewer: Breite der linken Seitenleiste in pt.
    var moduleSidebarWidth: Double = 290
    /// Optionale KI: Apple Intelligence oder ein lokaler Server (Ollama, LM Studio). Ersetzt die beiden alten
    /// Schalter `aiNotesEnabled` (→ `localAI.notes`) und `useLocalAIIfAvailable` (→ `localAI.explanations`).
    var localAI = LocalAISettings()
    /// Zuletzt geöffneter Tab der Einstellungen.
    var settingsTab: String?
    /// Lernnotizen in der KI-Fassung zeigen (sonst nur die eingebaute Analyse).
    var showAIContent: Bool = true

    init() {}

    // Tolerantes Decoding: fehlende Felder (ältere Versionen) fallen auf Standardwerte zurück.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? d.schemaVersion
        appearance = try c.decodeIfPresent(AppearanceMode.self, forKey: .appearance) ?? d.appearance
        accent = try c.decodeIfPresent(AccentChoice.self, forKey: .accent) ?? d.accent
        contrast = try c.decodeIfPresent(ContrastLevel.self, forKey: .contrast) ?? d.contrast
        glowIntensity = try c.decodeIfPresent(Double.self, forKey: .glowIntensity) ?? d.glowIntensity
        startScreen = try c.decodeIfPresent(StartScreen.self, forKey: .startScreen) ?? d.startScreen
        lastOpenedNodeID = try c.decodeIfPresent(UUID.self, forKey: .lastOpenedNodeID)
        reduceMotion = try c.decodeIfPresent(Bool.self, forKey: .reduceMotion) ?? d.reduceMotion
        canvasIdleMotion = try c.decodeIfPresent(Bool.self, forKey: .canvasIdleMotion) ?? d.canvasIdleMotion
        canvasShowsLooseFiles = try c.decodeIfPresent(Bool.self, forKey: .canvasShowsLooseFiles) ?? d.canvasShowsLooseFiles
        canvasLooseFilesOffset = try c.decodeIfPresent(CanvasPoint.self, forKey: .canvasLooseFilesOffset)
        canvasView = try c.decodeIfPresent(CanvasViewState.self, forKey: .canvasView)
        timer = try c.decodeIfPresent(TimerSettings.self, forKey: .timer) ?? d.timer
        liveSyncEnabled = try c.decodeIfPresent(Bool.self, forKey: .liveSyncEnabled) ?? d.liveSyncEnabled
        useLocalAIIfAvailable = try c.decodeIfPresent(Bool.self, forKey: .useLocalAIIfAvailable) ?? d.useLocalAIIfAvailable
        aiNotesEnabled = try c.decodeIfPresent(Bool.self, forKey: .aiNotesEnabled) ?? d.aiNotesEnabled
        askToReportErrors = try c.decodeIfPresent(Bool.self, forKey: .askToReportErrors) ?? d.askToReportErrors
        confirmBubbleRemoval = try c.decodeIfPresent(Bool.self, forKey: .confirmBubbleRemoval) ?? d.confirmBubbleRemoval
        hideFileExtensions = try c.decodeIfPresent(Bool.self, forKey: .hideFileExtensions) ?? d.hideFileExtensions
        moduleShowsKeyPointCard = try c.decodeIfPresent(Bool.self, forKey: .moduleShowsKeyPointCard) ?? d.moduleShowsKeyPointCard
        moduleCardFraction = try c.decodeIfPresent(Double.self, forKey: .moduleCardFraction) ?? d.moduleCardFraction
        moduleSidebarWidth = try c.decodeIfPresent(Double.self, forKey: .moduleSidebarWidth) ?? d.moduleSidebarWidth
        if let ai = try? c.decodeIfPresent(LocalAISettings.self, forKey: .localAI) {
            localAI = ai
        } else {
            // Ältere Einstellungen: bisherige Schalter übernehmen.
            localAI.notes = aiNotesEnabled
            localAI.explanations = useLocalAIIfAvailable
        }
        settingsTab = try? c.decodeIfPresent(String.self, forKey: .settingsTab)
        showAIContent = (try? c.decodeIfPresent(Bool.self, forKey: .showAIContent)) ?? d.showAIContent
    }
}
