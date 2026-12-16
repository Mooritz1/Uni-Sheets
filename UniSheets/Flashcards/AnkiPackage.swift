import Foundation
import SQLite3

/// Anki-Paket (.apkg) lesen: ZIP mit `collection.anki21`/`collection.anki2` (SQLite). Rein lokal.
/// Spiegel von `ankiNotesToCards`/`readApkg` in windows/src/core/cards/cardio.ts und windows/src/main/apkg.ts.
/// Medien (Bilder, Ton) werden nicht übernommen, Bilder erscheinen als Platzhalter „[Bild: Datei]“.
struct AnkiImport: Sendable {
    var cards: [ImportedCard] = []
    var withMedia = 0
    var skipped = 0
    var error: String?
}

enum AnkiPackage {
    /// Anki-Feld bereinigen: Bilder → „[Bild: Datei]“, Ton entfernen, HTML zu Text.
    static func cleanField(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"\[sound:[^\]]*\]"#, with: "", options: [.regularExpression, .caseInsensitive])
        if let re = try? NSRegularExpression(pattern: #"<img\b[^>]*\bsrc\s*=\s*["']?([^"' >]+)["']?[^>]*>"#, options: [.caseInsensitive]) {
            let ns = t as NSString
            var out = "", last = 0
            for m in re.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let file = ns.substring(with: m.range(at: 1))
                let name = (file.removingPercentEncoding ?? file).split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? file
                out += " [Bild: \(name)] "
                last = m.range.location + m.range.length
            }
            t = out + ns.substring(from: last)
        }
        var cleaned = CardIO.cleanHTML(t)
        cleaned = cleaned.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Notizen (Felder durch U+001F getrennt, Tags durch Leerzeichen) in Karten umwandeln.
    static func cards(from notes: [(flds: String, tags: String)]) -> AnkiImport {
        var result = AnkiImport()
        for n in notes {
            if n.flds.range(of: #"<img\b|\[sound:"#, options: [.regularExpression, .caseInsensitive]) != nil { result.withMedia += 1 }
            let f = n.flds.components(separatedBy: "\u{1F}").map(cleanField)
            let tags = FlashStore.parseTags(n.tags)
            let front = f.first ?? "", back = f.count > 1 ? f[1] : ""
            if front.isEmpty { result.skipped += 1; continue }
            if front.range(of: #"\{\{c\d+::"#, options: .regularExpression) != nil {
                result.cards.append(ImportedCard(type: .cloze, front: front, back: "", extra: back.isEmpty ? nil : back, tags: tags, sourceText: nil))
            } else if !back.isEmpty {
                result.cards.append(ImportedCard(type: .basic, front: front, back: back, extra: nil, tags: tags, sourceText: nil))
            } else {
                result.skipped += 1
            }
        }
        return result
    }

    static func read(_ file: URL) -> AnkiImport {
        var failed = AnkiImport()
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("unisheets-apkg-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        do { try fm.createDirectory(at: tmp, withIntermediateDirectories: true) } catch {
            failed.error = "Temporärer Ordner nicht anlegbar."; return failed
        }
        guard let names = run("/usr/bin/unzip", ["-Z1", file.path]) else {
            failed.error = "Die Datei ist kein gültiges Anki-Paket."; return failed
        }
        let entries = names.split(separator: "\n").map(String.init)
        guard let entry = ["collection.anki21", "collection.anki2"].first(where: entries.contains) else {
            failed.error = entries.contains("collection.anki21b")
                ? "Dieses Paket nutzt das neue Anki-Format. In Anki beim Export „Support older Anki versions“ (ältere Versionen unterstützen) einschalten und erneut exportieren."
                : "Im Paket fehlt die Kartensammlung."
            return failed
        }
        guard run("/usr/bin/unzip", ["-o", "-q", file.path, entry, "-d", tmp.path]) != nil else {
            failed.error = "Das Paket lässt sich nicht entpacken."; return failed
        }
        var db: OpaquePointer?
        let dbPath = tmp.appendingPathComponent(entry).path
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            failed.error = "Sammlung nicht lesbar."; return failed
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "select flds, tags from notes order by id", -1, &stmt, nil) == SQLITE_OK else {
            failed.error = "Sammlung nicht lesbar: \(String(cString: sqlite3_errmsg(db)))"; return failed
        }
        defer { sqlite3_finalize(stmt) }
        var notes: [(flds: String, tags: String)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let flds = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
            let tags = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            notes.append((flds, tags))
        }
        return cards(from: notes)
    }

    /// Führt ein Programm aus; Ausgabe, oder nil bei Fehler.
    private static func run(_ tool: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(data: data, encoding: .utf8) ?? "" : nil
    }
}
