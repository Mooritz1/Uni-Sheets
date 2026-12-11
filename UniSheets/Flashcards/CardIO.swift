import Foundation

struct ImportedCard: Equatable, Sendable {
    var type: FlashCardType
    var front: String
    var back: String
    var extra: String?
    var tags: [String]
    var sourceText: String?
}

struct AIParse: Sendable {
    var deckTitle: String?
    var cards: [ImportedCard] = []
    var skipped = 0
    var error: String?
}

/// Import/Export (Port von `cardio.ts`): Anki-Text, CSV, KI-JSON und der Prompt für Frontier-KIs.
enum CardIO {
    static let aiFormat = "unisheets-cards/1"

    // MARK: Anki-Textformat

    static func splitDelimited(_ line: String, sep: Character) -> [String] {
        var out: [String] = []
        var cur = ""
        var quoted = false
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if quoted {
                if ch == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { cur.append("\""); i += 1 } else { quoted = false }
                } else { cur.append(ch) }
            } else if ch == "\"" && cur.isEmpty {
                quoted = true
            } else if ch == sep {
                out.append(cur); cur = ""
            } else { cur.append(ch) }
            i += 1
        }
        out.append(cur)
        return out
    }

    private static func cleanHTML(_ s: String) -> String {
        var t = s
        t = t.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #"</(div|p)>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&amp;", with: "&")
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Liest Anki-Exporte „Notizen als Text“ sowie einfache CSV/TSV-Dateien: Spalte 1 = Vorderseite, 2 = Rückseite, 3 = Tags.
    static func parseDelimitedText(_ text: String) -> [ImportedCard] {
        var t = text
        if t.hasPrefix("\u{FEFF}") { t.removeFirst() }
        var sep: Character?
        var tagsCol = -1
        var body: [String] = []
        for raw in t.components(separatedBy: .newlines) {
            if raw.hasPrefix("#") {
                let low = raw.lowercased()
                if low.hasPrefix("#separator:") {
                    let v = String(raw.dropFirst("#separator:".count)).trimmingCharacters(in: .whitespaces)
                    switch v.lowercased() {
                    case "tab": sep = "\t"
                    case "semicolon": sep = ";"
                    case "comma": sep = ","
                    case "pipe": sep = "|"
                    case "space": sep = " "
                    default: sep = v.first
                    }
                }
                if low.hasPrefix("#tags column:"), let n = Int(low.dropFirst("#tags column:".count).trimmingCharacters(in: .whitespaces)) { tagsCol = n - 1 }
                continue
            }
            if !raw.trimmingCharacters(in: .whitespaces).isEmpty { body.append(raw) }
        }
        guard let first = body.first else { return [] }
        let separator: Character = sep ?? {
            if first.contains("\t") { return "\t" }
            let semis = first.filter { $0 == ";" }.count, commas = first.filter { $0 == "," }.count
            return (semis >= commas && semis > 0) ? ";" : ","
        }()
        var out: [ImportedCard] = []
        for line in body {
            let cols = splitDelimited(line, sep: separator).map(cleanHTML)
            let tc = tagsCol >= 0 ? tagsCol : (cols.count >= 3 ? 2 : -1)
            let tags = (tc >= 0 && tc < cols.count && !cols[tc].isEmpty) ? FlashStore.parseTags(cols[tc]) : []
            let front = cols.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let back = cols.count > 1 ? cols[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            if front.isEmpty { continue }
            if front.range(of: #"\{\{c\d+::"#, options: .regularExpression) != nil {
                out.append(ImportedCard(type: .cloze, front: front, back: "", extra: back.isEmpty ? nil : back, tags: tags, sourceText: nil))
            } else if !back.isEmpty {
                out.append(ImportedCard(type: .basic, front: front, back: back, extra: nil, tags: tags, sourceText: nil))
            }
        }
        return out
    }

    static func exportDelimitedText(_ s: FlashStore, deckID: String) -> String {
        let ids = Set(s.deckAndDescendants(deckID).map(\.id))
        var seen = Set<String>()
        var rows = ["#separator:tab", "#html:true", "#tags column:3"]
        func esc(_ x: String) -> String { x.replacingOccurrences(of: "\r\n", with: "<br>").replacingOccurrences(of: "\n", with: "<br>") }
        func quote(_ x: String) -> String {
            (x.contains("\t") || x.contains("\"")) ? "\"" + x.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : x
        }
        for c in s.cards where ids.contains(c.deckID) && seen.insert(c.noteID).inserted {
            let back = c.type == .cloze ? (c.back.isEmpty ? (c.extra ?? "") : c.back) : c.back
            rows.append([esc(c.front), esc(back), c.tags.joined(separator: " ")].map(quote).joined(separator: "\t"))
        }
        return rows.joined(separator: "\n") + "\n"
    }

    // MARK: KI-Import

    /// Liest die Antwort einer KI. Toleriert Markdown-Zäune, Text drumherum, Listen statt Objekt und gängige Schlüsselvarianten.
    static func parseAIResponse(_ text: String) -> AIParse {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let re = try? NSRegularExpression(pattern: #"```(?:json)?\s*([\s\S]*?)```"#, options: [.caseInsensitive]),
           let m = re.firstMatch(in: body, range: NSRange(location: 0, length: (body as NSString).length)) {
            body = (body as NSString).substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let start = body.firstIndex(where: { $0 == "[" || $0 == "{" }) else { return AIParse(error: "Kein JSON gefunden.") }
        guard let end = body.lastIndex(where: { $0 == "}" || $0 == "]" }), end >= start else {
            return AIParse(error: "Das JSON ist nicht lesbar (Klammern oder Anführungszeichen prüfen).")
        }
        let slice = String(body[start...end])
        guard let data = slice.data(using: .utf8), let root = try? JSONSerialization.jsonObject(with: data) else {
            return AIParse(error: "Das JSON ist nicht lesbar (Klammern oder Anführungszeichen prüfen).")
        }
        let dict = root as? [String: Any]
        let list: [Any] = (root as? [Any]) ?? (dict?["cards"] as? [Any]) ?? []
        func str(_ o: [String: Any], _ keys: [String]) -> String {
            for k in keys { if let v = o[k] as? String, !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return v.trimmingCharacters(in: .whitespacesAndNewlines) } }
            return ""
        }
        var result = AIParse()
        for item in list {
            guard let it = item as? [String: Any] else { result.skipped += 1; continue }
            let type = str(it, ["type"]).lowercased()
            let text = str(it, ["text", "cloze"])
            let front = str(it, ["front", "question", "frage", "q", "vorderseite"])
            let back = str(it, ["back", "answer", "antwort", "a", "rückseite"])
            var tags: [String] = []
            if let arr = it["tags"] as? [Any] { tags = arr.flatMap { FlashStore.parseTags("\($0)") } }
            else if let s = it["tags"] as? String { tags = FlashStore.parseTags(s) }
            let extra = str(it, ["extra", "hint", "hinweis"])
            let source = str(it, ["source", "quelle"])
            let isCloze = type == "cloze" || (text.isEmpty ? front : text).range(of: #"\{\{c\d+::"#, options: .regularExpression) != nil
            if isCloze {
                let t = text.isEmpty ? front : text
                if !Cloze.numbers(t).isEmpty {
                    result.cards.append(ImportedCard(type: .cloze, front: t, back: "", extra: extra.isEmpty ? (back.isEmpty ? nil : back) : extra,
                                                     tags: tags, sourceText: source.isEmpty ? nil : source))
                    continue
                }
            } else if !front.isEmpty && !back.isEmpty {
                result.cards.append(ImportedCard(type: type == "reversed" ? .reversed : .basic, front: front, back: back,
                                                 extra: extra.isEmpty ? nil : extra, tags: tags, sourceText: source.isEmpty ? nil : source))
                continue
            }
            result.skipped += 1
        }
        if let d = dict {
            let t = str(d, ["deck", "title"])
            result.deckTitle = t.isEmpty ? nil : t
        }
        if result.cards.isEmpty { result.error = "Keine gültigen Karten gefunden." }
        return result
    }

    /// Fertiger Prompt für eine Frontier-KI (ChatGPT, Claude, Gemini …) samt Aufgabe und exaktem Datenformat.
    static func buildAIPrompt(title: String, files: [String], count: Int, focus: String? = nil) -> String {
        let fileList = files.isEmpty ? "- (die Unterlagen, die du anhängst)" : files.map { "- \($0)" }.joined(separator: "\n")
        let focusLine = (focus?.isEmpty ?? true) ? "" : "SCHWERPUNKT: \(focus!)\n"
        return """
        Du bist ein erfahrener Dozent und erstellst Lernkarten für die Klausurvorbereitung (Spaced Repetition, wie Anki).

        THEMA: \(title)
        DATEIEN: Lies die angehängten Unterlagen vollständig. Hänge diese Dateien an:
        \(fileList)
        \(focusLine)
        AUFGABE: Erstelle etwa \(count) hochwertige Lernkarten ausschließlich aus dem Inhalt dieser Unterlagen.

        QUALITÄTSREGELN:
        - Jede Karte prüft genau EINEN klausurrelevanten Gedanken (Definition, Zusammenhang, Formel samt Bedeutung der Größen, Unterschied, Vorgehen, typische Fehler).
        - Fragen müssen ohne Folie verständlich sein; keine Verweise wie „siehe Abb. 3“, „Folie 12“ oder „im Skript“.
        - Keine Karten zu Organisatorischem, Titelseiten, Literaturlisten, Bildunterschriften oder Aufgabennummern.
        - Antworten kurz und präzise (1–3 Sätze oder Stichpunkte). Formeln in Klartext (z. B. U = R · I).
        - Nutze Lückentext-Karten (cloze) für Sätze mit einem zentralen Begriff, sonst Frage-Antwort-Karten (basic).
        - Schreibe auf Deutsch, Fachbegriffe wie in den Unterlagen.

        AUSGABEFORMAT: Antworte NUR mit einem JSON-Objekt (kein weiterer Text), exakt in diesem Format:
        {
          "format": "\(aiFormat)",
          "deck": "\(title)",
          "cards": [
            { "type": "basic", "front": "Frage", "back": "Antwort", "tags": ["Kapitel", "Thema"], "source": "Dateiname, Seite 4" },
            { "type": "cloze", "text": "Die {{c1::Lorentzkraft}} wirkt senkrecht zur {{c2::Bewegungsrichtung}}.", "extra": "optionaler Hinweis", "tags": ["Thema"], "source": "Dateiname, Seite 7" }
          ]
        }
        Erlaubte Werte für "type": "basic" (Vorder-/Rückseite), "reversed" (beide Richtungen), "cloze" (Lückentext mit {{c1::…}}, {{c2::…}}).
        """
    }
}

extension FlashStore {
    private static func norm(_ s: String) -> String {
        s.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Importiert Karten (Dubletten innerhalb des Stapels werden übersprungen).
    @discardableResult
    mutating func importCards(_ list: [ImportedCard], into deckID: String, origin: FlashOrigin, now: Int,
                              newID: () -> String = Flash.newID) -> (added: Int, duplicates: Int) {
        guard deck(deckID) != nil else { return (0, 0) }
        var seen = Set(cards.filter { $0.deckID == deckID }.map { Self.norm($0.front) })
        var added = 0, dup = 0
        for c in list {
            if seen.contains(Self.norm(c.front)) { dup += 1; continue }
            let made = addNote(NoteInput(deckID: deckID, type: c.type, front: c.front, back: c.back, extra: c.extra, tags: c.tags, origin: origin,
                                         source: c.sourceText.map { FlashSource(title: $0) }), now: now, newID: newID)
            if !made.isEmpty { seen.insert(Self.norm(c.front)); added += 1 }
        }
        return (added, dup)
    }
}

// MARK: Erinnerungen

struct FlashReminder: Equatable, Sendable {
    var deckID: String
    var title: String
    var due: Int
}

enum FlashReminders {
    /// Erinnerungen, die jetzt fällig sind: Uhrzeit des Stapels erreicht, heute noch nicht gesendet, Karten fällig.
    static func pending(_ s: FlashStore, now: Int, tzMin: Int) -> [FlashReminder] {
        let today = FlashScheduler.dayKey(now, tzMin: tzMin)
        let localMinutes = (((now / Flash.minute + tzMin) % 1440) + 1440) % 1440
        var out: [FlashReminder] = []
        for d in s.decks {
            let n = d.config.notify
            guard n.enabled, s.notified[d.id] != today, localMinutes >= n.hour * 60 + n.minute else { continue }
            let due = s.counts(d.id, now: now, tzMin: tzMin).due
            if due > 0 { out.append(FlashReminder(deckID: d.id, title: d.title, due: due)) }
        }
        return out
    }

    static func markNotified(_ s: inout FlashStore, deckIDs: [String], now: Int, tzMin: Int) {
        let key = FlashScheduler.dayKey(now, tzMin: tzMin)
        for id in deckIDs { s.notified[id] = key }
    }
}
