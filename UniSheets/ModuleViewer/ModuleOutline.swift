import Foundation

/// Zeile der Modul-Seitenleiste: ein Dokument oder ein (Unter-)Thema.
struct OutlineRow: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case document
        case topic(UUID)
    }

    var id: String
    var kind: Kind
    var title: String
    var documentID: UUID
    /// 0-basierter Seitenindex (Themen) bzw. `nil` für Dokumente.
    var pageIndex: Int?
    var level: Int
    var children: [OutlineRow]
    /// Kurzmarke vor dem Titel („Ü 3“, „Lösung“), nur bei Dokument-Zeilen.
    var badge: String? = nil
    /// Art des Dokuments (Symbol in der Seitenleiste).
    var documentKind: DocumentKind? = nil
    /// Eigene Ergänzungen im Seitenbereich der Zeile (Lesezeichen, Kommentare, Mitschriften) – Symbole in der Seitenleiste.
    var bookmarkCount = 0
    var commentCount = 0
    var handnoteCount = 0

    var hasAnnotations: Bool { bookmarkCount + commentCount + handnoteCount > 0 }

    var topicID: UUID? {
        if case .topic(let id) = kind { id } else { nil }
    }

    /// Anzeige „S. 4“ (1-basiert).
    var pageLabel: String? { pageIndex.map { "S. \($0 + 1)" } }
}

/// Abschnitt der Seitenleiste: eine Vorlesung (strukturiert) oder eine Themengruppe (unstrukturiert).
struct OutlineSection: Identifiable, Hashable, Sendable {
    var id: UUID
    /// Vorlesungsnummer, falls bekannt („VL 3“).
    var number: Int?
    var title: String
    var documentIDs: [UUID]
    var rows: [OutlineRow]
    /// Art des Abschnitts (`nil` = Vorlesung/Themengruppe).
    var kind: DocumentKind? = nil
    /// Selbst angelegter Abschnitt (darf leer sein).
    var isCustom = false

    /// Erstes Dokument – Klick auf den Abschnittstitel öffnet es.
    var primaryDocumentID: UUID? { documentIDs.first }

    /// Titel mit Nummer („3. Sensorik“), sofern eine Nummer erkannt wurde.
    var numberedTitle: String { ModuleOutline.numbered(title, number: number) }
}

/// Baut die Seitenleiste aus einem `ModuleIndex` (reine Funktion, testbar).
///
/// Regeln:
/// - Jede `LectureGroup` wird ein Abschnitt; Dokumente, die in keiner Gruppe stehen, landen in „Weitere Dateien“.
/// - Abschnitt mit genau einem Dokument: Themen direkt darunter (keine extra Dateiebene).
///   Hat das Dokument keine Themen, steht es selbst als Zeile da.
/// - Mehrere Dokumente: Dokument-Zeilen mit ihren Themen als Kinder.
/// - Filter (Groß-/Kleinschreibung und Akzente egal): Zeilen bleiben, wenn Titel oder ein Stichpunkt passt
///   oder ein Kind passt; passt ein Abschnittstitel, bleibt der ganze Abschnitt.
enum ModuleOutline {
    static let otherFilesSectionID = UUID(uuidString: "00000000-0000-0000-0000-0000000000FF")!
    static let otherFilesTitle = "Weitere Dateien"

    static func sections(for index: ModuleIndex, filter: String = "") -> [OutlineSection] {
        let documentsByID = Dictionary(index.documents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var used = Set<UUID>()
        var sections: [OutlineSection] = []

        for group in index.groups {
            let docs = group.documentIDs.compactMap { documentsByID[$0] }.filter { used.insert($0.id).inserted }
            guard !docs.isEmpty || group.isCustom == true else { continue }
            var built = section(id: group.id, number: group.number, title: group.title, documents: docs, kind: group.kind)
            built.isCustom = group.isCustom == true
            sections.append(built)
        }
        let rest = index.documents.filter { !used.contains($0.id) }
        if !rest.isEmpty {
            sections.append(section(id: otherFilesSectionID, number: nil, title: otherFilesTitle, documents: rest))
        }

        let query = normalize(filter)
        guard !query.isEmpty else { return sections }
        let keyPointText = keyPointLookup(index)
        return sections.compactMap { section in
            if normalize(section.title).contains(query) { return section }
            var filtered = section
            filtered.rows = section.rows.compactMap { prune($0, query: query, keyPointText: keyPointText) }
            return filtered.rows.isEmpty ? nil : filtered
        }
    }

    /// Ergänzt die Zeilen um die Anzahl eigener Lesezeichen, Kommentare und Mitschriften (nur Anzeige).
    static func decorate(_ sections: [OutlineSection], index: ModuleIndex, annotations: ModuleAnnotations) -> [OutlineSection] {
        guard !annotations.documents.isEmpty else { return sections }
        let documents = Dictionary(index.documents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func decorated(_ row: OutlineRow) -> OutlineRow {
            var copy = row
            copy.children = row.children.map(decorated)
            guard let document = documents[row.documentID], let d = annotations.documents[document.relativePath] else { return copy }
            var pages = 0...max(0, document.pageCount - 1)
            if let id = row.topicID, let topic = document.topics.lazy.flatMap(\.flattened).first(where: { $0.id == id }) {
                pages = AnnotationLogic.range(of: topic)
            }
            let c = AnnotationLogic.counts(in: d, pages: pages)
            copy.bookmarkCount = c.bookmarks
            copy.commentCount = c.comments
            copy.handnoteCount = c.handnotes
            return copy
        }
        return sections.map { section in
            var copy = section
            copy.rows = section.rows.map(decorated)
            return copy
        }
    }

    /// Alle Zeilen (Tiefensuche), z. B. für Tastatur-Navigation.
    static func flatten(_ sections: [OutlineSection]) -> [OutlineRow] {
        func walk(_ rows: [OutlineRow]) -> [OutlineRow] { rows.flatMap { [$0] + walk($0.children) } }
        return sections.flatMap { walk($0.rows) }
    }

    /// Tiefstes Thema eines Dokuments, das `page` enthält. Bevorzugt `current`, solange es die Seite noch abdeckt
    /// (damit ein angeklicktes Oberthema nicht sofort von seinem ersten Unterthema verdrängt wird).
    static func topic(containing page: Int, in document: IndexedDocument, keeping current: UUID? = nil) -> Topic? {
        let all = document.topics.flatMap(\.flattened)
        if let current, let topic = all.first(where: { $0.id == current }), covers(topic, page: page, in: document) {
            return topic
        }
        return all.filter { covers($0, page: page, in: document) }
            .max { ($0.level, $0.pageIndex) < ($1.level, $1.pageIndex) }
    }

    static func covers(_ topic: Topic, page: Int, in document: IndexedDocument) -> Bool {
        let end = topic.endPageIndex ?? topic.pageIndex
        return page >= topic.pageIndex && page <= max(topic.pageIndex, end)
    }

    /// „3. Sensorik“ – ohne Nummer unverändert; beginnt der Titel schon mit der Nummer, wird sie nicht verdoppelt.
    static func numbered(_ title: String, number: Int?) -> String {
        guard let number else { return title }
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        for prefix in ["\(number).", "\(number) ", "\(number)-", "\(number)–"] where trimmed.hasPrefix(prefix) {
            return trimmed
        }
        return "\(number). \(trimmed)"
    }

    // MARK: Intern

    private static func section(id: UUID, number: Int?, title: String, documents: [IndexedDocument],
                                kind: DocumentKind? = nil) -> OutlineSection {
        let rows: [OutlineRow]
        if kind == nil, documents.count == 1, let only = documents.first, !only.topics.isEmpty {
            rows = only.topics.map { row(for: $0, documentID: only.id) }
        } else {
            rows = documents.map { document in
                OutlineRow(id: "doc-\(document.id.uuidString)", kind: .document, title: numberedRowTitle(of: document, sectionNumber: number),
                           documentID: document.id, pageIndex: nil, level: 0,
                           children: document.topics.map { row(for: $0, documentID: document.id) },
                           badge: badge(for: document), documentKind: document.kind)
            }
        }
        return OutlineSection(id: id, number: number, title: title, documentIDs: documents.map(\.id), rows: rows, kind: kind)
    }

    /// Vorlesungsunterlagen ohne nummerierten Abschnitt bekommen ihre erkannte Nummer vor den Titel.
    static func numberedRowTitle(of document: IndexedDocument, sectionNumber: Int?) -> String {
        let title = displayTitle(of: document)
        guard sectionNumber == nil, let number = document.sequenceNumber,
              document.kind == .lecture || document.kind == .script else { return title }
        return numbered(title, number: number)
    }

    /// „Ü 3“, „Lösung 3“, „Klausur“ – nur für übungsartige Unterlagen.
    static func badge(for document: IndexedDocument) -> String? {
        switch document.kind {
        case .exercise?: return document.sequenceNumber.map { "Ü \($0)" } ?? "Übung"
        case .solution?: return document.sequenceNumber.map { "Lösung \($0)" } ?? "Lösung"
        case .exam?: return "Klausur"
        default: return nil
        }
    }

    /// Titel mit Art und Nummer für Stellen ohne Marke („Übung 3: Wärmeleitung“).
    static func labeledTitle(of document: IndexedDocument) -> String {
        let title = displayTitle(of: document)
        switch document.kind {
        case .exercise?, .solution?:
            let noun = document.kind == .solution ? "Lösung" : "Übung"
            return document.sequenceNumber.map { "\(noun) \($0): \(title)" } ?? title
        case .lecture?:
            return document.sequenceNumber.map { "VL \($0): \(title)" } ?? title
        default:
            return title
        }
    }

    private static func row(for topic: Topic, documentID: UUID) -> OutlineRow {
        OutlineRow(id: "topic-\(topic.id.uuidString)", kind: .topic(topic.id), title: topic.title,
                   documentID: documentID, pageIndex: topic.pageIndex, level: topic.level,
                   children: topic.subtopics.map { row(for: $0, documentID: documentID) })
    }

    /// Dokumenttitel, sonst Dateiname ohne Endung.
    static func displayTitle(of document: IndexedDocument) -> String {
        if let display = document.displayTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !display.isEmpty {
            return display
        }
        let trimmed = document.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return ((document.relativePath as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    private static func prune(_ row: OutlineRow, query: String, keyPointText: [UUID: String]) -> OutlineRow? {
        var copy = row
        copy.children = row.children.compactMap { prune($0, query: query, keyPointText: keyPointText) }
        let titleMatches = normalize(row.title).contains(query)
        let pointsMatch = row.topicID.flatMap { keyPointText[$0] }?.contains(query) ?? false
        if titleMatches || pointsMatch || !copy.children.isEmpty { return copy }
        return nil
    }

    private static func keyPointLookup(_ index: ModuleIndex) -> [UUID: String] {
        var result: [UUID: String] = [:]
        for topic in index.documents.flatMap({ $0.topics.flatMap(\.flattened) }) {
            result[topic.id] = normalize(topic.keyPoints.map(\.text).joined(separator: " "))
        }
        return result
    }

    static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "de_DE"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
