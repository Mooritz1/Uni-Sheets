import Foundation

/// Art einer Unterlage – bestimmt Gliederung in der Seitenleiste und Gewichtung im Lernzettel.
enum DocumentKind: String, Codable, Sendable, CaseIterable {
    case lecture
    case script
    case exercise
    case solution
    case exam
    case organisational
    case other

    var label: String {
        switch self {
        case .lecture: "Vorlesung"
        case .script: "Skript"
        case .exercise: "Übung"
        case .solution: "Lösung"
        case .exam: "Altklausur"
        case .organisational: "Organisatorisches"
        case .other: "Unterlage"
        }
    }

    /// Kurzmarke für die Seitenleiste („Ü 3“, „VL 2“).
    var badgePrefix: String {
        switch self {
        case .lecture, .script, .other: "VL"
        case .exercise: "Ü"
        case .solution: "L"
        case .exam: "K"
        case .organisational: "i"
        }
    }

    var systemImage: String {
        switch self {
        case .lecture: "doc.richtext"
        case .script: "book.closed"
        case .exercise: "pencil.and.list.clipboard"
        case .solution: "checkmark.seal"
        case .exam: "graduationcap"
        case .organisational: "info.circle"
        case .other: "doc.text"
        }
    }

    /// Übungsartige Unterlagen werden in Aufgaben gegliedert.
    var isPractice: Bool { self == .exercise || self == .solution || self == .exam }
}

/// Woher ein Anzeigetitel stammt.
enum TitleSource: String, Codable, Sendable {
    case fileName, content, metadata, keywords
}

/// Formel mit Bezeichnung und Variablen-Erklärungen.
struct FormulaEntry: Identifiable, Codable, Sendable, Hashable {
    var id = UUID()
    /// Die Formel selbst („U = R · I“).
    var expression: String
    /// Bezeichnung, falls im Text genannt („Ohmsches Gesetz“).
    var label: String?
    /// Erklärungen der Formelzeichen („U: Spannung [V]“).
    var symbols: [String]
    var pageIndex: Int
    /// Titel des Themas, in dem die Formel steht.
    var topicTitle: String?
}

/// Begriff mit Erklärung (Glossar).
struct DefinitionEntry: Identifiable, Codable, Sendable, Hashable {
    var id = UUID()
    var term: String
    var explanation: String
    var pageIndex: Int
}

/// Aufgabe eines Übungsblatts, einer Lösung oder Altklausur.
struct ExerciseTask: Identifiable, Codable, Sendable, Hashable {
    var id = UUID()
    /// „1“, „2.3“.
    var number: String
    /// Aufgabentitel aus der Überschrift bzw. aus den wichtigsten Begriffen.
    var title: String
    var pageIndex: Int
    var endPageIndex: Int
    /// Teilaufgaben („a“, „b“, …).
    var parts: [String]
    /// Punkte, falls angegeben.
    var points: Double?
    /// Wichtigste Begriffe der Aufgabe (für die Zuordnung zu Vorlesungen).
    var keywords: [String]
}

/// Kurzfassung eines Themas für die Übersicht.
struct TopicDigest: Identifiable, Codable, Sendable, Hashable {
    var id: UUID { topicID }
    var topicID: UUID
    var title: String
    var pageIndex: Int
    var summary: String
    /// Optional vom lokalen Sprachmodell formuliert.
    var aiSummary: String?
}

/// Vollständige Lernnotizen zu einer Datei: Überblick, Themen-Kurzfassungen, wichtige Punkte,
/// Formeln, Begriffe, Aufgaben und Klausurhinweise. Deterministisch erzeugt; das lokale
/// Sprachmodell darf `aiOverview`/`aiSummary` ergänzen, ersetzt aber nichts.
struct DocumentNotes: Codable, Sendable, Hashable {
    var overview: String
    var digests: [TopicDigest]
    var importantPoints: [KeyPoint]
    var definitions: [DefinitionEntry]
    var formulas: [FormulaEntry]
    var tasks: [ExerciseTask]
    /// Hinweise wie „klausurrelevant“, „kommt in der Prüfung dran“.
    var examHints: [KeyPoint]
    var aiOverview: String? = nil
    /// Zeitpunkt der KI-Verfeinerung (verhindert Wiederholung).
    var aiRefinedAt: Date? = nil
    /// Lokale KI (optional): prüfungsrelevante Stichpunkte, Begriffe und Klausur-Schwerpunkte. Ergänzen die Analyse.
    var aiKeyPoints: [KeyPoint]? = nil
    var aiTerms: [DefinitionEntry]? = nil
    var aiExamFocus: [String]? = nil
    /// Modell, das die KI-Notizen erzeugt hat („qwen3.5:4b“, „Apple Intelligence“).
    var aiModel: String? = nil
    /// „deep“, wenn der Nachtlauf die Datei als Tiefenanalyse ausgewertet hat.
    var aiDepth: String? = nil
    /// Im Nachtlauf vorbereitete, ausführliche Lernkarten (noch nicht in einem Stapel).
    var aiCards: [LocalAIPrompts.AICard]? = nil
    var aiCardsModel: String? = nil
    /// KI-Formeln (gleiches Format wie `formulas`); werden bevorzugt angezeigt, siehe `mergedFormulas`.
    var aiFormulas: [FormulaEntry]? = nil
    /// Inhalts-Hash (`IndexedDocument.contentHash`), auf dem die KI-Felder beruhen. `aiDepth == "deep"` und gleicher
    /// Hash = fertig: kein späterer KI-Lauf überschreibt die Datei (außer „Neu auswerten“ bzw. neue Anmerkungen).
    var aiSourceHash: String? = nil
    /// Anmerkungen (Markierungen, Kommentare, Lesezeichen), die die KI schon kennt: je Eintrag „Seite:Kurz-Hash“.
    /// Kommen neue hinzu, ergänzt der nächste Lauf nur die betroffenen Abschnitte.
    var aiAnnotationKeys: [String]? = nil
    /// Gescheiterte Auswertungen dieses Inhalts. Nach `LocalAIRefinement.maxFailures` wartet die Datei auf „Jetzt auswerten“
    /// oder eine Änderung.
    var aiFailures: Int? = nil

    static let empty = DocumentNotes(overview: "", digests: [], importantPoints: [], definitions: [], formulas: [],
                                     tasks: [], examHints: [])

    var bestOverview: String { aiOverview?.isEmpty == false ? aiOverview! : overview }

    /// KI-Begriffe zuerst, danach Begriffe der eingebauten Analyse, die die KI nicht hat (gleicher Begriff = Dublette).
    static func mergedTerms(ai: [DefinitionEntry]?, base: [DefinitionEntry]) -> [DefinitionEntry] {
        guard let ai, !ai.isEmpty else { return base }
        func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let known = Set(ai.map { key($0.term) })
        return ai + base.filter { !known.contains(key($0.term)) }
    }

    /// KI-Formeln zuerst, danach Formeln der eingebauten Analyse mit anderem Ausdruck (Leerzeichen/Groß-Klein egal).
    static func mergedFormulas(ai: [FormulaEntry]?, base: [FormulaEntry]) -> [FormulaEntry] {
        guard let ai, !ai.isEmpty else { return base }
        let known = Set(ai.map { FormulaExtractor.normalizedKey($0.expression) })
        return ai + base.filter { !known.contains(FormulaExtractor.normalizedKey($0.expression)) }
    }
}
