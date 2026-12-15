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
