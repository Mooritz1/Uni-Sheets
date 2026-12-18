import Foundation

struct FlashCounts: Equatable, Sendable {
    var new = 0
    var learning = 0
    var review = 0
    var total = 0
    var suspended = 0
    var due: Int { new + learning + review }
}

struct FlashQueue: Sendable {
    var learning: [FlashCard] = []
    var review: [FlashCard] = []
    var fresh: [FlashCard] = []
    var ahead: [FlashCard] = []
}

struct FlashUndo: Sendable {
    var before: FlashCard
    var logLength: Int
}

struct FlashRendered: Sendable {
    var question: [ClozeSegment]
    var answer: [ClozeSegment]
    var extra: String?
}

struct FlashDeckNode: Identifiable, Sendable {
    var deck: FlashDeck
    var children: [FlashDeckNode]
    var counts: FlashCounts
    var id: String { deck.id }
}

struct FlashStats: Sendable {
    var total = 0, fresh = 0, learning = 0, young = 0, mature = 0, suspended = 0, reviewsToday = 0
    var retention: Double?
    var streak = 0
    var dueForecast: [Int] = []
    var last30: [Int] = []
}

struct NoteInput: Sendable {
    var deckID: String
    var type: FlashCardType
    var front: String
    var back: String
    var extra: String?
    var tags: [String] = []
    var origin: FlashOrigin = .manual
    var genKey: String?
    var source: FlashSource?
}

extension FlashStore {
    func deck(_ id: String) -> FlashDeck? { decks.first { $0.id == id } }

    // MARK: Stapel

    @discardableResult
    mutating func createDeck(title: String, kind: FlashDeck.Kind = .set, parentID: String? = nil, moduleID: String? = nil,
                             now: Int, id: String = Flash.newID()) -> FlashDeck {
        let parent = parentID.flatMap { deck($0) }?.kind == .group ? parentID : nil
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let d = FlashDeck(id: id, title: trimmed.isEmpty ? "Neuer Stapel" : trimmed, parentID: parent, kind: kind,
                          createdAt: now, config: FlashConfig(), moduleID: moduleID)
        decks.append(d)
        return d
    }

    mutating func updateDeck(_ id: String, title: String? = nil, config: FlashConfig? = nil) {
        guard let i = decks.firstIndex(where: { $0.id == id }) else { return }
        if let title {
            let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { decks[i].title = t }
        }
        if let config { decks[i].config = config }
    }

    /// Stapel mit allen Unterstapeln (Eltern vor Kindern).
    func deckAndDescendants(_ id: String) -> [FlashDeck] {
        var out: [FlashDeck] = []
        func walk(_ i: String) {
            guard let d = deck(i), !out.contains(where: { $0.id == i }) else { return }
            out.append(d)
            for x in decks where x.parentID == i { walk(x.id) }
        }
        walk(id)
        return out
    }

    /// Verschiebt einen Stapel in eine Gruppe (nil = oberste Ebene). Zyklen und Nicht-Gruppen werden abgelehnt.
    @discardableResult
    mutating func moveDeck(_ id: String, to parentID: String?) -> Bool {
        if let p = parentID {
            guard let target = deck(p), target.kind == .group, !deckAndDescendants(id).contains(where: { $0.id == p }) else { return false }
        }
        guard let i = decks.firstIndex(where: { $0.id == id }) else { return false }
        decks[i].parentID = parentID
        return true
    }

    mutating func deleteDeck(_ id: String) {
        let gone = Set(deckAndDescendants(id).map(\.id))
        decks.removeAll { gone.contains($0.id) }
        cards.removeAll { gone.contains($0.deckID) }
        log.removeAll { gone.contains($0.deckID) }
    }

    func deckPath(_ id: String) -> String {
        var parts: [String] = []
        var cur = deck(id)
        var guardCount = 0
        while let d = cur, guardCount < 50 {
            parts.insert(d.title, at: 0)
            cur = d.parentID.flatMap { deck($0) }
            guardCount += 1
        }
        return parts.joined(separator: " › ")
    }

    // MARK: Notizen und Karten

    static func parseTags(_ s: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for part in s.split(whereSeparator: { " ,;\t\n".contains($0) }) {
            var t = String(part)
            if t.hasPrefix("#") { t.removeFirst() }
            t = t.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty, seen.insert(t).inserted { out.append(t) }
        }
        return out
    }

    private static func cardCount(_ type: FlashCardType, _ front: String) -> Int {
        switch type {
        case .reversed: 2
        case .cloze: max(1, Cloze.numbers(front).count)
        case .basic: 1
        }
    }

    /// Fügt eine Notiz hinzu (Basis: 1 Karte, Beidseitig: 2, Lückentext: je Lücke eine).
    @discardableResult
    mutating func addNote(_ n: NoteInput, now: Int, newID: () -> String = Flash.newID) -> [FlashCard] {
        guard let d = deck(n.deckID), d.kind == .set,
              !n.front.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              n.type == .cloze || !n.back.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let noteID = newID()
        let made = (0..<Self.cardCount(n.type, n.front)).map { i in
            FlashCard(id: newID(), noteID: noteID, ord: i, deckID: n.deckID, type: n.type, front: n.front, back: n.back,
                      extra: n.extra, tags: n.tags, origin: n.origin, genKey: n.genKey, source: n.source,
                      createdAt: now, ease: d.config.startEase)
        }
        cards.append(contentsOf: made)
        return made
    }

    /// Notiz bearbeiten: Texte/Tags aller Geschwisterkarten anpassen, Lücken ergänzen oder entfernen.
    mutating func updateNote(_ noteID: String, front: String? = nil, back: String? = nil, extra: String?? = nil,
                             tags: [String]? = nil, type: FlashCardType? = nil, now: Int, newID: () -> String = Flash.newID) {
        guard let base = cards.first(where: { $0.noteID == noteID }) else { return }
        let newType = type ?? base.type
        let newFront = front ?? base.front
        let newBack = back ?? base.back
        var newExtra = base.extra
        if let e = extra { newExtra = (e?.isEmpty ?? true) ? nil : e }
        let newTags = tags ?? base.tags
        let want = Self.cardCount(newType, newFront)
        let textChanged = front != nil || back != nil
        for i in cards.indices where cards[i].noteID == noteID {
            cards[i].front = newFront; cards[i].back = newBack; cards[i].extra = newExtra
            cards[i].tags = newTags; cards[i].type = newType
            if textChanged { cards[i].genKey = nil }
        }
        cards.removeAll { $0.noteID == noteID && $0.ord >= want }
        let have = cards.filter { $0.noteID == noteID }.count
        let ease = deck(base.deckID)?.config.startEase ?? 2.5
        if have < want {
            for i in have..<want {
                cards.append(FlashCard(id: newID(), noteID: noteID, ord: i, deckID: base.deckID, type: newType, front: newFront,
                                       back: newBack, extra: newExtra, tags: newTags, origin: base.origin, source: base.source,
                                       createdAt: now, ease: ease))
            }
        }
    }

    /// Löscht eine Notiz; erzeugte Karten werden gemerkt, damit sie bei der nächsten Synchronisation nicht zurückkommen.
    mutating func deleteNote(_ noteID: String) {
        let gone = cards.filter { $0.noteID == noteID }
        guard let first = gone.first else { return }
        let keys = gone.compactMap(\.genKey)
        if !keys.isEmpty, let i = decks.firstIndex(where: { $0.id == first.deckID }) {
            var s = decks[i].suppressed ?? []
            for k in keys where !s.contains(k) { s.append(k) }
            decks[i].suppressed = s
        }
        let ids = Set(gone.map(\.id))
        cards.removeAll { $0.noteID == noteID }
        log.removeAll { ids.contains($0.cardID) }
    }

    mutating func moveNote(_ noteID: String, to deckID: String) {
        guard deck(deckID)?.kind == .set else { return }
        for i in cards.indices where cards[i].noteID == noteID { cards[i].deckID = deckID }
    }

    private mutating func mapNote(_ noteID: String, _ f: (inout FlashCard) -> Void) {
        for i in cards.indices where cards[i].noteID == noteID { f(&cards[i]) }
    }
    mutating func setSuspended(_ noteID: String, _ value: Bool) { mapNote(noteID) { $0.suspended = value } }
    mutating func setFlag(_ noteID: String, _ value: Bool) { mapNote(noteID) { $0.flag = value } }
    mutating func bury(_ noteID: String, now: Int, tzMin: Int) {
        let until = FlashScheduler.dayStart(now, tzMin: tzMin) + Flash.day
        mapNote(noteID) { $0.buriedUntil = until }
    }

    /// „Vergessen“: Karte zurück auf neu.
    mutating func forget(_ cardID: String) {
        guard let i = cards.firstIndex(where: { $0.id == cardID }) else { return }
        cards[i].phase = .new; cards[i].due = 0; cards[i].interval = 0; cards[i].reps = 0
        cards[i].lapses = 0; cards[i].step = 0; cards[i].lastReview = nil; cards[i].suspended = false
    }

    // MARK: Rendern

    static func render(_ c: FlashCard) -> FlashRendered {
        func plain(_ t: String) -> [ClozeSegment] { [ClozeSegment(text: t, kind: .plain)] }
        switch c.type {
        case .cloze:
            return FlashRendered(question: Cloze.render(c.front, ord: c.ord, reveal: false),
                                 answer: Cloze.render(c.front, ord: c.ord, reveal: true),
                                 extra: c.back.isEmpty ? c.extra : c.back)
        case .reversed where c.ord == 1:
            return FlashRendered(question: plain(c.back), answer: plain(c.front), extra: c.extra)
        default:
            return FlashRendered(question: plain(c.front), answer: plain(c.back), extra: c.extra)
        }
    }

    static func plainFront(_ c: FlashCard) -> String { c.type == .cloze ? Cloze.strip(c.front) : c.front }

    // MARK: Lernen

    private func doneToday(_ deckID: String, now: Int, tzMin: Int) -> (new: Int, review: Int) {
        let from = FlashScheduler.dayStart(now, tzMin: tzMin)
        var nw = 0, rv = 0
        for l in log.reversed() {
            if l.at < from { break }
            guard l.deckID == deckID else { continue }
            if l.prevPhase == .new { nw += 1 } else if l.prevPhase == .review { rv += 1 }
        }
        return (nw, rv)
    }

    private static func isBuried(_ c: FlashCard, _ now: Int) -> Bool { (c.buriedUntil ?? 0) > now }

    /// Warteschlange für einen Stapel (inkl. Unterstapel) unter Tageslimits: Lernen → Wiederholen → Neu → Lernen (vorgezogen).
    func queue(_ deckID: String, now: Int, tzMin: Int) -> FlashQueue {
        var q = FlashQueue()
        for d in deckAndDescendants(deckID) {
            let mine = cards.filter { $0.deckID == d.id && !$0.suspended && !Self.isBuried($0, now) }
            let done = doneToday(d.id, now: now, tzMin: tzMin)
            let learn = mine.filter { $0.phase == .learning || $0.phase == .relearning }
            q.learning += learn.filter { $0.due <= now }
            q.ahead += learn.filter { $0.due > now && $0.due <= now + Flash.learnAheadMs }
            q.review += mine.filter { $0.phase == .review && $0.due <= now }.sorted { $0.due < $1.due }
                .prefix(max(0, d.config.reviewsPerDay - done.review))
            q.fresh += mine.filter { $0.phase == .new }
                .sorted { $0.createdAt != $1.createdAt ? $0.createdAt < $1.createdAt : $0.ord < $1.ord }
                .prefix(max(0, d.config.newPerDay - done.new))
        }
        q.learning.sort { $0.due < $1.due }
        q.ahead.sort { $0.due < $1.due }
        return q
    }

    func nextCard(_ deckID: String, now: Int, tzMin: Int) -> FlashCard? {
        let q = queue(deckID, now: now, tzMin: tzMin)
        return q.learning.first ?? q.review.first ?? q.fresh.first ?? q.ahead.first
    }

    func counts(_ deckID: String, now: Int, tzMin: Int) -> FlashCounts {
        let q = queue(deckID, now: now, tzMin: tzMin)
        let ids = Set(deckAndDescendants(deckID).map(\.id))
        let all = cards.filter { ids.contains($0.deckID) }
        return FlashCounts(new: q.fresh.count, learning: q.learning.count + q.ahead.count, review: q.review.count,
                           total: all.count, suspended: all.filter(\.suspended).count)
    }

    /// Antwort eintragen. Liefert einen Rückgängig-Schnappschuss.
    @discardableResult
    mutating func review(_ cardID: String, rating: Int, now: Int, tzMin: Int) -> FlashUndo? {
        guard let i = cards.firstIndex(where: { $0.id == cardID }), let d = deck(cards[i].deckID) else { return nil }
        let before = cards[i]
        let next = FlashScheduler.answer(before, rating: rating, now: now, cfg: d.config, tzMin: tzMin)
        cards[i] = next
        log.append(FlashLogEntry(cardID: cardID, deckID: before.deckID, at: now, rating: rating, prevPhase: before.phase, interval: next.interval))
        if log.count > Flash.maxLog { log.removeFirst(log.count - Flash.maxLog) }
        return FlashUndo(before: before, logLength: log.count)
    }

    mutating func undo(_ u: FlashUndo) {
        if let i = cards.firstIndex(where: { $0.id == u.before.id }) { cards[i] = u.before }
        if log.count >= u.logLength { log = Array(log.prefix(u.logLength - 1)) }
    }

    // MARK: Baum, Suche, Statistik

    func deckTree(now: Int, tzMin: Int) -> [FlashDeckNode] {
        func build(_ parent: String?) -> [FlashDeckNode] {
            decks.filter { $0.parentID == parent }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                .map { FlashDeckNode(deck: $0, children: build($0.id), counts: counts($0.id, now: now, tzMin: tzMin)) }
        }
        return build(nil)
    }

    /// Suche: Freitext sowie `deck:`, `tag:`, `is:new|due|learn|review|suspended|buried|flagged`, `type:`, `origin:`; `-` verneint.
    func search(_ query: String, now: Int, tzMin: Int, scopeDeckID: String? = nil) -> [FlashCard] {
        _ = tzMin
        let scope = scopeDeckID.map { Set(deckAndDescendants($0).map(\.id)) }
        let terms = Self.tokenize(query)
        func test(_ c: FlashCard, _ term: String) -> Bool {
            if let colon = term.firstIndex(of: ":"), term[term.startIndex..<colon].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }), colon != term.startIndex {
                let key = term[term.startIndex..<colon].lowercased()
                let v = term[term.index(after: colon)...].lowercased()
                switch key {
                case "deck": return deckPath(c.deckID).lowercased().contains(v)
                case "tag": return c.tags.contains { $0.lowercased().contains(v) }
                case "type": return c.type.rawValue == v || (v == "lücke" && c.type == .cloze)
                case "origin": return c.origin.rawValue == v
                case "is":
                    switch v {
                    case "new": return c.phase == .new
                    case "learn": return c.phase == .learning || c.phase == .relearning
                    case "review": return c.phase == .review
                    case "due": return c.phase != .new && c.due <= now
                    case "suspended": return c.suspended
                    case "buried": return Self.isBuried(c, now)
                    case "flagged": return c.flag
                    default: return false
                    }
                default: break
                }
            }
            let hay = "\(c.front) \(c.back) \(c.extra ?? "") \(c.tags.joined(separator: " "))".lowercased()
            return hay.contains(term.lowercased())
        }
        return cards.filter { c in
            if let scope, !scope.contains(c.deckID) { return false }
            return terms.allSatisfy { t in
                if t.hasPrefix("-") && t.count > 1 { return !test(c, String(t.dropFirst())) }
                return test(c, t)
            }
        }
    }

    /// Zerlegt eine Suche in Begriffe (Anführungszeichen halten Wörter zusammen und fallen weg).
    static func tokenize(_ q: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var quoted = false
        for ch in q {
            if ch == "\"" { quoted.toggle(); continue }
            if ch.isWhitespace && !quoted {
                if !cur.isEmpty { out.append(cur); cur = "" }
            } else { cur.append(ch) }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    func stats(deckID: String?, now: Int, tzMin: Int) -> FlashStats {
        let ids = deckID.map { Set(deckAndDescendants($0).map(\.id)) }
        let mine = cards.filter { ids?.contains($0.deckID) ?? true }
        let entries = log.filter { ids?.contains($0.deckID) ?? true }
        let from = FlashScheduler.dayStart(now, tzMin: tzMin)
        var perDay: [Int: Int] = [:]
        for l in entries {
            let d = Int((Double(from - FlashScheduler.dayStart(l.at, tzMin: tzMin)) / Double(Flash.day)).rounded())
            perDay[d, default: 0] += 1
        }
        let recent = entries.filter { $0.prevPhase == .review && $0.at >= from - 30 * Flash.day }
        var streak = 0
        var i = perDay[0] != nil ? 0 : 1
        while perDay[i] != nil { streak += 1; i += 1 }
        var s = FlashStats()
        s.total = mine.count
        s.fresh = mine.filter { $0.phase == .new }.count
        s.learning = mine.filter { $0.phase == .learning || $0.phase == .relearning }.count
        s.young = mine.filter { $0.phase == .review && $0.interval < 21 }.count
        s.mature = mine.filter { $0.phase == .review && $0.interval >= 21 }.count
        s.suspended = mine.filter(\.suspended).count
        s.reviewsToday = perDay[0] ?? 0
        s.retention = recent.isEmpty ? nil : Double(recent.filter { $0.rating > 1 }.count) / Double(recent.count)
        s.streak = streak
        s.dueForecast = (0..<14).map { k in
            mine.filter { $0.phase == .review && !$0.suspended && max(0, Flash.floorDiv($0.due - from, Flash.day)) == k }.count
        }
        s.last30 = (0..<30).map { perDay[29 - $0] ?? 0 }
        return s
    }
}

extension FlashStore {
    /// Quellenpfade der Karten nachziehen, wenn Dateien im Modul umbenannt oder verschoben wurden (alt → neu).
    /// Spiegel: `renameCardPaths` in `windows/src/core/cards/store.ts`.
    mutating func renamePaths(_ renames: [String: String], moduleID: String) {
        for i in cards.indices where cards[i].source?.moduleID?.lowercased() == moduleID.lowercased() {
            if let old = cards[i].source?.documentPath, let new = renames[old] { cards[i].source?.documentPath = new }
        }
    }
}
