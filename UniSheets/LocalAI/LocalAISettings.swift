import Foundation

/// Woher die optionale KI kommt. Spiegel: `windows/src/core/localai/settings.ts` (dort ohne `apple`).
enum AIProvider: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Keine KI: Uni-Sheets arbeitet vollständig mit der eingebauten Analyse.
    case off
    /// Apples On-Device-Modell (Apple Intelligence, macOS 26). Nur Text, klein.
    case apple
    /// Ollama (empfohlen): kostenloses Programm für lokale Modelle, auch mit Bildverständnis.
    case ollama
    /// OpenAI-kompatibler lokaler Server (LM Studio, llama.cpp, Jan …).
    case openAI = "openai"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: "Aus"
        case .apple: "Apple Intelligence"
        case .ollama: "Ollama (empfohlen)"
        case .openAI: "LM Studio / OpenAI-kompatibel"
        }
    }
    /// Läuft über einen lokalen Server (statt Apples Framework)?
    var usesServer: Bool { self == .ollama || self == .openAI }
}

/// Voreinstellungen für Tempo und Gründlichkeit. Spiegel: `AIPreset` in `settings.ts`.
enum AIPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case fast, balanced, thorough, custom
    var id: String { rawValue }
    var label: String {
        switch self {
        case .fast: "Schnell"
        case .balanced: "Ausgewogen"
        case .thorough: "Gründlich"
        case .custom: "Eigene"
        }
    }
    var detail: String {
        switch self {
        case .fast: "Kleinere Abschnitte, Seitenbilder in geringerer Auflösung. Für Rechner mit wenig Arbeitsspeicher oder sehr viele Dateien."
        case .balanced: "Empfohlen: gute Ergebnisse bei angenehmem Tempo."
        case .thorough: "Mehr Text und Seitenbilder je Anfrage, höhere Auflösung, das Modell denkt vor der Antwort nach. Deutlich langsamer, braucht mehr Arbeitsspeicher."
        case .custom: "Alle Werte selbst wählen."
        }
    }
    /// Empfehlung nach Arbeitsspeicher (GB).
    static func recommended(forRAMGB ram: Int) -> AIPreset { ram >= 32 ? .thorough : ram >= 12 ? .balanced : .fast }
}

/// Wirksame Werte für Anfragen und Seitenbilder.
struct AITuning: Sendable, Equatable {
    /// Kontextlänge je Anfrage (Ollama `num_ctx`).
    var contextTokens: Int
    /// Längste Kante der Seitenbilder in Pixeln.
    var imageMaxSide: Int
    /// Höchstens so viele Seitenbilder je Anfrage.
    var imagesPerCall: Int
    /// Modelle mit Denkmodus vor der Antwort nachdenken lassen (langsamer, oft gründlicher).
    var thinking: Bool

    static func preset(_ p: AIPreset) -> AITuning {
        switch p {
        case .fast: AITuning(contextTokens: 8_192, imageMaxSide: 1_024, imagesPerCall: 2, thinking: false)
        case .balanced, .custom: AITuning(contextTokens: 16_384, imageMaxSide: 1_280, imagesPerCall: 3, thinking: false)
        case .thorough: AITuning(contextTokens: 32_768, imageMaxSide: 1_600, imagesPerCall: 5, thinking: true)
        }
    }

    static let contextChoices = [8_192, 16_384, 32_768]
    static let imageChoices = [1_024, 1_280, 1_600]

    /// Textmenge je Anfrage passend zur Kontextlänge (≈ 3,5 Zeichen je Token, Platz für Bilder und Antwort).
    var budget: AIBudget {
        let chars = min(24_000, Int(Double(contextTokens) * 0.55))
        return AIBudget(charsPerCall: chars, charsPerSection: max(1_600, chars * 36 / 100), sectionsPerCall: contextTokens >= 32_768 ? 8 : 6, imagesPerCall: imagesPerCall)
    }
}

/// Einstellungen der optionalen lokalen KI. Gespeichert in `settings.json` (Schlüssel `localAI`).
struct LocalAISettings: Codable, Sendable, Equatable {
    static let defaultOllamaURL = "http://127.0.0.1:11434"
    static let defaultOpenAIURL = "http://127.0.0.1:1234/v1"

    var provider: AIProvider = .apple
    var baseURL: String = LocalAISettings.defaultOllamaURL
    /// Modellname, z. B. „qwen3.5:4b“. Leer = noch keins gewählt.
    var model: String = ""
    /// Zusammenfassungen, Überblick, Stichpunkte und Begriffe je Datei erzeugen.
    var notes: Bool = true
    /// Seiten als Bild mitschicken (Scans, Diagramme, Tafelbilder, Fotos).
    var vision: Bool = true
    /// Lernkarten mit der KI erzeugen.
    var cards: Bool = true
    /// Erklärungen auf Abruf in der Stichpunkt-Karte.
    var explanations: Bool = true
    /// So lange bleibt das Modell nach der letzten Anfrage im Arbeitsspeicher (Minuten, 0 = sofort freigeben).
    var keepAliveMinutes: Int = 2
    /// Tempo/Gründlichkeit. Bei `.custom` gelten die Einzelwerte darunter.
    var preset: AIPreset = .balanced
    var contextTokens: Int = 16_384
    var imageMaxSide: Int = 1_280
    var imagesPerCall: Int = 3
    var thinking: Bool = false
    /// Geplanter Durchlauf (z. B. nachts).
    var schedule = AISchedule()
    /// Modell für den geplanten Durchlauf (leer = wie `model`). Nachts darf es größer und langsamer sein.
    var nightModel: String = ""
    /// Modell für Chat und Erklärungen (leer = wie `model`). Hier zählt eine schnelle Antwort.
    var chatModel: String = ""

    /// Wofür ein Modell gerade arbeitet.
    enum Role: Sendable { case background, night, chat }

    /// Modell für eine Aufgabe (fällt auf das Standardmodell zurück).
    func model(for role: Role) -> String {
        switch role {
        case .background: model
        case .night: nightModel.isEmpty ? model : nightModel
        case .chat: chatModel.isEmpty ? model : chatModel
        }
    }

    /// Einstellungen mit dem Modell der Aufgabe (für `LocalAIClient`/`LocalAIEngine`).
    func forRole(_ role: Role) -> LocalAISettings {
        var copy = self
        copy.model = model(for: role)
        return copy
    }

    /// Einstellungen für den Nachtlauf; `override` ersetzt das Nachtmodell nur für diesen Lauf.
    func nightRun(override: String?) -> LocalAISettings {
        var copy = forRole(.night)
        if let override { copy.model = override }
        return copy
    }

    /// Werte, die tatsächlich verwendet werden.
    var tuning: AITuning {
        preset == .custom
            ? AITuning(contextTokens: contextTokens, imageMaxSide: imageMaxSide, imagesPerCall: imagesPerCall, thinking: thinking)
            : .preset(preset)
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = LocalAISettings()
        provider = (try? c.decodeIfPresent(AIProvider.self, forKey: .provider)) ?? d.provider
        let url = (try? c.decodeIfPresent(String.self, forKey: .baseURL))?.trimmingCharacters(in: .whitespaces) ?? ""
        baseURL = url.isEmpty ? (provider == .openAI ? Self.defaultOpenAIURL : Self.defaultOllamaURL) : url
        let name = (try? c.decodeIfPresent(String.self, forKey: .model)) ?? nil
        model = name?.trimmingCharacters(in: .whitespaces) ?? ""
        notes = (try? c.decodeIfPresent(Bool.self, forKey: .notes)) ?? d.notes
        vision = (try? c.decodeIfPresent(Bool.self, forKey: .vision)) ?? d.vision
        cards = (try? c.decodeIfPresent(Bool.self, forKey: .cards)) ?? d.cards
        explanations = (try? c.decodeIfPresent(Bool.self, forKey: .explanations)) ?? d.explanations
        let keep = (try? c.decodeIfPresent(Int.self, forKey: .keepAliveMinutes)) ?? d.keepAliveMinutes
        keepAliveMinutes = min(60, max(0, keep))
        preset = (try? c.decodeIfPresent(AIPreset.self, forKey: .preset)) ?? d.preset
        contextTokens = min(131_072, max(2_048, (try? c.decodeIfPresent(Int.self, forKey: .contextTokens)) ?? d.contextTokens))
        imageMaxSide = min(2_048, max(512, (try? c.decodeIfPresent(Int.self, forKey: .imageMaxSide)) ?? d.imageMaxSide))
        imagesPerCall = min(8, max(1, (try? c.decodeIfPresent(Int.self, forKey: .imagesPerCall)) ?? d.imagesPerCall))
        thinking = (try? c.decodeIfPresent(Bool.self, forKey: .thinking)) ?? d.thinking
        schedule = (try? c.decodeIfPresent(AISchedule.self, forKey: .schedule)) ?? d.schedule
        nightModel = ((try? c.decodeIfPresent(String.self, forKey: .nightModel)) ?? nil)?.trimmingCharacters(in: .whitespaces) ?? ""
        chatModel = ((try? c.decodeIfPresent(String.self, forKey: .chatModel)) ?? nil)?.trimmingCharacters(in: .whitespaces) ?? ""
    }

    /// Server-KI eingeschaltet und vollständig eingerichtet (Server + Modell)?
    var isServerConfigured: Bool { provider.usesServer && !model.isEmpty && !baseURL.isEmpty }

    /// Nur Adressen auf diesem Rechner gelten als „lokal“.
    static func isLoopback(_ url: String) -> Bool {
        guard let host = URL(string: url)?.host()?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) else { return false }
        if host == "localhost" || host == "::1" || host.hasSuffix(".localhost") { return true }
        let parts = host.split(separator: ".")
        return parts.count == 4 && parts[0] == "127" && parts.allSatisfy { Int($0) != nil }
    }
}

/// Links rund um lokale Modelle (gleich in beiden Apps).
enum LocalAILinks {
    /// Erkennt die eigene Hardware im Browser und zeigt passende lokale Modelle.
    static let modelFinder = URL(string: "https://www.canirun.ai")!
    /// Ollama-Bibliothek, gefiltert auf Modelle mit Bildverständnis.
    static let visionModels = URL(string: "https://ollama.com/search?c=vision")!
    static let ollamaDownload = URL(string: "https://ollama.com/download")!
    static let lmStudio = URL(string: "https://lmstudio.ai")!
}

/// Kuratierte Modelle (Stand Dezember 2026). Spiegel: `MODEL_CATALOG` in `settings.ts`.
struct CatalogModel: Identifiable, Hashable, Sendable {
    var id: String
    var label: String
    /// Download-Größe in GB (Ollama, 4-Bit).
    var sizeGB: Double
    /// Ab so viel Arbeitsspeicher (GB) empfohlen.
    var minRAMGB: Int
    var blurb: String

    static let catalog: [CatalogModel] = [
        CatalogModel(id: "qwen3.5:2b", label: "Qwen 3.5 · 2B", sizeGB: 2.7, minRAMGB: 8, blurb: "Für Rechner mit 8 GB. Schnell, solide bei Texten und Folien."),
        CatalogModel(id: "qwen3.5:4b", label: "Qwen 3.5 · 4B", sizeGB: 3.4, minRAMGB: 16, blurb: "Empfohlen: wenig Arbeitsspeicher, stark bei PDFs, Scans und Formeln."),
        CatalogModel(id: "qwen3.5:9b", label: "Qwen 3.5 · 9B", sizeGB: 6.6, minRAMGB: 24, blurb: "Beste Qualität für 24 GB und mehr, etwas langsamer."),
        CatalogModel(id: "gemma4:e4b", label: "Gemma 4 · E4B", sizeGB: 6.6, minRAMGB: 16, blurb: "Alternative von Google, sehr gutes Deutsch, versteht auch Handschrift."),
    ]

    /// Größere Modelle für den Nachtlauf (Zeit egal, Qualität zählt). Ob sie auf dem Rechner taugen, zeigt der Modellvergleich.
    static let nightCatalog: [CatalogModel] = [
        CatalogModel(id: "qwen3.5:9b", label: "Qwen 3.5 · 9B", sizeGB: 6.6, minRAMGB: 16, blurb: "Deutlich gründlicher als 4B und passt gut in 16 bis 24 GB."),
        CatalogModel(id: "qwen3.5:27b", label: "Qwen 3.5 · 27B", sizeGB: 17, minRAMGB: 32, blurb: "Noch einmal gründlicher, aber langsam. Ab 32 GB; mit 24 GB knapp, nur nachts und mit wenig anderen Programmen."),
    ]

    /// Nachtmodell-Vorschlag nach Arbeitsspeicher: das größte, das sicher passt.
    static func recommendedNight(forRAMGB ram: Int) -> CatalogModel {
        nightCatalog.last { $0.minRAMGB <= ram } ?? nightCatalog[0]
    }

    /// Empfehlung nach Arbeitsspeicher (GB). Sparsam: im Zweifel das kleinere Modell.
    static func recommended(forRAMGB ram: Int) -> CatalogModel {
        if ram >= 32 { return catalog[2] }
        if ram >= 12 { return catalog[1] }
        return catalog[0]
    }

    /// Modell, das nach dem Umschalten auf einen Server von selbst gewählt wird: die Empfehlung, sonst ein anderes
    /// installiertes Katalog-Modell, sonst das erste installierte. Spiegel: `autoModelChoice` (settings.ts).
    static func autoChoice(installed: [String], recommended: String) -> String? {
        func has(_ id: String) -> String? { installed.first { LocalAISetup.sameModel($0, id) } }
        return has(recommended) ?? catalog.lazy.compactMap { has($0.id) }.first ?? installed.first
    }

    static var installedRAMGB: Int { Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded()) }

    var sizeLabel: String { sizeGB.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "de_DE"))) + " GB" }
}
