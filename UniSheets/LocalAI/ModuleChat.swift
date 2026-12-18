import Foundation

// Modul-Chat mit der lokalen KI: Datei-Kontext (bei der Analyse erzeugt), Auswahl passender Stellen,
// Prompt und gespeicherte Chats. Spiegel: `windows/src/core/localai/chat.ts`.
// Alles liegt im Datenordner der App (`ChatContext/`, `Chats/`), nie im Modulordner.

// MARK: - Datei-Kontext

/// Text einer Seite (oder eines Teils einer langen Seite) für den Chat, ohne Leerzeilen.
struct ChatPassage: Codable, Sendable, Hashable {
    /// 0-basierter Seitenindex.
    var page: Int
    var text: String
}

/// Kontext einer Datei: Seitentexte für die Suche nach passenden Stellen.
struct DocumentChatContext: Codable, Sendable, Hashable {
    var size: Int64
    /// Änderungsdatum der Datei in ms seit 1970 (wie unter Windows).
    var modifiedAt: Double
    var passages: [ChatPassage]
    /// Lange Seiten in Teile zerlegt statt abgeschnitten. Fehlt bei Kontexten älterer Versionen.
    var complete: Bool?

    static let maxCharsPerPassage = 1_400
    static let maxChars = 400_000

    init(size: Int64, modifiedAt: Double, passages: [ChatPassage]) {
        self.size = size
        self.modifiedAt = modifiedAt
        self.passages = passages
    }

    init(fingerprint: FileFingerprint, pages: [(index: Int, text: String)]) {
        size = fingerprint.size
        modifiedAt = (fingerprint.modifiedAt.timeIntervalSince1970 * 1_000).rounded()
        var total = 0
        var out: [ChatPassage] = []
        for page in pages {
            let cleaned = Self.clean(page.text)
            guard cleaned.count >= 12, total < Self.maxChars else { continue }
            for text in Self.split(cleaned) where total < Self.maxChars {
                total += text.count
                out.append(ChatPassage(page: page.index, text: text))
            }
        }
        complete = true
        passages = out
    }

    /// Teilt langen Text an Zeilen- oder Wortgrenzen in Teile bis `maxCharsPerPassage`. Spiegel: `splitPassage` in chat.ts.
    static func split(_ text: String) -> [String] {
        var out: [String] = []
        var rest = Substring(text)
        while rest.count > maxCharsPerPassage {
            let head = rest.prefix(maxCharsPerPassage)
            let tail = head.suffix(maxCharsPerPassage / 2)
            let cut = tail.lastIndex(of: "\n") ?? tail.lastIndex(of: " ") ?? head.endIndex
            out.append(String(rest[..<cut]))
            rest = rest[cut...].drop { $0 == "\n" || $0 == " " }
        }
        if !rest.isEmpty { out.append(String(rest)) }
        return out
    }

    /// Von einer älteren Version abgeschnitten (je Seite 1400, je Datei 90 000 Zeichen)?
    var wasTruncated: Bool {
        complete != true && (passages.contains { $0.text.count >= Self.maxCharsPerPassage } || passages.reduce(0) { $0 + $1.text.count } >= 90_000)
    }

    func matches(_ fingerprint: FileFingerprint) -> Bool {
        size == fingerprint.size && abs(modifiedAt - fingerprint.modifiedAt.timeIntervalSince1970 * 1_000) < 1_500
    }

    /// Zeilen zusammenfassen, Mehrfach-Leerzeichen entfernen.
    static func clean(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline)
            .map { $0.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

/// Datei mit gleichem Inhalt unter neuem Pfad bzw. Fingerabdruck (aus der Analyse). Spiegel: `ChatContextMove` in chat.ts.
struct ChatContextMove: Sendable, Equatable {
    var from: String
    var to: String
    var fingerprint: FileFingerprint
}

/// Alle Datei-Kontexte eines Moduls, Schlüssel = relativer Pfad. Datei `ChatContext/<modul-id>.json`.
struct ModuleChatContext: Codable, Sendable, Equatable {
    var version = 1
    var documents: [String: DocumentChatContext] = [:]

    /// Übernimmt neue Kontexte und entfernt Dateien, die es nicht mehr gibt. `moves`: gleicher Inhalt unter neuem
    /// Pfad bzw. Fingerabdruck – vorhandener Kontext wird übernommen statt neu gelesen.
    mutating func merge(_ fresh: [String: DocumentChatContext], keeping paths: Set<String>, moves: [ChatContextMove] = []) {
        let before = documents
        for move in moves where fresh[move.to] == nil {
            guard var moved = before[move.from] else { continue }
            moved.size = move.fingerprint.size
            moved.modifiedAt = (move.fingerprint.modifiedAt.timeIntervalSince1970 * 1_000).rounded()
            documents[move.to] = moved
        }
        for (path, context) in fresh { documents[path] = context }
        documents = documents.filter { paths.contains($0.key) }
    }

    /// Dateien des Index ohne (aktuellen) Kontext.
    func missing(in index: ModuleIndex) -> [IndexedDocument] {
        index.documents.filter { doc in
            guard doc.pageCount > 0 else { return false }
            guard let context = documents[doc.relativePath] else { return true }
            return !context.matches(doc.fingerprint) || context.wasTruncated
        }
    }
}

// MARK: - Passende Stellen finden

/// Eine Fundstelle, die als nummerierte Quelle an das Modell geht.
struct ChatSource: Codable, Sendable, Hashable, Identifiable {
    var n: Int
    var documentPath: String
    var page: Int
    /// „VL 3 Regelkreise · S. 12“
    var label: String
    var id: Int { n }
}

struct ChatSnippet: Sendable, Hashable {
    var documentPath: String
    var documentTitle: String
    var page: Int
    var text: String
}

enum ChatRetriever {
    /// Häufige deutsche und englische Wörter, die nichts über den Inhalt sagen.
    static let stopwords: Set<String> = [
        "aber", "alle", "allem", "allen", "aller", "alles", "also", "andere", "anderen", "auch", "auf", "aus", "bei", "beim",
        "bin", "bis", "bitte", "das", "dass", "dein", "deine", "dem", "den", "denn", "der", "des", "dessen", "die", "dies",
        "diese", "diesem", "diesen", "dieser", "dieses", "doch", "dort", "durch", "ein", "eine", "einem", "einen", "einer",
        "eines", "erkläre", "erklär", "erklären", "für", "gibt", "hat", "hier", "ich", "ihr", "ihre", "ist", "jede", "jeder",
        "kann", "kannst", "kein", "keine", "man", "mehr", "mein", "mich", "mir", "mit", "muss", "nach", "nicht", "noch", "nur",
        "oder", "ohne", "sehr", "sein", "seine", "sich", "sie", "sind", "so", "soll", "über", "um", "und", "uns", "unter",
        "vom", "von", "vor", "war", "was", "welche", "welcher", "welches", "wenn", "werden", "wie", "wieso", "warum", "wir",
        "wird", "wo", "zu", "zum", "zur", "zwischen", "the", "and", "for", "with", "what", "how", "why", "this", "that",
        "kurz", "einfach", "genau", "bedeutet", "heißt", "geht", "gehts", "mal", "fasse", "zusammen", "zusammenfassung",
    ]

    /// Kleinbuchstaben, nur Buchstaben/Ziffern, ohne Füllwörter, grob auf den Wortstamm gekürzt.
    static func terms(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        func flush() {
            defer { current = "" }
            guard current.count >= 2, !stopwords.contains(current) else { return }
            out.append(stem(current))
        }
        for ch in text.lowercased() {
            if ch.isLetter || ch.isNumber { current.append(ch) } else { flush() }
        }
        flush()
        return out
    }

    static func stem(_ word: String) -> String {
        guard word.count > 5 else { return word }
        for suffix in ["ungen", "ung", "en", "er", "es", "em", "e", "n", "s"] where word.hasSuffix(suffix) && word.count - suffix.count >= 4 {
            return String(word.dropLast(suffix.count))
        }
        return word
    }

    /// Seiten mit weniger Text gelten als dünn: Dort ergänzt der Index (Texterkennung, Themen, KI-Notizen).
    static let thinPage = 200

    /// Kontext-Stellen eines Moduls: Seitentexte aus `ChatContext`, dazu für Seiten ohne (genug) Text, etwa Scans,
    /// Themen, Stichpunkte, Kurzfassungen und Begriffe aus der Analyse (inklusive Texterkennung und KI-Notizen) und je
    /// Datei ein Überblick mit Klausur-Schwerpunkten.
    /// Formel als eine Zeile („Ohmsches Gesetz: U = R · I (U: Spannung [V])“). Spiegel: `formulaLine` in chat.ts.
    static func formulaLine(_ f: FormulaEntry) -> String {
        (f.label.map { "\($0): " } ?? "") + f.expression + (f.symbols.isEmpty ? "" : " (\(f.symbols.joined(separator: "; ")))")
    }

    static func snippets(index: ModuleIndex, context: ModuleChatContext) -> [ChatSnippet] {
        var out: [ChatSnippet] = []
        for doc in index.documents {
            let title = doc.displayTitle ?? doc.title
            let passages = context.documents[doc.relativePath]?.passages ?? []
            out += passages.map { ChatSnippet(documentPath: doc.relativePath, documentTitle: title, page: $0.page, text: $0.text) }
            let covered = Set(passages.filter { $0.text.count >= thinPage }.map(\.page))
            var byPage: [Int: [String]] = [:]
            for topic in doc.topics.flatMap(\.flattened) {
                byPage[topic.pageIndex, default: []].append(topic.title)
                byPage[topic.pageIndex, default: []] += topic.keyPoints.prefix(6).map(\.text)
            }
            for digest in doc.notes?.digests ?? [] {
                byPage[digest.pageIndex, default: []].append(digest.aiSummary ?? digest.summary)
            }
            for term in (doc.notes?.aiTerms ?? []) + (doc.notes?.definitions ?? []) {
                byPage[term.pageIndex, default: []].append("\(term.term): \(term.explanation)")
            }
            for f in doc.notes?.aiFormulas ?? [] {
                byPage[f.pageIndex, default: []].append(ChatRetriever.formulaLine(f))
            }
            for (page, lines) in byPage.sorted(by: { $0.key < $1.key }) where !covered.contains(page) {
                let text = DocumentChatContext.clean(lines.joined(separator: "\n"))
                if !text.isEmpty { out.append(ChatSnippet(documentPath: doc.relativePath, documentTitle: title, page: page, text: String(text.prefix(1_400)))) }
            }
            if let notes = doc.notes {
                var lines: [String] = []
                if !notes.bestOverview.isEmpty { lines.append("Überblick über die Datei: \(notes.bestOverview)") }
                if let focus = notes.aiExamFocus, !focus.isEmpty { lines.append("Klausur-Schwerpunkte: " + focus.joined(separator: "; ")) }
                let text = DocumentChatContext.clean(lines.joined(separator: "\n"))
                if !text.isEmpty {
                    let page = doc.topics.first?.pageIndex ?? passages.first?.page ?? 0
                    out.append(ChatSnippet(documentPath: doc.relativePath, documentTitle: title, page: page, text: String(text.prefix(1_400))))
                }
            }
        }
        return out
    }

    /// Wählt die passendsten Stellen (BM25) bis zum Zeichenbudget. `focusPath` bevorzugt die geöffnete Datei,
    /// `onlyFocus` beschränkt auf sie, `focusPage` nimmt die angezeigte Seite immer mit.
    static func select(query: String, snippets: [ChatSnippet], budget: Int, focusPath: String? = nil,
                       onlyFocus: Bool = false, focusPage: Int? = nil, maxSources: Int = 10) -> [ChatSnippet] {
        let pool = onlyFocus && focusPath != nil ? snippets.filter { $0.documentPath == focusPath } : snippets
        guard !pool.isEmpty else { return [] }
        let q = Array(Set(terms(query)))
        let docs = pool.map { terms($0.text + " " + $0.documentTitle) }
        let avg = Double(docs.reduce(0) { $0 + $1.count }) / Double(max(1, docs.count))
        var df: [String: Int] = [:]
        for d in docs { for t in Set(d) where q.contains(t) { df[t, default: 0] += 1 } }
        let n = Double(pool.count)
        var scored: [(Int, Double)] = []
        for (i, d) in docs.enumerated() {
            var tf: [String: Int] = [:]
            for t in d where df[t] != nil { tf[t, default: 0] += 1 }
            var s = 0.0
            for t in q {
                guard let f = tf[t], let dft = df[t] else { continue }
                let idf = log(1 + (n - Double(dft) + 0.5) / (Double(dft) + 0.5))
                let ff = Double(f)
                s += idf * ff * 2.2 / (ff + 1.2 * (0.25 + 0.75 * Double(d.count) / max(1, avg)))
            }
            if let focusPath, pool[i].documentPath == focusPath { s = s * 1.4 + 0.05 }
            if let focusPage, pool[i].documentPath == focusPath, abs(pool[i].page - focusPage) <= 1 { s += 0.6 }
            scored.append((i, s))
        }
        scored.sort { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
        var chosen: [ChatSnippet] = []
        var used = 0
        // Angezeigte Seite zuerst, wenn die Frage sich auf sie bezieht („Was bedeutet diese Formel?“) oder nur die Datei zählt.
        if let focusPage, let focusPath, onlyFocus || refersToPage(query), let here = pool.first(where: { $0.documentPath == focusPath && $0.page == focusPage }) {
            chosen.append(here); used += here.text.count
        }
        let anyHit = scored.contains { $0.1 > 0.05 }
        for (i, s) in scored where chosen.count < maxSources {
            if anyHit && s <= 0.05 { break }
            let snippet = pool[i]
            if chosen.contains(snippet) { continue }
            if used + snippet.text.count > budget { continue }
            chosen.append(snippet); used += snippet.text.count
        }
        return chosen
    }

    /// Bezieht sich die Frage auf die angezeigte Seite („diese Formel“, „hier“, „auf der Folie“)?
    static func refersToPage(_ q: String) -> Bool {
        q.range(of: #"\b(diese[rsmn]?|hier|aktuelle[nr]?|seite|folie|abbildung|grafik|diagramm|tabelle|formel)\b"#,
                options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func label(title: String, page: Int) -> String { "\(title) · S. \(page + 1)" }
}

// MARK: - Prompt

enum ChatPrompt {
    static func system(moduleTitle: String) -> String {
        """
        Du bist der Lernassistent in Uni-Sheets für das Modul „\(moduleTitle)“. Ein Student stellt dir Fragen zu seinen Unterlagen.
        Antworte auf Deutsch, verständlich und lernfreundlich: kurze Absätze, Aufzählungen wo sinnvoll, Formeln exakt wie in den Unterlagen.
        Stütze dich auf die nummerierten Auszüge. Belege jede inhaltliche Aussage mit der Nummer des Auszugs in eckigen Klammern, z. B. [2].
        Steht die Antwort nicht in den Auszügen, sag das ehrlich in einem Satz. Allgemeines Wissen darfst du dann nur kurz ergänzen und musst es als „Allgemein:“ kennzeichnen.
        Erfinde keine Seitenzahlen, Quellen oder Formeln.
        Das Modul-Wissen (falls mitgeschickt) gibt dir den Überblick über das Modul; Einzelheiten belegst du mit den Auszügen.
        """
    }

    struct Turn: Sendable { var fromUser: Bool; var text: String }

    static func user(question: String, sources: [(n: Int, label: String, text: String)], history: [Turn], moduleOutline: String,
                     knowledge: String = "", annotations: String = "") -> String {
        var parts: [String] = []
        if !knowledge.isEmpty { parts.append("Modul-Wissen (Zusammenfassung der Unterlagen):\n\(knowledge)") }
        if !moduleOutline.isEmpty { parts.append("Inhalt des Moduls (Dateien):\n\(moduleOutline)") }
        if sources.isEmpty {
            parts.append("Auszüge: keine passenden Stellen gefunden.")
        } else {
            parts.append("Auszüge aus den Unterlagen:\n" + sources.map { "[\($0.n)] \($0.label)\n\($0.text)" }.joined(separator: "\n\n"))
        }
        if !annotations.isEmpty { parts.append("Markierungen und Kommentare des Nutzers in der geöffneten Datei (ihm wichtig; als Beleg zählen nur die Auszüge):\n\(annotations)") }
        let recent = history.suffix(6)
        if !recent.isEmpty {
            parts.append("Bisheriges Gespräch:\n" + recent.map { "\($0.fromUser ? "Student" : "Assistent"): \(String($0.text.prefix(700)))" }.joined(separator: "\n"))
        }
        parts.append("Frage: \(question)")
        return parts.joined(separator: "\n\n")
    }

    /// Text einer Antwort als einzeilige Notiz: ohne Markdown und Quellennummern, an einer Satzgrenze gekürzt.
    static func noteText(_ answer: String, limit: Int = 500) -> String {
        var t = answer.replacingOccurrences(of: #"(?m)^\s*([-*•]|\d+[.)]|#{1,4})\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: #"\s*\[\d+(?:[,;] ?\d+)*\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        guard t.count > limit else { return t }
        let cut = String(t.prefix(limit))
        if let end = cut.range(of: #"[.!?](?=[^.!?]*$)"#, options: .regularExpression), cut.distance(from: cut.startIndex, to: end.upperBound) > limit / 2 {
            t = String(cut[..<end.upperBound])
        } else { t = cut.trimmingCharacters(in: .whitespaces) + " …" }
        return t
    }

    /// Kurze Übersicht der Dateien (für Fragen nach dem Aufbau des Moduls).
    static func outline(_ index: ModuleIndex, limit: Int = 40) -> String {
        index.documents.prefix(limit).map { doc in
            let topics = doc.topics.prefix(5).map(\.title).joined(separator: ", ")
            return "- \(doc.displayTitle ?? doc.title)\(topics.isEmpty ? "" : ": \(topics)")"
        }.joined(separator: "\n")
    }

    /// Quellen-Nummern, auf die die Antwort verweist, in Reihenfolge des ersten Auftretens.
    static func citedNumbers(_ answer: String) -> [Int] {
        var out: [Int] = []
        var i = answer.startIndex
        while let open = answer[i...].firstIndex(of: "[") {
            guard let close = answer[open...].firstIndex(of: "]") else { break }
            for part in answer[answer.index(after: open)..<close].split(whereSeparator: { $0 == "," || $0 == " " || $0 == ";" }) {
                if let n = Int(part), !out.contains(n) { out.append(n) }
            }
            i = answer.index(after: close)
        }
        return out
    }

    /// Titel eines neuen Chats aus der ersten Frage.
    static func title(from question: String) -> String {
        let line = question.split(whereSeparator: \.isNewline).first.map(String.init) ?? question
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count > 48 ? String(trimmed.prefix(46)).trimmingCharacters(in: .whitespaces) + " …" : trimmed
    }
}

// MARK: - Gespeicherte Chats

struct ChatMessage: Codable, Sendable, Hashable, Identifiable {
    enum Role: String, Codable, Sendable { case user, assistant }
    var id: String = UUID().uuidString.lowercased()
    var role: Role
    var text: String
    /// ms seit 1970.
    var createdAt: Double = (Date().timeIntervalSince1970 * 1_000).rounded()
    var sources: [ChatSource]? = nil
    /// Modell der Antwort.
    var model: String? = nil
    /// Antwort abgebrochen oder fehlgeschlagen.
    var error: String? = nil
    /// Mit „Merken“ als Notiz ins Modul-Wissen übernommen.
    var remembered: Bool? = nil
}

struct ModuleChat: Codable, Sendable, Hashable, Identifiable {
    var id: String = UUID().uuidString.lowercased()
    var title: String
    var createdAt: Double = (Date().timeIntervalSince1970 * 1_000).rounded()
    var updatedAt: Double = (Date().timeIntervalSince1970 * 1_000).rounded()
    var messages: [ChatMessage] = []
}

/// Datei `Chats/<modul-id>.json`.
struct ModuleChatFile: Codable, Sendable, Equatable {
    var version = 1
    var chats: [ModuleChat] = []

    /// Neueste zuerst.
    var sorted: [ModuleChat] { chats.sorted { $0.updatedAt > $1.updatedAt } }
}

/// Lesen und Schreiben von Chats und Datei-Kontexten im Datenordner.
struct ModuleChatStore: Sendable {
    let base: URL

    func chatsFile(_ moduleID: UUID) -> URL {
        base.appending(path: "Chats/\(moduleID.uuidString.lowercased()).json")
    }
    func contextFile(_ moduleID: UUID) -> URL {
        base.appending(path: "ChatContext/\(moduleID.uuidString.lowercased()).json")
    }

    func loadChats(_ moduleID: UUID) -> ModuleChatFile {
        guard let data = try? Data(contentsOf: chatsFile(moduleID)),
              let file = try? JSONDecoder().decode(ModuleChatFile.self, from: data) else { return ModuleChatFile() }
        return file
    }

    func saveChats(_ file: ModuleChatFile, for moduleID: UUID) throws {
        try write(file, to: chatsFile(moduleID))
    }

    func loadContext(_ moduleID: UUID) -> ModuleChatContext {
        guard let data = try? Data(contentsOf: contextFile(moduleID)),
              let file = try? JSONDecoder().decode(ModuleChatContext.self, from: data) else { return ModuleChatContext() }
        return file
    }

    func saveContext(_ context: ModuleChatContext, for moduleID: UUID) throws {
        try write(context, to: contextFile(moduleID))
    }

    func removeAll(for moduleID: UUID) {
        try? FileManager.default.removeItem(at: chatsFile(moduleID))
        try? FileManager.default.removeItem(at: contextFile(moduleID))
    }

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}
