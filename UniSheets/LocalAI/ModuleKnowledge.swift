import Foundation

/// Modul-Wissen: die Kontext-Dateien im Datenordner (`Kontext/<Semester>/<Modul>/Modul.md`, nie im Repo und nie im Modulordner).
/// Format: Abschnitte zwischen `<!-- auto:NAME -->` und `<!-- /auto:NAME -->` erzeugt ein Werkzeug neu und bleiben hier unangetastet;
/// Abschnitte zwischen `<!-- keep:NAME -->` und `<!-- /keep:NAME -->` gehören Moritz und der KI (Kurzbeschreibung, Notizen).
/// Der Modul-Chat liest die Datei mit, der Nachtlauf verbessert die Kurzbeschreibung und ergänzt belegte Notizen,
/// „Merken“ im Chat legt eine Notiz ab. Spiegel: `windows/src/core/localai/knowledge.ts`.
enum ModuleKnowledge {
    static let folderName = "Kontext"
    static let statusUnchecked = "_Status: ungeprüft_"

    // MARK: Datei finden

    /// `Kontext/manifest.json` (Modul-ID → Pfad) oder, wenn nicht eingetragen, der Pfad aus der Bubble-Kette.
    static func locate(base: URL, moduleID: UUID, graph: BubbleGraph) -> URL {
        let folder = base.appending(path: folderName)
        if let data = try? Data(contentsOf: folder.appending(path: "manifest.json")),
           let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let entries = manifest["eintraege"] as? [[String: Any]],
           let entry = entries.first(where: { ($0["nodeID"] as? String)?.lowercased() == moduleID.uuidString.lowercased() }),
           let rel = entry["modul"] as? String, !rel.isEmpty, !rel.contains("..") {
            return folder.appending(path: rel)
        }
        var titles: [String] = []
        var id: UUID? = moduleID
        while let current = id, let node = graph[current] {
            if node.kind != .root && node.kind != .documents { titles.insert(safeName(node.title), at: 0) }
            id = node.parentID
        }
        return titles.reduce(folder) { $0.appending(path: $1) }.appending(path: "Modul.md")
    }

    static func safeName(_ s: String) -> String {
        s.precomposedStringWithCanonicalMapping.replacingOccurrences(of: #"[/:\\]"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    static func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    static func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n").utf8).write(to: url, options: .atomic)
    }

    // MARK: Lesen

    static func frontmatter(_ text: String) -> [String: String] {
        guard text.hasPrefix("---\n"), let end = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 4)..<text.endIndex) else { return [:] }
        var out: [String: String] = [:]
        for line in text[text.index(text.startIndex, offsetBy: 4)..<end.lowerBound].split(separator: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 { value = String(value.dropFirst().dropLast()) }
            out[key] = value
        }
        return out
    }

    /// Verwaltungsordner (Bescheinigungen, Bewerbung …): nur Dateinamen, Inhalte werden nicht übernommen.
    static func isLean(_ text: String) -> Bool {
        guard let inhalte = frontmatter(text)["inhalte"] else { return false }
        return !inhalte.lowercased().hasPrefix("vollständig")
    }

    static func keep(_ name: String, in text: String) -> String? {
        guard let open = text.range(of: "<!-- keep:\(name) -->"),
              let close = text.range(of: "<!-- /keep:\(name) -->", range: open.upperBound..<text.endIndex) else { return nil }
        return text[open.upperBound..<close.lowerBound].trimmingCharacters(in: .newlines)
    }

    /// Ersetzt den Inhalt eines keep-Blocks; fehlt er, kommt er als neuer Abschnitt ans Ende. Der Rest bleibt Zeichen für Zeichen gleich.
    static func replacingKeep(_ name: String, with body: String, in text: String, heading: String) -> String {
        let block = "<!-- keep:\(name) -->\n\(body.trimmingCharacters(in: .whitespacesAndNewlines))\n<!-- /keep:\(name) -->"
        guard let open = text.range(of: "<!-- keep:\(name) -->"),
              let close = text.range(of: "<!-- /keep:\(name) -->", range: open.upperBound..<text.endIndex) else {
            return text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n## \(heading)\n" + block + "\n"
        }
        return text.replacingCharacters(in: open.lowerBound..<close.upperBound, with: block)
    }

    /// Kurzbeschreibung darf die KI ersetzen, solange sie ein Entwurf ist oder von der KI stammt (nie Moritz' eigenen Text).
    static func summaryIsReplaceable(_ text: String) -> Bool {
        guard let body = keep("kurzbeschreibung", in: text) else { return true }
        return body.contains(statusUnchecked) || body.contains("Status: von KI geprüft") || body.isEmpty
    }

    /// Lesbare Fassung für den Prompt: ohne Kopfdaten, Kommentare und Hinweise an Modelle, gekürzt.
    static func digest(_ text: String, limit: Int = 6_000) -> String {
        var body = text
        if text.hasPrefix("---\n"), let end = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 4)..<text.endIndex) {
            body = String(text[end.upperBound...])
        }
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false).filter { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return !(t.hasPrefix("<!--") && t.hasSuffix("-->")) && !t.hasPrefix(">") && !t.hasPrefix("_Hier dürfen") && !t.hasPrefix("_Entwurf aus")
        }
        let joined = lines.joined(separator: "\n").replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.count > limit ? String(joined.prefix(limit)) + " …" : joined
    }

    // MARK: Schreiben

    /// Neue Datei für ein Modul, das noch keine hat (das Kontext-Werkzeug ergänzt später die auto-Abschnitte).
    static func skeleton(title: String, moduleID: UUID, date: String) -> String {
        """
        ---
        typ: "modul"
        titel: "\(title.replacingOccurrences(of: "\"", with: "'"))"
        modul_id: "\(moduleID.uuidString.lowercased())"
        erzeugt: "\(date)"
        inhalte: "vollständig"
        ---

        # \(title)

        > **Für lokale KI-Modelle:** Ändere nur Text zwischen `<!-- keep:… -->` und `<!-- /keep:… -->`.
        > Belege Ergänzungen mit Datei und Seite, rate nicht.

        ## Kurzbeschreibung
        <!-- keep:kurzbeschreibung -->
        \(statusUnchecked)
        <!-- /keep:kurzbeschreibung -->

        ## Notizen und Ergänzungen
        <!-- keep:notizen -->
        _Hier dürfen Moritz und lokale KI-Modelle Erkenntnisse ergänzen. Format je Eintrag: `- Aussage (Datei, S. n; Modell, Datum)`_
        <!-- /keep:notizen -->
        """
    }

    /// Vergleichsform einer Notiz (ohne Quelle in Klammern am Ende, ohne Satzzeichen).
    static func noteKey(_ s: String) -> String {
        let withoutSource = s.replacingOccurrences(of: #"\s*\([^()]*\)\s*$"#, with: "", options: .regularExpression)
        return withoutSource.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Hängt Notizen an den keep-Block „notizen“ an (Dubletten werden übersprungen). Liefert den neuen Text und die Anzahl.
    static func appendingNotes(_ entries: [String], to text: String) -> (text: String, added: Int) {
        let current = keep("notizen", in: text) ?? ""
        var known = Set(current.split(separator: "\n").map { noteKey(String($0)) }.filter { !$0.isEmpty })
        var lines = current.isEmpty ? [] : current.components(separatedBy: "\n")
        var added = 0
        for entry in entries {
            let line = entry.hasPrefix("- ") ? entry : "- " + entry
            let key = noteKey(line)
            guard key.count >= 12, !known.contains(key) else { continue }
            known.insert(key)
            lines.append(line)
            added += 1
        }
        guard added > 0 else { return (text, 0) }
        return (replacingKeep("notizen", with: lines.joined(separator: "\n"), in: text, heading: "Notizen und Ergänzungen"), added)
    }

    /// Eintrag im vereinbarten Format: `- Aussage (Datei, S. n; Modell, Datum)`.
    static func noteLine(_ statement: String, sources: [String], model: String, date: String) -> String {
        let clean = statement.replacingOccurrences(of: #"\s*\[\d+(?:[,;] ?\d+)*\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        let src = sources.isEmpty ? "" : sources.joined(separator: "; ") + "; "
        return "- \(clean) (\(src)\(model), \(date))"
    }

    static func today(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    // MARK: Nachtlauf: verbessern

    static let improveSchema = """
        {"type":"object","properties":{"kurzbeschreibung":{"type":"string"},"notizen":{"type":"array","items":{"type":"object","properties":{"aussage":{"type":"string"},"datei":{"type":"string"},"seite":{"type":"integer"}},"required":["aussage","datei"]}}},"required":["kurzbeschreibung","notizen"]}
        """

    /// Stoff für die Verbesserung: je Datei Überblick und Klausur-Schwerpunkte (Lernstoff zuerst), gekürzt.
    static func material(_ index: ModuleIndex, limit: Int = 14_000) -> String {
        let order: [DocumentKind] = [.lecture, .script, .exercise, .solution, .exam, .other]
        let docs = index.documents.filter { $0.kind != .organisational && $0.notes != nil }
            .sorted { (order.firstIndex(of: $0.resolvedKind) ?? 9, $0.relativePath) < (order.firstIndex(of: $1.resolvedKind) ?? 9, $1.relativePath) }
        var out = ""
        for doc in docs {
            guard let notes = doc.notes else { continue }
            let name = (doc.relativePath as NSString).lastPathComponent
            var block = "### \(name) (\(doc.pageCount) S.)\n\(notes.bestOverview)"
            if let focus = notes.aiExamFocus, !focus.isEmpty { block += "\nKlausur: " + focus.joined(separator: "; ") }
            let topics = doc.topics.prefix(8).map { "\($0.title) (S. \($0.pageIndex + 1))" }.joined(separator: ", ")
            if !topics.isEmpty { block += "\nThemen: \(topics)" }
            if out.count + block.count > limit { break }
            out += block + "\n\n"
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func improvePrompt(moduleTitle: String, knowledge: String, material: String, existingNotes: String, replaceSummary: Bool) -> String {
        """
        Modul: „\(moduleTitle)“. Du pflegst das Modul-Wissen, eine Zusammenfassung der Unterlagen für Lernende und andere KI-Modelle.

        Aufgaben:
        \(replaceSummary ? "- \"kurzbeschreibung\": 3 bis 6 Sätze: worum es im Modul geht, wie die Themen zusammenhängen, welche Methoden und Formeln zentral sind und worauf es in der Klausur ankommt." : "- \"kurzbeschreibung\": leer lassen (Moritz hat sie selbst geschrieben).")
        - "notizen": bis zu 6 neue, wichtige Erkenntnisse, die so noch nicht in den Notizen stehen: Zusammenhänge zwischen Dateien, typische Klausuraufgaben, häufige Fehler, zentrale Formeln mit Bedeutung. Je Erkenntnis 1 bis 2 Sätze, dazu "datei" (genauer Dateiname wie unten) und "seite" (falls bekannt).
        - Nur was aus den Unterlagen unten hervorgeht. Nichts Organisatorisches, keine Allgemeinplätze, keine Wiederholung der Notizen.

        Format: {"kurzbeschreibung":"…","notizen":[{"aussage":"…","datei":"VL3.pdf","seite":12}]}

        Bisheriges Modul-Wissen:
        \(knowledge.isEmpty ? "(noch keins)" : knowledge)

        Vorhandene Notizen:
        \(existingNotes.isEmpty ? "(keine)" : existingNotes)

        Unterlagen (Überblick je Datei):
        \(material)
        """
    }

    struct Improvement: Equatable, Sendable {
        var summary: String?
        var notes: [String]
    }

    /// Antwort prüfen: Datei muss zum Modul gehören, Seite im Bereich; daraus Einträge im vereinbarten Format.
    static func parseImprovement(_ text: String, index: ModuleIndex, model: String, date: String) -> Improvement {
        guard let j = LocalAIPrompts.extractJSON(text) as? [String: Any] else { return Improvement(summary: nil, notes: []) }
        let summary = LocalAIPrompts.tidy((j["kurzbeschreibung"] as? String) ?? "", max: 1_400)
        var notes: [String] = []
        for n in ((j["notizen"] as? [[String: Any]]) ?? []).prefix(6) {
            let statement = LocalAIPrompts.tidy((n["aussage"] as? String) ?? "", max: 400)
            let file = ((n["datei"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
            guard statement.count >= 20, !file.isEmpty,
                  let doc = index.documents.first(where: {
                      let name = ($0.relativePath as NSString).lastPathComponent
                      return name.caseInsensitiveCompare(file) == .orderedSame || $0.relativePath.caseInsensitiveCompare(file) == .orderedSame
                          || (name as NSString).deletingPathExtension.caseInsensitiveCompare(file) == .orderedSame
                  }) else { continue }
            let name = (doc.relativePath as NSString).lastPathComponent
            var source = name
            if let page = (n["seite"] as? Int) ?? (n["seite"] as? Double).map({ Int($0) }), page >= 1, page <= max(1, doc.pageCount) { source += ", S. \(page)" }
            notes.append(noteLine(statement, sources: [source], model: model, date: date))
        }
        return Improvement(summary: summary.count >= 80 ? summary : nil, notes: notes)
    }

    /// Wendet eine Verbesserung an: Kurzbeschreibung (nur wenn ersetzbar) mit Status-Zeile, neue Notizen ans Ende.
    static func applying(_ imp: Improvement, to text: String, model: String, date: String) -> String {
        var out = text
        if let summary = imp.summary, summaryIsReplaceable(out) {
            out = replacingKeep("kurzbeschreibung", with: "\(summary)\n\n_Status: von KI geprüft, \(model), \(date)_", in: out, heading: "Kurzbeschreibung")
        }
        return appendingNotes(imp.notes, to: out).text
    }
}
