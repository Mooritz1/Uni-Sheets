import Foundation

/// Vorschlag für eine automatisch erzeugte Karte (stabiler `genKey` über Neuanalysen hinweg).
struct CardSuggestion: Equatable, Sendable {
    var genKey: String
    var front: String
    var back: String
    var extra: String?
    var tags: [String]
    var source: FlashSource
}

/// Qualitätsfilter und Erzeugung (Port von `cardgen.ts`): nur Begriffe mit vollständiger Erklärung und benannte Formeln.
enum CardQuality {
    private static let stop: Set<String> = ["der", "die", "das", "ein", "eine", "wir", "man", "es", "hier", "dies", "dieser", "diese", "dieses", "und", "oder", "also", "dann", "wenn", "bei", "mit", "für", "von", "zu", "im", "in", "am", "an", "auf", "ist", "sind", "wird", "werden", "nicht", "sie", "er", "ich", "du", "ihr", "nur", "auch", "so", "wie", "was", "wo", "wer", "warum", "wozu"]

    private static let noise = try! NSRegularExpression(
        pattern: #"^(abb|abbildung|tab|tabelle|bild|fig|figure|folie|seite|s|kap|kapitel|aufgabe|beispiel|bsp|übung|quelle|gl|gleichung|formel|vorlesung|vl|skript|nr|nummer|anhang|lösung|teil|abschnitt|punkt|schritt|ziel|ziele|inhalt|agenda|gliederung|überblick|zusammenfassung|literatur|hinweis|hinweise|achtung|frage|fragen|fazit|motivation|einleitung|ausblick)\b\.?\s*[\d.:\-–)]*"#,
        options: [.caseInsensitive])
    private static let figureRef = try! NSRegularExpression(pattern: #"^(abb|tab|bild|fig|gl)\.?\s*\d"#, options: [.caseInsensitive])
    private static let leadingJunk = try! NSRegularExpression(pattern: #"^[\d\s.,;:()\[\]\-–]+"#)
    private static let numberedWord = try! NSRegularExpression(pattern: #"^\d+\s*\p{L}{4,}"#)
    private static let letter = try! NSRegularExpression(pattern: #"\p{L}"#)

    private static func has(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }
    private static func letters(_ s: String) -> Int {
        letter.numberOfMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length))
    }

    /// Ist der Begriff als Karten-Vorderseite sinnvoll? („Abb. 1“, „Aufgabe 3“, Satzfragmente usw. fallen raus.)
    static func isGoodTerm(_ term: String) -> Bool {
        var t = term.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = t.last, last == ":" || last == "：" { t.removeLast(); t = t.trimmingCharacters(in: .whitespaces) }
        let len = t.count
        if len < 3 || len > 60 { return false }
        let l = letters(t)
        if l < 3 || Double(l) < Double(len) * 0.55 { return false }
        if has(leadingJunk, t) && !has(numberedWord, t) { return false }
        if has(noise, t) {
            let ns = t as NSString
            let m = noise.firstMatch(in: t, range: NSRange(location: 0, length: ns.length))!
            let rest = ns.substring(from: m.range.location + m.range.length).trimmingCharacters(in: .whitespacesAndNewlines)
            if rest.count < 3 { return false }
        }
        if has(figureRef, t) { return false }
        let words = t.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if words.isEmpty || words.count > 7 { return false }
        func bare(_ w: String) -> String { String(w.lowercased().filter { $0.isLetter }) }
        if words.allSatisfy({ stop.contains(bare($0)) }) { return false }
        if stop.contains(words[0].lowercased()) && words.count > 4 { return false }
        if let last = t.last, ".!?".contains(last), words.count > 3 { return false }
        return true
    }

    static func isGoodExplanation(term: String, explanation: String) -> Bool {
        let e = explanation.trimmingCharacters(in: .whitespacesAndNewlines)
        if e.count < 20 || e.count > 360 { return false }
        if e.split(whereSeparator: { $0.isWhitespace }).count < 4 { return false }
        if Double(letters(e)) < Double(e.count) * 0.5 { return false }
        if e.lowercased() == term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() { return false }
        if has(figureRef, e) && !e.lowercased().hasPrefix("gl") { return false }
        return true
    }

    static func isGoodFormula(label: String?, expression: String) -> Bool {
        guard let label, isGoodTerm(label) else { return false }
        let x = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        return x.count >= 3 && x.count <= 90 && x.contains(where: { "=≈∝".contains($0) })
    }

    static func genKey(_ kind: String, _ s: String) -> String {
        let folded = s.lowercased().decomposedStringWithCompatibilityMapping
        let re = try! NSRegularExpression(pattern: #"[^\p{L}\p{N}]+"#)
        let replaced = re.stringByReplacingMatches(in: folded, range: NSRange(location: 0, length: (folded as NSString).length), withTemplate: " ")
        return "\(kind)|\(replaced.trimmingCharacters(in: .whitespaces))"
    }

    /// Karten-Vorschläge aus dem Lernzettel eines Moduls.
    static func suggestions(from guide: StudyGuide, moduleID: String) -> [CardSuggestion] {
        var out: [CardSuggestion] = []
        var seen = Set<String>()
        for item in guide.glossary {
            let d = item.definition
            guard isGoodTerm(d.term), isGoodExplanation(term: d.term, explanation: d.explanation) else { continue }
            let key = genKey("def", d.term)
            guard seen.insert(key).inserted else { continue }
            var front = d.term.trimmingCharacters(in: .whitespacesAndNewlines)
            while let last = front.last, last == ":" || last == "：" { front.removeLast() }
            out.append(CardSuggestion(genKey: key, front: front, back: d.explanation.trimmingCharacters(in: .whitespacesAndNewlines),
                                      extra: nil, tags: ["Begriff"],
                                      source: FlashSource(moduleID: moduleID, documentPath: item.document.relativePath, title: item.document.title, pageIndex: d.pageIndex)))
        }
        for item in guide.formulas {
            let f = item.formula
            guard isGoodFormula(label: f.label, expression: f.expression) else { continue }
            let key = genKey("f", f.expression)
            guard seen.insert(key).inserted else { continue }
            out.append(CardSuggestion(genKey: key, front: "Formel: \((f.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines))",
                                      back: f.expression.trimmingCharacters(in: .whitespacesAndNewlines),
                                      extra: f.symbols.isEmpty ? nil : f.symbols.joined(separator: "\n"), tags: ["Formel"],
                                      source: FlashSource(moduleID: moduleID, documentPath: item.document.relativePath, title: item.document.title, pageIndex: f.pageIndex)))
        }
        return out
    }
}

extension FlashStore {
    /// Modul-Stapel anlegen bzw. aktualisieren. Neue Vorschläge kommen dazu, vom Nutzer gelöschte nicht wieder,
    /// veraltete (nie gelernte) Karten verschwinden.
    @discardableResult
    mutating func syncModuleDeck(moduleID: String, title: String, parentID: String?, suggestions: [CardSuggestion], now: Int,
                                 newID: () -> String = Flash.newID) -> (deckID: String, added: Int, removed: Int) {
        let deckID: String
        if let existing = decks.first(where: { $0.moduleID == moduleID }) {
            deckID = existing.id
        } else {
            deckID = createDeck(title: title, parentID: parentID, moduleID: moduleID, now: now, id: newID()).id
        }
        let suppressedBefore = deck(deckID)?.suppressed ?? []
        let suppressed = Set(suppressedBefore)
        var have: [String: FlashCard] = [:]
        for c in cards where c.deckID == deckID { if let k = c.genKey { have[k] = c } }
        let wanted = Set(suggestions.map(\.genKey))
        var added = 0, removed = 0
        for sg in suggestions where !suppressed.contains(sg.genKey) {
            if let ex = have[sg.genKey] {
                if let i = cards.firstIndex(where: { $0.id == ex.id }), cards[i].origin == .generated {
                    cards[i].source = sg.source; cards[i].extra = sg.extra
                }
                continue
            }
            let made = addNote(NoteInput(deckID: deckID, type: .basic, front: sg.front, back: sg.back, extra: sg.extra, tags: sg.tags,
                                         origin: .generated, genKey: sg.genKey, source: sg.source), now: now, newID: newID)
            if !made.isEmpty { added += 1 }
        }
        for (key, c) in have where !wanted.contains(key) && c.reps == 0 && c.origin == .generated {
            deleteNote(c.noteID); removed += 1
        }
        // deleteNote merkt Schlüssel als „unterdrückt“; bei veralteten Karten ist das unerwünscht.
        if let i = decks.firstIndex(where: { $0.id == deckID }) { decks[i].suppressed = suppressedBefore.isEmpty ? nil : suppressedBefore }
        return (deckID, added, removed)
    }
}
