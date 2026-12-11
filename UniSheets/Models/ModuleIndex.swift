import Foundation

/// Unterstützte Dateitypen. PDF ist Hauptformat, der Rest sind Fallbacks.
enum DocumentFileType: String, Codable, Sendable, CaseIterable {
    case pdf, pptx, docx, image

    static func from(url: URL) -> DocumentFileType? {
        switch url.pathExtension.lowercased() {
        case "pdf": .pdf
        case "pptx": .pptx
        case "docx": .docx
        case "png", "jpg", "jpeg", "heic", "tif", "tiff", "webp", "gif", "bmp": .image
        default: nil
        }
    }
}

/// Wie ein Modul sortiert wird (automatisch erkannt, manuell überschreibbar).
enum ModuleMode: String, Codable, Sendable {
    /// Ordner/Dateien wie „VL1“, „Vorlesung 2“ → chronologische Vorlesungen.
    case structured
    /// Lose Dateisammlung → inhaltliche Gruppierung (Clustering).
    case unstructured
}

/// Eine auf Klausurtermine durchsuchte Datei (Prüfungsplan neben dem Modulordner).
struct ExamScanEntry: Codable, Sendable, Hashable {
    var path: String
    var fingerprint: FileFingerprint
}

/// Fingerabdruck einer Datei für inkrementelle Analyse (nur geänderte Dateien neu analysieren).
struct FileFingerprint: Codable, Sendable, Hashable {
    var size: Int64
    var modifiedAt: Date

    init(size: Int64, modifiedAt: Date) {
        self.size = size
        // Auf ganze Sekunden abschneiden: Der Index wird als ISO-8601 ohne Bruchteile gespeichert.
        // Sonst gälte nach jedem Neustart fast jede Datei als geändert und würde neu analysiert.
        self.modifiedAt = Date(timeIntervalSinceReferenceDate: modifiedAt.timeIntervalSinceReferenceDate.rounded(.down))
    }

    init?(url: URL) {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize, let date = values.contentModificationDate else { return nil }
        self.init(size: Int64(size), modifiedAt: date)
    }
}

/// Art eines extrahierten Stichpunkts.
enum KeyPointKind: String, Codable, Sendable {
    case keyPoint
    case definition
    case summary
    case formula
}

/// Einzelner Stichpunkt mit exakter Seitenreferenz.
struct KeyPoint: Identifiable, Codable, Sendable, Hashable {
    var id = UUID()
    var text: String
    var kind: KeyPointKind
    /// 0-basierter Seitenindex im Originaldokument.
    var pageIndex: Int
    /// Relevanz-Score aus TF-IDF/TextRank (0…1).
    var score: Double
}

/// Thema/Unterthema, erkannt über Schriftgrößen-Hierarchie (Überschriften) im Dokument.
struct Topic: Identifiable, Codable, Sendable, Hashable {
    var id = UUID()
    var title: String
    /// Überschriftenebene (0 = Kapitel, 1 = Abschnitt, …).
    var level: Int
    var documentID: UUID
    var pageIndex: Int
    var keyPoints: [KeyPoint]
    var subtopics: [Topic]
    /// Letzte Seite (0-basiert), die noch zu diesem Thema gehört (inklusive Unterthemen).
    var endPageIndex: Int? = nil
    /// Optionale Erklärung vom lokalen Sprachmodell (`LocalAISummarizer`). Nur Verfeinerung –
    /// die Stichpunkt-Karte funktioniert ohne sie vollständig.
    var aiExplanation: String? = nil

    /// Alle Themen dieses Teilbaums (Tiefensuche, inklusive `self`).
    var flattened: [Topic] { [self] + subtopics.flatMap(\.flattened) }
}

/// Ein analysiertes Dokument innerhalb eines Moduls.
struct IndexedDocument: Identifiable, Codable, Sendable, Hashable {
    var id = UUID()
    /// Pfad relativ zum Modulordner.
    var relativePath: String
    var fileType: DocumentFileType
    var fingerprint: FileFingerprint
    var pageCount: Int
    var title: String
    /// `true`, wenn mindestens eine Seite per Vision-OCR gelesen wurde.
    var usedOCR: Bool
    var keywords: [String]
    var topics: [Topic]
    var analyzedAt: Date
    /// Extrahierter Anzeigetitel (aus Dateiname oder Inhalt) – ersetzt den Dateinamen in der Seitenleiste.
    var displayTitle: String? = nil
    var titleSource: TitleSource? = nil
    /// Vorlesung, Übung, Lösung, Altklausur, …
    var kind: DocumentKind? = nil
    /// Nummer der Vorlesung bzw. des Übungsblatts, falls erkennbar.
    var sequenceNumber: Int? = nil
    /// Lernnotizen (Überblick, Kernpunkte, Formeln, Begriffe, Aufgaben).
    var notes: DocumentNotes? = nil

    var resolvedKind: DocumentKind { kind ?? .other }
}

/// Gruppe in der linken Seitenleiste: entweder eine Vorlesung (strukturiert)
/// oder ein inhaltlicher Cluster (unstrukturiert).
struct LectureGroup: Identifiable, Codable, Sendable, Hashable {
    var id = UUID()
    /// Vorlesungsnummer bei strukturierten Modulen.
    var number: Int?
    var title: String
    var documentIDs: [UUID]
    /// Art des Abschnitts (Vorlesung, Übungen, Altklausuren, …). `nil` = Vorlesung/Themengruppe.
    var kind: DocumentKind? = nil
    /// Nur Anzeige: selbst angelegter Abschnitt (darf leer sein, wird nie im Index gespeichert).
    var isCustom: Bool? = nil
}

/// Klausurtermin eines Moduls.
struct ExamDate: Codable, Sendable, Hashable {
    enum Source: String, Codable, Sendable { case manual, extractedFromPDF, extractedFromImage }

    var date: Date
    /// `false`, wenn nur ein Datum ohne Uhrzeit bekannt ist.
    var hasTime: Bool
    var durationMinutes: Int?
    var location: String?
    var source: Source
    /// EventKit-Identifier nach Export in den Apple Kalender (verhindert Duplikate).
    var calendarEventIdentifier: String?
}

/// Vollständiger Analyse-Index eines Moduls. Gespeichert unter
/// `~/Library/Application Support/UniSheets/Indexes/<moduleNodeID>.json`.
struct ModuleIndex: Codable, Sendable, Equatable {
    static let currentSchemaVersion = 3

    var schemaVersion = ModuleIndex.currentSchemaVersion
    var moduleNodeID: UUID
    var mode: ModuleMode
    /// `true`, wenn der Nutzer den Modus manuell gesetzt hat (Auto-Erkennung überschreibt ihn dann nicht).
    var modeIsUserDefined: Bool
    var documents: [IndexedDocument]
    var groups: [LectureGroup]
    var examDate: ExamDate?
    var lastAnalyzedAt: Date?
    /// Bereits nach einem Klausurtermin durchsuchte Plan-Dateien außerhalb des Modulordners (Semesterordner),
    /// damit unveränderte Dateien nicht erneut gelesen werden.
    var examScan: [ExamScanEntry]?

    init(moduleNodeID: UUID, mode: ModuleMode) {
        self.moduleNodeID = moduleNodeID
        self.mode = mode
        self.modeIsUserDefined = false
        self.documents = []
        self.groups = []
        self.examDate = nil
        self.lastAnalyzedAt = nil
    }

    func document(withRelativePath path: String) -> IndexedDocument? {
        documents.first { $0.relativePath == path }
    }
}
