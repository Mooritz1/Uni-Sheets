import Foundation

/// Text-Logik der Stichpunkt-Karte (rein, testbar).
enum KeyPointCardText {
    /// „S. 4“ bzw. „S. 4–7“ (1-basiert).
    static func pageRange(for topic: Topic) -> String {
        let start = topic.pageIndex + 1
        let end = max(topic.pageIndex, topic.endPageIndex ?? topic.pageIndex) + 1
        return end > start ? "S. \(start)–\(end)" : "S. \(start)"
    }

    /// „32 Seiten · Texterkennung“.
    static func documentMeta(_ document: IndexedDocument) -> String {
        var parts: [String] = []
        if document.pageCount > 0 {
            let unit = document.fileType == .pptx ? (document.pageCount == 1 ? "Folie" : "Folien")
                                                  : (document.pageCount == 1 ? "Seite" : "Seiten")
            parts.append("\(document.pageCount) \(unit)")
        }
        if document.usedOCR { parts.append("Texterkennung") }
        return parts.joined(separator: " · ")
    }

    /// Schlüsselbegriffe des Dokuments, die im Thema vorkommen (Reihenfolge = Relevanz im Dokument).
    /// Kommt keiner vor, bleibt die Liste leer – die Karte soll nichts Unpassendes zeigen.
    static func keywords(for topic: Topic, in document: IndexedDocument, limit: Int = 8) -> [String] {
        let haystack = ModuleOutline.normalize(
            ([topic.title] + topic.flattened.flatMap { [$0.title] + $0.keyPoints.map(\.text) }).joined(separator: " "))
        return Array(document.keywords.filter { haystack.contains(ModuleOutline.normalize($0)) }.prefix(limit))
    }

    /// Erster aussagekräftiger Stichpunkt (Definition > Kurzfassung > bester Stichpunkt).
    static func leadPoint(of topic: Topic) -> String? {
        let points = topic.keyPoints
        return (points.first { $0.kind == .definition }
                ?? points.first { $0.kind == .summary }
                ?? points.max { $0.score < $1.score })?.text
    }

    /// Bis zu `limit` Stichpunkte eines Unterthemas für die Vorschau (beste zuerst, dann Lesereihenfolge).
    static func previewPoints(of topic: Topic, limit: Int = 3) -> [KeyPoint] {
        let best = topic.keyPoints.filter { $0.kind != .summary }
            .sorted { $0.score > $1.score }
            .prefix(limit)
        let ids = Set(best.map(\.id))
        return topic.keyPoints.filter { ids.contains($0.id) }
    }
}
