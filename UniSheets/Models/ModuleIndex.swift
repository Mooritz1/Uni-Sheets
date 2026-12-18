import CryptoKit
import Foundation

/// Unterstützte Dateitypen. PDF ist Hauptformat, der Rest sind Fallbacks.
enum DocumentFileType: String, Codable, Sendable, CaseIterable {
    case pdf, pptx, docx, image

    /// Endung zuerst; bei fehlender oder unbekannter Endung der Inhalt (Moritz hat im 5. Semester Endungen entfernt).
    static func from(url: URL) -> DocumentFileType? {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "pdf": return .pdf
        case "pptx": return .pptx
        case "docx": return .docx
        case "png", "jpg", "jpeg", "heic", "tif", "tiff", "webp", "gif", "bmp": return .image
        default: break
        }
        // Bekannte Fremdformate (txt, zip, mp4 …) nicht lesen; leere Endung oder Zahlen/Kurzstücke („v1.2“) schon.
        if !ext.isEmpty, ext.count >= 2, ext.count <= 5, ext.allSatisfy({ $0.isLetter }) { return nil }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 65_536) else { return nil }
        return sniff(head)
    }

    /// Dateityp am Inhalt, gleiche Regeln wie `sniffType` in `windows/src/core/sniff.ts`.
    static func sniff(_ head: Data) -> DocumentFileType? {
        let b = [UInt8](head.prefix(16))
        func at(_ i: Int) -> UInt8 { i < b.count ? b[i] : 0 }
        if b.count >= 5, at(0) == 0x25, at(1) == 0x50, at(2) == 0x44, at(3) == 0x46, at(4) == 0x2d { return .pdf }
        if at(0) == 0x89, at(1) == 0x50, at(2) == 0x4e, at(3) == 0x47 { return .image }
        if at(0) == 0xff, at(1) == 0xd8, at(2) == 0xff { return .image }
        if at(0) == 0x47, at(1) == 0x49, at(2) == 0x46, at(3) == 0x38 { return .image }
        if at(0) == 0x42, at(1) == 0x4d, head.count > 14 { return .image }
        if (at(0) == 0x49 && at(1) == 0x49 && at(2) == 0x2a && at(3) == 0) ||
            (at(0) == 0x4d && at(1) == 0x4d && at(2) == 0 && at(3) == 0x2a) { return .image }
        if at(0) == 0x52, at(1) == 0x49, at(2) == 0x46, at(3) == 0x46,
           at(8) == 0x57, at(9) == 0x45, at(10) == 0x42, at(11) == 0x50 { return .image }
        if at(0) == 0x50, at(1) == 0x4b, at(2) == 0x03, at(3) == 0x04 {
            let text = String(decoding: head, as: UTF8.self)
            if text.contains("ppt/") { return .pptx }
            if text.contains("word/") { return .docx }
        }
        return nil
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

/// Inhalts-Fingerabdruck einer Datei: SHA-256 der kompletten Dateibytes, hexadezimal und kleingeschrieben.
/// Gleicher Hash = gleicher Inhalt, auch wenn iCloud die Datei neu geschrieben oder jemand sie verschoben hat.
/// Spiegel: `sha256File` in `windows/src/main/hash.ts`.
enum ContentHash {
    /// Liest die Datei in 1-MB-Stücken (speicherschonend). `nil`, wenn sie nicht lesbar ist.
    static func sha256(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        do {
            // Am Dateiende liefert `read` nil bzw. leere Daten; Lesefehler wirft es.
            while try autoreleasepool(invoking: {
                guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { return false }
                hasher.update(data: chunk)
                return true
            }) {}
        } catch { return nil }
        return hex(hasher.finalize())
    }

    private static func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }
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
    /// SHA-256 der Dateibytes (`ContentHash`). Fehlt bei älteren Indizes; wird beim nächsten Lauf einmalig nachgerechnet.
    var contentHash: String? = nil

    var resolvedKind: DocumentKind { kind ?? .other }

    /// Anzeige einer vollständig ausgewerteten Datei (`aiDepth == "deep"`): Rohfunde der eingebauten Analyse, die die KI
    /// geprüft und weggelassen hat (Termine, „Kurze Pause“, Zahlenbeispiele als Formel), fallen aus Begriffen, Formeln
    /// und Themen. Der Index bleibt unverändert, „Original“ zeigt weiter alles. Spiegel: `withoutRawFindings` (studyguide.ts).
    var withoutRawFindings: IndexedDocument {
        guard var n = notes, n.aiRefinedAt != nil, n.aiDepth == "deep" else { return self }
        let summarized = Set(n.digests.filter { $0.aiSummary?.isEmpty == false }.map(\.topicID))
        func worked(_ topics: [Topic]) -> [Topic] {
            topics.compactMap { topic in
                var t = topic
                t.subtopics = worked(topic.subtopics)
                return t.aiExplanation?.isEmpty == false || summarized.contains(t.id) || !t.subtopics.isEmpty ? t : nil
            }
        }
        var copy = self
        let kept = worked(topics)
        // Ohne erklärtes Thema: hat die KI auch keine Stichpunkte, ist die Datei kein Lernstoff (Quelle, Dublette, Orga).
        if !kept.isEmpty || (n.aiKeyPoints ?? []).isEmpty {
            let shown = Set(kept.flatMap(\.flattened).map(\.id))
            copy.topics = kept
            n.digests = n.digests.filter { $0.aiSummary?.isEmpty == false || shown.contains($0.topicID) }
        }
        if n.aiTerms != nil { n.definitions = [] }
        if n.aiFormulas != nil { n.formulas = [] }
        copy.notes = n
        return copy
    }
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
