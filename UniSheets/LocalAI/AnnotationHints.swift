import Foundation

/// Markierungen, Kommentare, Lesezeichen und eigene Themen einer Datei als kurze Hinweise für die KI.
/// Spiegel: `windows/src/core/localai/annotation-hints.ts` (gleiche Texte, gleiche Schlüssel).
enum AnnotationHints {
    struct Hint: Sendable, Equatable {
        var page: Int
        /// Reihenfolge, wenn nicht alles in den Prompt passt: Kommentar, Lesezeichen, Markierung, Mitschrift, Thema, Stift.
        var rank: Int
        var line: String
        /// Erkennungsschlüssel „Seite:Kurz-Hash“ (nur Kommentar, Lesezeichen, Markierung; sie lösen eine Ergänzung aus).
        var key: String?
    }

    /// Steht im Prompt, sobald ein Abschnitt Hinweise hat.
    static let rule = "Der Nutzer hat Stellen markiert, kommentiert oder mit Lesezeichen versehen (siehe „Hinweise des Nutzers“). Sie sind ihm wichtig: nimm diese Stellen bevorzugt auf, beantworte Fragen aus Kommentaren anhand der Unterlagen und berücksichtige Korrekturen. Was die Unterlagen nicht hergeben, erfindest du nicht dazu; Farben haben keine feste Bedeutung."

    static func hints(_ a: DocAnnotations) -> [Hint] {
        var out: [Hint] = []
        func add(_ page: Int, _ rank: Int, _ label: String, _ text: String, max: Int, kind: String? = nil, quoted: Bool = false) {
            let t = oneLine(text)
            guard !t.isEmpty else { return }
            let short = t.count > max ? String(t.prefix(max)) + " …" : t
            out.append(Hint(page: page, rank: rank, line: "- \(label) (S. \(page + 1)): \(quoted ? "„\(short)“" : short)", key: kind.map { "\(page):\(shortHash("\($0)|\(t)"))" }))
        }
        for c in a.comments { add(c.pageIndex, 0, "Kommentar des Nutzers", c.text, max: 400, kind: "comment") }
        for b in a.bookmarks {
            let note = oneLine(b.note ?? "")
            add(b.pageIndex, 1, "Lesezeichen", note.isEmpty ? b.title : "\(oneLine(b.title)) – \(note)", max: 300, kind: "bookmark")
        }
        for m in a.marks where m.kind == .highlight { add(m.pageIndex, 2, "Markiert", m.text ?? "", max: 300, kind: "highlight", quoted: true) }
        for n in a.handnotes { if let page = n.pageIndex { add(page, 3, "Eigene Mitschrift", n.title, max: 120) } }
        for t in a.customTopics { add(t.pageIndex, 4, "Eigenes Thema", t.title, max: 120) }
        for (key, title) in a.topicTitles.sorted(by: { $0.key < $1.key }) {
            let parts = key.split(separator: "|", maxSplits: 1)
            if parts.count == 2, let page = Int(parts[0]) { add(page, 4, "Thema umbenannt", "„\(parts[1])“ heißt jetzt „\(oneLine(title))“", max: 200) }
        }
        for page in Set(a.marks.filter { $0.kind == .pen }.map(\.pageIndex)).sorted() {
            out.append(Hint(page: page, rank: 5, line: "- Mit Stift markiert (S. \(page + 1))", key: nil))
        }
        return out
    }

    static func keys(_ a: DocAnnotations) -> [String] { Array(Set(hints(a).compactMap(\.key))).sorted() }

    /// Schlüssel, die die vorhandene KI-Auswertung noch nicht kennt. Gelöschte Markierungen lösen nichts aus.
    static func newKeys(_ doc: IndexedDocument, _ a: DocAnnotations) -> [String] {
        let known = Set(doc.notes?.aiAnnotationKeys ?? [])
        return keys(a).filter { !known.contains($0) }
    }

    /// Hinweise als Liste, höchstens `limit` Zeichen. `near`: Seiten in der Nähe zuerst (Chat).
    static func text(_ hints: [Hint], pages: ClosedRange<Int>? = nil, near: Int? = nil, limit: Int = 700) -> String {
        func distance(_ h: Hint) -> Int { near.map { abs($0 - h.page) } ?? 0 }
        let order = hints.enumerated().filter { pages?.contains($0.element.page) ?? true }
            .sorted { (distance($0.element), $0.element.rank, $0.element.page, $0.offset) < (distance($1.element), $1.element.rank, $1.element.page, $1.offset) }
        var picked: [(offset: Int, element: Hint)] = [], chars = 0
        for h in order where chars + h.element.line.count <= limit {
            picked.append(h)
            chars += h.element.line.count + 1
        }
        return picked.sorted { ($0.element.page, $0.element.rank, $0.offset) < ($1.element.page, $1.element.rank, $1.offset) }
            .map(\.element.line).joined(separator: "\n")
    }

    /// Hängt jedem Abschnitt die Hinweise seiner Seiten an.
    static func attach(_ a: DocAnnotations, to batches: [AIBatch]) -> [AIBatch] {
        let all = hints(a)
        guard !all.isEmpty else { return batches }
        return batches.map { batch in
            var b = batch
            for i in b.sections.indices { b.sections[i].hints = text(all, pages: b.sections[i].firstPage...max(b.sections[i].firstPage, b.sections[i].lastPage)) }
            return b
        }
    }

    private static func oneLine(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// FNV-1a (32 Bit) über die UTF-8-Bytes: klein und auf beiden Plattformen gleich; muss nur Änderungen erkennen.
    static func shortHash(_ s: String) -> String {
        var h: UInt32 = 2_166_136_261
        for b in s.utf8 { h = (h ^ UInt32(b)) &* 16_777_619 }
        let hex = String(h, radix: 16)
        return String(repeating: "0", count: 8 - hex.count) + hex
    }
}
