import Foundation

/// Position im Dokument (Seite, Zeile) – für die Zuordnung von Inhalt zu Überschriften.
struct TextPosition: Sendable, Hashable, Comparable {
    var page: Int
    var line: Int
    static func < (a: TextPosition, b: TextPosition) -> Bool { (a.page, a.line) < (b.page, b.line) }
}

/// Erkannte Überschrift.
struct DetectedHeading: Sendable, Hashable {
    var title: String
    /// 0 = Kapitel, 1 = Abschnitt, 2 = Unterabschnitt.
    var level: Int
    var position: TextPosition
    /// Organisatorische Überschrift („Agenda“, „Literatur“, „Vielen Dank“): beendet das vorige
    /// Thema, wird aber selbst nicht als Thema angezeigt.
    var isIgnored: Bool
}

/// Inhaltliche Einheit (Stichpunkt oder Satz) mit Herkunft.
struct ContentUnit: Sendable, Hashable {
    var text: String
    var position: TextPosition
}

/// Ergebnis der Strukturanalyse eines Dokuments.
struct StructuredDocument: Sendable {
    var title: String
    var headings: [DetectedHeading]
    var units: [ContentUnit]
    var bodyFontSize: Double
}

/// Erkennt Überschriften über die Schriftgrößen-Hierarchie, entfernt wiederkehrende
/// Kopf-/Fußzeilen und bildet aus dem Fließtext Inhaltseinheiten.
struct DocumentStructurer: Sendable {
    var processor = TextProcessor()

    func structure(_ document: ExtractedDocument, fileName: String) -> StructuredDocument {
        let boilerplate = Self.boilerplateKeys(in: document.pages)
        // Alle relevanten Zeilen mit Position.
        var lines: [(position: TextPosition, line: TextLine)] = []
        for page in document.pages {
            for (i, line) in page.lines.enumerated() {
                let text = line.trimmed
                guard !text.isEmpty, !Self.isPageArtifact(text), !boilerplate.contains(Self.boilerplateKey(text)) else { continue }
                var cleaned = line
                cleaned.text = text
                lines.append((TextPosition(page: page.index, line: i), cleaned))
            }
        }
        let body = Self.bodyFontSize(lines.map(\.line))
        let slides = document.looksLikeSlides

        // `consumed`: alle Zeilen, die zu Überschriften gehören (inkl. zusammengeführter Folgezeilen
        // und übersprungener Fortsetzungsfolien-Titel) – sie werden nicht zu Inhalt.
        var (headings, consumed) = slides
            ? slideHeadings(lines, pages: document.pages, body: body)
            : documentHeadings(lines, body: body)

        // Dokumenttitel: Metadaten → größte Überschrift der ersten Seite → Dateiname.
        var title = Self.usableMetadataTitle(document.metadataTitle)
        if let first = headings.first, first.position.page == 0 {
            let firstPageHeadings = headings.filter { $0.position.page == 0 }
            if title == nil { title = firstPageHeadings.first?.title }
            // Titelseite eines Foliensatzes bzw. der Dokumenttitel selbst ist kein Thema.
            if slides || (first.title == title && headings.count > 1) {
                headings.removeAll { $0.position.page == 0 && $0.position == first.position }
            }
        }
        let resolvedTitle = title ?? Self.titleFromFileName(fileName)

        consumed.formUnion(headings.map(\.position))
        let contentLines = lines.filter { !consumed.contains($0.position) }
        var units = buildUnits(contentLines, slides: slides)
        // Inhalt der Titelseite (Dozent, Datum, Semester) bei Foliensätzen verwerfen.
        if slides, document.pages.count > 2 { units.removeAll { $0.position.page == 0 } }
        return StructuredDocument(title: resolvedTitle, headings: headings, units: units, bodyFontSize: body)
    }

    // MARK: Überschriften – Foliensätze

    /// Pro Folie höchstens ein Titel (oberste, größte Kandidatenzeile in den ersten Zeilen).
    /// Trennfolien (fast nur Titel) werden zu Kapiteln (Ebene 0), normale Folien zu Ebene 1.
    /// Aufeinanderfolgende Folien mit gleichem Titel („… (Forts.)“) ergeben ein Thema.
    private func slideHeadings(_ lines: [(position: TextPosition, line: TextLine)], pages: [ExtractedPage],
                               body: Double) -> (headings: [DetectedHeading], consumed: Set<TextPosition>) {
        let byPage = Dictionary(grouping: lines, by: \.position.page)
        var consumed = Set<TextPosition>()
        var raw: [(heading: DetectedHeading, size: Double, isDivider: Bool)] = []
        for page in pages {
            guard let pageLines = byPage[page.index], !pageLines.isEmpty else { continue }
            let top = pageLines.prefix(4)
            let candidates = top.filter { Self.isHeadingCandidate($0.line, body: body, slides: true) }
            guard let best = candidates.max(by: { a, b in
                // Markierter Titel schlägt alles, sonst größte Schrift, bei Gleichstand die obere Zeile.
                (a.line.isMarkedTitle ? 1 : 0, a.line.fontSize, -a.position.line) < (b.line.isMarkedTitle ? 1 : 0, b.line.fontSize, -b.position.line)
            }) else { continue }
            var title = best.line.text
            consumed.insert(best.position)
            // Zweizeilige Titel zusammenführen.
            if let next = pageLines.first(where: { $0.position.line > best.position.line }),
               next.position.line == best.position.line + 1, abs(next.line.fontSize - best.line.fontSize) < 0.6,
               Self.isHeadingCandidate(next.line, body: body, slides: true),
               (title + " " + next.line.text).split(separator: " ").count <= 14 {
                title += " " + next.line.text
                consumed.insert(next.position)
            }
            let contentLines = pageLines.count - 1
            let isDivider = page.index > 0 && contentLines <= 2 && best.line.fontSize >= body * 1.3
                && !Self.isOrganisational(title)
            raw.append((DetectedHeading(title: Self.cleanHeading(title), level: 1, position: best.position,
                                        isIgnored: Self.isOrganisational(title)), best.line.fontSize, isDivider))
        }
        let hasDividers = raw.contains(where: \.isDivider)
        var result: [DetectedHeading] = []
        for entry in raw {
            var heading = entry.heading
            heading.level = hasDividers ? (entry.isDivider ? 0 : 1) : 0
            if let last = result.last, Self.continuationKey(last.title) == Self.continuationKey(heading.title) { continue }
            result.append(heading)
        }
        return (result, consumed)
    }

    // MARK: Überschriften – Fließtext-Dokumente

    private func documentHeadings(_ lines: [(position: TextPosition, line: TextLine)],
                                  body: Double) -> (headings: [DetectedHeading], consumed: Set<TextPosition>) {
        var consumed = Set<TextPosition>()
        var candidates: [(position: TextPosition, line: TextLine)] = []
        for (k, entry) in lines.enumerated() {
            guard Self.isHeadingCandidate(entry.line, body: body, slides: false) else { continue }
            // Fett gedruckte Zeilen in Körpergröße nur, wenn sie allein stehen (nächste Zeile ist kein Satzrest).
            if entry.line.fontSize < body * 1.12, !entry.line.isMarkedTitle, entry.line.outlineLevel == nil,
               Self.numberedDepth(entry.line.text) == nil {
                let next = k + 1 < lines.count ? lines[k + 1].line.text : ""
                if next.first?.isLowercase == true { continue }
            }
            candidates.append(entry)
        }
        // Mehrzeilige Überschriften zusammenführen.
        var merged: [(position: TextPosition, line: TextLine)] = []
        for entry in candidates {
            if var last = merged.last, last.position.page == entry.position.page,
               entry.position.line == last.position.line + 1, abs(last.line.fontSize - entry.line.fontSize) < 0.6,
               Self.numberedDepth(entry.line.text) == nil,
               (last.line.text + " " + entry.line.text).split(separator: " ").count <= 14 {
                last.line.text += " " + entry.line.text
                merged[merged.count - 1] = last
                consumed.insert(entry.position)
            } else {
                merged.append(entry)
            }
        }
        // Größen-Cluster → Ebenen (größte = 0).
        let sizes = merged.filter { $0.line.fontSize >= body * 1.12 }.map(\.line.fontSize).sorted(by: >)
        var clusters: [Double] = []
        for size in sizes where !clusters.contains(where: { abs($0 - size) < 0.75 }) { clusters.append(size) }
        let headings = merged.map { entry -> DetectedHeading in
            let level: Int
            if let outline = entry.line.outlineLevel {
                level = outline
            } else if let depth = Self.numberedDepth(entry.line.text) {
                level = depth - 1
            } else if let cluster = clusters.firstIndex(where: { abs($0 - entry.line.fontSize) < 0.75 }) {
                level = cluster
            } else {
                level = clusters.count  // fett in Körpergröße → unterste Ebene
            }
            return DetectedHeading(title: Self.cleanHeading(entry.line.text), level: min(2, max(0, level)),
                                   position: entry.position, isIgnored: Self.isOrganisational(entry.line.text))
        }
        return (headings, consumed)
    }

    // MARK: Inhaltseinheiten

    private func buildUnits(_ lines: [(position: TextPosition, line: TextLine)], slides: Bool) -> [ContentUnit] {
        var paragraphs: [ContentUnit] = []
        for entry in lines {
            let raw = entry.line.text
            let startsBullet = Self.bulletPrefix(in: raw) != nil
            let text = Self.stripBullet(raw)
            guard !text.isEmpty else { continue }
            if var last = paragraphs.last, last.position.page == entry.position.page, !startsBullet,
               Self.continues(previous: last.text, next: text, slides: slides) {
                if last.text.hasSuffix("-"), text.first?.isLowercase == true {
                    last.text = String(last.text.dropLast()) + text
                } else {
                    last.text += " " + text
                }
                paragraphs[paragraphs.count - 1] = last
            } else {
                paragraphs.append(ContentUnit(text: text, position: entry.position))
            }
        }
        // Lange Absätze in Sätze zerlegen.
        var units: [ContentUnit] = []
        for paragraph in paragraphs {
            let words = paragraph.text.split(separator: " ").count
            if words > 40 {
                for sentence in processor.sentences(in: paragraph.text) {
                    units.append(ContentUnit(text: sentence, position: paragraph.position))
                }
            } else {
                units.append(paragraph)
            }
        }
        return units.filter { Self.isMeaningful($0.text) && !TermNoise.isNoiseLine($0.text) }
    }

    /// Zeilenumbruch innerhalb eines Absatzes?
    static func continues(previous: String, next: String, slides: Bool) -> Bool {
        guard let lastChar = previous.last else { return false }
        if ".!?:;".contains(lastChar) { return false }
        if lastChar == "-" || lastChar == "," { return true }
        if next.first?.isLowercase == true { return true }
        // Bildunterschriften, Quellen und Fristen nicht mit dem Lernstoff daneben verschmelzen (sie fallen unten weg).
        if TermNoise.isNoiseLine(previous) || TermNoise.isNoiseLine(next) { return false }
        // In Fließtext-Dokumenten ist ein Zeilenende ohne Satzzeichen fast immer ein Umbruch
        // (deutsche Nomen beginnen groß, daher reicht Kleinschreibung als Signal nicht).
        return !slides && previous.split(separator: " ").count >= 6
    }

    // MARK: Heuristiken

    static func isHeadingCandidate(_ line: TextLine, body: Double, slides: Bool) -> Bool {
        let text = line.text
        let words = text.split(separator: " ").count
        guard (1...14).contains(words), (2...120).contains(text.count) else { return false }
        let letters = text.filter(\.isLetter).count
        guard letters >= 2, Double(letters) / Double(text.count) >= 0.5 else { return false }
        if let last = text.last, ",;".contains(last) { return false }
        let numbered = numberedDepth(text) != nil
        if !numbered, bulletPrefix(in: text) != nil { return false }
        if line.isMarkedTitle || line.outlineLevel != nil { return true }
        if text.hasSuffix("."), !numbered { return false }
        let ratio = line.fontSize / max(body, 1)
        if ratio >= 1.15 { return true }
        if numbered && words <= 12 && (line.isBold || ratio >= 1.04) { return true }
        if !slides && line.isBold && ratio >= 0.97 && words <= 8 && !text.hasSuffix(":") { return true }
        return false
    }

    /// Tiefe einer nummerierten Überschrift („2“ → 1, „2.3“ → 2, „2.3.1“ → 3).
    static func numberedDepth(_ text: String) -> Int? {
        guard let number = ICURegex.firstMatch(#"^(\d{1,2}(?:\.\d{1,2}){0,3})\.?\s+\p{Lu}"#, in: text)?[1] else { return nil }
        return number.split(separator: ".").count
    }

    /// Körperschriftgröße = häufigste Größe (nach Zeichen gewichtet).
    static func bodyFontSize(_ lines: [TextLine]) -> Double {
        var weights: [Double: Int] = [:]
        for line in lines { weights[(line.fontSize * 2).rounded() / 2, default: 0] += line.text.count }
        return weights.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }?.key ?? 12
    }

    /// Wiederkehrende Kopf-/Fußzeilen (Uni-Name, Dozent, „Folie 3“) über viele Seiten.
    static func boilerplateKeys(in pages: [ExtractedPage]) -> Set<String> {
        guard pages.count >= 4 else { return [] }
        var counts: [String: Int] = [:]
        for page in pages {
            for key in Set(page.lines.map { boilerplateKey($0.trimmed) }) where !key.isEmpty { counts[key, default: 0] += 1 }
        }
        let threshold = max(3, Int((Double(pages.count) * 0.3).rounded(.up)))
        return Set(counts.filter { $0.value >= threshold }.map(\.key))
    }

    static func boilerplateKey(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: #"\d+"#, with: "#", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Seitenzahlen, „Seite 3 von 20“, „3 / 20“, reine Zahlen.
    static func isPageArtifact(_ text: String) -> Bool {
        ICURegex.contains(#"(?i)^(seite|page|folie|slide)?\s*\d{1,4}(\s*(/|von|of)\s*\d{1,4})?$"#, in: text)
    }

    private static let bulletPattern = #"^\s*([•●○◦▪▫■□‣⁃∙·\-–—*➢➤►▶→✓✔]|\d{1,2}[).]|\(?[a-z]\))\s+"#

    static func bulletPrefix(in text: String) -> String? {
        guard let match = ICURegex.firstMatch(bulletPattern, in: text) else { return nil }
        // „1. Semester“-artige Zeilen sind keine Aufzählung, „1. Messung …“ schon – beides ok.
        return String(text[match.range])
    }

    static func stripBullet(_ text: String) -> String {
        var result = text
        if let match = ICURegex.firstMatch(bulletPattern, in: result) { result.removeSubrange(match.range) }
        return result.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    static func isMeaningful(_ text: String) -> Bool {
        let words = text.split(separator: " ").count
        guard words >= 3 || (words >= 1 && text.contains("=")) else { return false }
        let letters = text.filter(\.isLetter).count
        return letters >= 8 && Double(letters) / Double(max(1, text.count)) >= 0.35
    }

    static func cleanHeading(_ text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasSuffix(":") { t.removeLast() }
        return t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    /// Schlüssel zum Erkennen von Fortsetzungsfolien.
    static func continuationKey(_ title: String) -> String {
        title.lowercased()
            .replacingOccurrences(of: #"\((forts\.?|fortsetzung|cont\.?|continued|\d+\s*(/\s*\d+)?|[ivx]+)\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[\s\-–—:]+(teil\s*\d+|part\s*\d+|[ivx]+|\d+)$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static let organisational: [String] = [
        "agenda", "inhalt", "inhaltsverzeichnis", "gliederung", "überblick", "outline", "contents", "table of contents",
        "literatur", "literaturverzeichnis", "quellen", "quellenverzeichnis", "references", "bibliography",
        "vielen dank", "danke", "fragen", "questions", "thank you", "kontakt", "organisatorisches", "impressum",
    ]

    static func isOrganisational(_ title: String) -> Bool {
        let key = title.lowercased().trimmingCharacters(in: CharacterSet.letters.inverted)
        return organisational.contains { key == $0 || key.hasPrefix($0 + " ") && key.count <= $0.count + 25 }
    }

    static func usableMetadataTitle(_ title: String?) -> String? {
        guard let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), t.count >= 3 else { return nil }
        let lower = t.lowercased()
        let bad = ["microsoft", ".ppt", ".doc", ".pdf", "untitled", "unbenannt", "powerpoint", "folie 1", "präsentation", "slide 1"]
        if bad.contains(where: lower.contains) { return nil }
        return t
    }

    static func titleFromFileName(_ name: String) -> String {
        let base = (name as NSString).deletingPathExtension
        return base.replacingOccurrences(of: #"[_]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }
}
