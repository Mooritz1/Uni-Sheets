import Foundation

/// Reine Logik zu `ModuleAnnotations` (testbar, ohne UI). Spiegel von `windows/src/core/annotations.ts`.
enum AnnotationLogic {
    static func newID() -> String { UUID().uuidString.lowercased() }

    /// ISO-8601 mit Millisekunden und `Z` – wie `Date.toISOString()` auf Windows.
    static func nowISO() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }

    static func topicKey(pageIndex: Int, title: String) -> String { "\(pageIndex)|\(title)" }
    static func topicKey(_ topic: Topic) -> String { topicKey(pageIndex: topic.pageIndex, title: topic.title) }

    // MARK: Themen: Umbenennen, Ausblenden, Anlegen (nur Ansicht – der Analyse-Index bleibt unberührt)

    /// Index mit eigenen Titeln, ausgeblendeten und selbst angelegten Themen.
    static func apply(_ annotations: ModuleAnnotations, to index: ModuleIndex) -> ModuleIndex {
        ModuleLayoutLogic.apply(annotations.layout, to: applyTopics(annotations, to: index))
    }

    private static func applyTopics(_ annotations: ModuleAnnotations, to index: ModuleIndex) -> ModuleIndex {
        guard !annotations.documents.isEmpty else { return index }
        var result = index
        result.documents = index.documents.map { document in
            guard let d = annotations.documents[document.relativePath],
                  !d.topicTitles.isEmpty || !d.hiddenTopics.isEmpty || !d.customTopics.isEmpty else { return document }
            var copy = document
            var originalKeys: [UUID: String] = [:]
            for topic in document.topics.flatMap(\.flattened) { originalKeys[topic.id] = topicKey(topic) }
            var topics = applyToTopics(document.topics, d)
            var customIDs: [String: UUID] = [:]
            for c in d.customTopics { customIDs[c.id] = UUID(uuidString: c.id) ?? UUID() }
            for c in d.customTopics.sorted(by: { $0.pageIndex < $1.pageIndex }) {
                insertCustom(c, id: customIDs[c.id]!, into: &topics, document: document,
                             originalKeys: originalKeys, customIDs: customIDs)
            }
            let fixed = Set(d.customTopics.filter { $0.endPageIndex != nil }.compactMap { customIDs[$0.id] })
            fixEnds(&topics, fixed: fixed, custom: Set(customIDs.values), limit: max(0, document.pageCount - 1))
            copy.topics = topics
            return copy
        }
        return result
    }

    private static func applyToTopics(_ topics: [Topic], _ d: DocAnnotations) -> [Topic] {
        var out: [Topic] = []
        for var topic in topics {
            let key = topicKey(topic)
            let subs = applyToTopics(topic.subtopics, d)
            if d.hiddenTopics.contains(key) { out.append(contentsOf: subs); continue } // Kinder rücken nach
            if let own = d.topicTitles[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !own.isEmpty { topic.title = own }
            topic.subtopics = subs
            out.append(topic)
        }
        return out
    }

    private static func covers(_ topic: Topic, page: Int) -> Bool {
        page >= topic.pageIndex && page <= max(topic.pageIndex, topic.endPageIndex ?? topic.pageIndex)
    }

    private static func insertCustom(_ c: CustomTopic, id: UUID, into topics: inout [Topic], document: IndexedDocument,
                                     originalKeys: [UUID: String], customIDs: [String: UUID]) {
        let customSet = Set(customIDs.values)
        // Automatisch nur in erkannte Themen einordnen, nie in andere eigene Abschnitte.
        let all = topics.flatMap(\.flattened).filter { !customSet.contains($0.id) }
        var parentID: UUID?
        switch c.parent {
        case .key(let key):
            parentID = all.first { originalKeys[$0.id] == key }?.id ?? customIDs[key]
        case .auto:
            parentID = all.filter { $0.pageIndex < c.pageIndex && covers($0, page: c.pageIndex) }
                .max { ($0.level, $0.pageIndex) < ($1.level, $1.pageIndex) }?.id
        case .topLevel:
            parentID = nil
        }
        var level = 0
        if let parentID, let parent = topics.flatMap(\.flattened).first(where: { $0.id == parentID }) { level = parent.level + 1 }
        let node = Topic(id: id, title: c.title, level: level, documentID: document.id, pageIndex: c.pageIndex,
                         keyPoints: [], subtopics: [], endPageIndex: c.endPageIndex)
        func place(in list: inout [Topic]) {
            let at = list.firstIndex { $0.pageIndex > c.pageIndex } ?? list.count
            list.insert(node, at: at)
        }
        if let parentID, mutate(parentID, in: &topics, { place(in: &$0.subtopics) }) { return }
        place(in: &topics)
    }

    @discardableResult
    private static func mutate(_ id: UUID, in topics: inout [Topic], _ change: (inout Topic) -> Void) -> Bool {
        for i in topics.indices {
            if topics[i].id == id { change(&topics[i]); return true }
            if mutate(id, in: &topics[i].subtopics, change) { return true }
        }
        return false
    }

    /// Ende selbst angelegter Abschnitte ohne festes Ende: bis zum nächsten Geschwister bzw. zum Ende des Eltern-Themas/Dokuments.
    private static func fixEnds(_ list: inout [Topic], fixed: Set<UUID>, custom: Set<UUID>, limit: Int) {
        for i in list.indices {
            let next = i + 1 < list.count ? list[i + 1] : nil
            if custom.contains(list[i].id), !fixed.contains(list[i].id) {
                list[i].endPageIndex = max(list[i].pageIndex, next.map { $0.pageIndex - 1 } ?? limit)
            }
            fixEnds(&list[i].subtopics, fixed: fixed, custom: custom, limit: list[i].endPageIndex ?? limit)
        }
    }

    // MARK: Lesezeichen & Co.

    /// Seitenbereich eines Themas (inklusive).
    static func range(of topic: Topic) -> ClosedRange<Int> {
        topic.pageIndex...max(topic.pageIndex, topic.endPageIndex ?? topic.pageIndex)
    }

    struct Counts: Equatable, Sendable {
        var bookmarks = 0, marks = 0, comments = 0, handnotes = 0
        var isEmpty: Bool { bookmarks + marks + comments + handnotes == 0 }
    }

    static func counts(in d: DocAnnotations?, pages: ClosedRange<Int>) -> Counts {
        guard let d else { return Counts() }
        return Counts(bookmarks: d.bookmarks.filter { pages.contains($0.pageIndex) }.count,
                      marks: d.marks.filter { pages.contains($0.pageIndex) }.count,
                      comments: d.comments.filter { pages.contains($0.pageIndex) }.count,
                      handnotes: d.handnotes.filter { ($0.pageIndex.map { pages.contains($0) } ?? false) }.count)
    }

    enum CollectionKind: String, Sendable, CaseIterable {
        case bookmark, highlight, comment, handnote

        var label: String {
            switch self {
            case .bookmark: "Lesezeichen"
            case .highlight: "Markierungen"
            case .comment: "Kommentare"
            case .handnote: "Mitschriften"
            }
        }

        var systemImage: String {
            switch self {
            case .bookmark: "bookmark.fill"
            case .highlight: "highlighter"
            case .comment: "text.bubble"
            case .handnote: "paperclip"
            }
        }
    }

    struct CollectionItem: Identifiable, Hashable, Sendable {
        var kind: CollectionKind
        var id: String
        var documentPath: String
        var pageIndex: Int
        var title: String
        var detail: String?
        var color: MarkColor?
        var createdAt: String
        var key: String { "\(kind.rawValue)-\(id)" }
    }

    /// Alle Einträge des Moduls für den Lesezeichen-Tab, sortiert nach Dokument, Seite, Zeit.
    static func collect(_ ann: ModuleAnnotations, order: [String] = []) -> [CollectionItem] {
        var items: [CollectionItem] = []
        for (path, d) in ann.documents {
            for b in d.bookmarks {
                items.append(.init(kind: .bookmark, id: b.id, documentPath: path, pageIndex: b.pageIndex, title: b.title,
                                   detail: b.note, color: b.color, createdAt: b.createdAt))
            }
            for m in d.marks where m.kind == .highlight {
                let text = m.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                items.append(.init(kind: .highlight, id: m.id, documentPath: path, pageIndex: m.pageIndex,
                                   title: text.isEmpty ? "Markierte Stelle" : text, color: m.color, createdAt: m.createdAt))
            }
            for c in d.comments {
                let text = c.text.trimmingCharacters(in: .whitespacesAndNewlines)
                items.append(.init(kind: .comment, id: c.id, documentPath: path, pageIndex: c.pageIndex,
                                   title: text.isEmpty ? "Kommentar" : text, createdAt: c.createdAt))
            }
            for h in d.handnotes {
                items.append(.init(kind: .handnote, id: h.id, documentPath: path, pageIndex: h.pageIndex ?? 0,
                                   title: h.title, createdAt: h.createdAt))
            }
        }
        func rank(_ path: String) -> Int { order.firstIndex(of: path) ?? Int.max }
        return items.sorted {
            if rank($0.documentPath) != rank($1.documentPath) { return rank($0.documentPath) < rank($1.documentPath) }
            if $0.documentPath != $1.documentPath { return $0.documentPath < $1.documentPath }
            if $0.pageIndex != $1.pageIndex { return $0.pageIndex < $1.pageIndex }
            return $0.createdAt < $1.createdAt
        }
    }

    // MARK: Geometrie

    /// Rechtecke zeilenweise zusammenfassen (benachbarte Textstücke einer Zeile → ein Rechteck).
    static func mergeRects(_ rects: [NRect]) -> [NRect] {
        let sorted = rects.filter { $0.w > 0 && $0.h > 0 }.sorted { ($0.y, $0.x) < ($1.y, $1.x) }
        var out: [NRect] = []
        for r in sorted {
            if var last = out.last {
                let sameLine = abs(last.y + last.h / 2 - (r.y + r.h / 2)) < min(last.h, r.h) * 0.5
                if sameLine, r.x <= last.x + last.w + 0.012 {
                    let x2 = max(last.x + last.w, r.x + r.w)
                    let y1 = min(last.y, r.y), y2 = max(last.y + last.h, r.y + r.h)
                    last.x = min(last.x, r.x)
                    last.w = x2 - last.x
                    last.y = y1
                    last.h = y2 - y1
                    out[out.count - 1] = last
                    continue
                }
            }
            out.append(r)
        }
        return out
    }

    /// Trifft der Punkt (normiert) die Markierung? Toleranz in Seitenanteilen.
    static func hit(_ m: AnnotationMark, x: Double, y: Double, tolerance tol: Double = 0.012) -> Bool {
        if m.kind == .highlight {
            return m.rects?.contains { x >= $0.x - tol / 2 && x <= $0.x + $0.w + tol / 2 && y >= $0.y - tol / 2 && y <= $0.y + $0.h + tol / 2 } ?? false
        }
        let pts = m.points ?? []
        let t = tol + (m.width ?? 0.004) / 2
        for i in pts.indices {
            guard pts[i].count == 2 else { continue }
            let a = pts[i]
            let b = i + 1 < pts.count && pts[i + 1].count == 2 ? pts[i + 1] : a
            let dx = b[0] - a[0], dy = b[1] - a[1], len2 = dx * dx + dy * dy
            let u = len2 == 0 ? 0 : max(0, min(1, ((x - a[0]) * dx + (y - a[1]) * dy) / len2))
            if hypot(x - (a[0] + u * dx), y - (a[1] + u * dy)) <= t { return true }
        }
        return false
    }

    /// Linienzug ausdünnen (Abstand < eps wird übersprungen), erster und letzter Punkt bleiben.
    static func simplify(_ points: [[Double]], eps: Double = 0.0015) -> [[Double]] {
        guard points.count > 2 else { return points }
        var out = [points[0]]
        for i in 1..<(points.count - 1) {
            let last = out[out.count - 1]
            if hypot(points[i][0] - last[0], points[i][1] - last[1]) >= eps { out.append(points[i]) }
        }
        out.append(points[points.count - 1])
        return out
    }

    /// Dateityp einer Mitschrift aus der Endung (`nil` = nicht unterstützt).
    static func handnoteKind(for fileName: String) -> Handnote.Kind? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if ext == "pdf" { return .pdf }
        if ["png", "jpg", "jpeg", "heic", "tif", "tiff", "webp", "gif", "bmp"].contains(ext) { return .image }
        return nil
    }
}
