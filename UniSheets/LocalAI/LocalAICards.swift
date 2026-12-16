import Foundation

/// Lernkarten der lokalen KI in den Speicher übernehmen. Spiegel: `windows/src/core/localai/cards.ts`.
extension FlashStore {
    /// Modul-Stapel suchen oder anlegen (bei Semester/Ordner als Eltern in einer gleichnamigen Gruppe).
    mutating func ensureModuleDeck(moduleID: String, title: String, groupTitle: String?, now: Int) -> String {
        if let existing = decks.first(where: { $0.moduleID == moduleID }) { return existing.id }
        var parentID: String?
        if let groupTitle {
            if let grp = decks.first(where: { $0.kind == .group && $0.title == groupTitle && $0.parentID == nil }) {
                parentID = grp.id
            } else {
                parentID = createDeck(title: groupTitle, kind: .group, now: now).id
            }
        }
        return createDeck(title: title, parentID: parentID, moduleID: moduleID, now: now).id
    }

    /// Fügt KI-Karten hinzu (Herkunft „KI“, Quelle mit Seite). Gleiche Frage im Stapel oder von dir gelöschte → übersprungen.
    @discardableResult
    mutating func addAICards(_ cards: [LocalAIEngine.GeneratedCard], deckID: String, moduleID: String, now: Int,
                             newID: () -> String = Flash.newID) -> (added: Int, duplicates: Int) {
        let suppressed = Set(deck(deckID)?.suppressed ?? [])
        var known = Set(self.cards.filter { $0.deckID == deckID }.flatMap { [$0.genKey, CardQuality.genKey("ai", $0.front)].compactMap { $0 } })
        var added = 0, duplicates = 0
        for g in cards {
            let key = CardQuality.genKey("ai", g.card.front)
            guard !suppressed.contains(key), !known.contains(key) else { duplicates += 1; continue }
            let made = addNote(NoteInput(deckID: deckID, type: g.card.type, front: g.card.front, back: g.card.back, extra: g.card.extra,
                                         tags: g.card.tags.isEmpty ? ["KI"] : g.card.tags, origin: .ai, genKey: key,
                                         source: FlashSource(moduleID: moduleID, documentPath: g.documentPath, title: g.documentTitle, pageIndex: g.card.pageIndex)),
                               now: now, newID: newID)
            if !made.isEmpty { added += 1; known.insert(key) }
        }
        return (added, duplicates)
    }
}
