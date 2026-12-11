import Foundation

/// Sammelt Formeln samt Bezeichnung („Ohmsches Gesetz: U = R · I“) und Erklärung der
/// Formelzeichen („mit U: Spannung in V“) aus den Rohzeilen eines Dokuments.
enum FormulaExtractor {
    struct Found: Sendable, Hashable {
        var expression: String
        var label: String?
        var symbols: [String]
        var position: TextPosition
    }

    static let relationCharacters: Set<Character> = ["=", "≈", "≤", "≥", "≠", "∝", "⇔", "≡", "≙"]
    static let mathCharacters: Set<Character> = Set("+-−*/^·×÷√∑∏∫∂∆Δπ±∞∈()[]_²³⁻¹⁰⁴⁵⁶⁷⁸⁹₀₁₂₃₄₅₆₇₈₉αβγδεηθλμνρστφχψωΩ")

    static func extract(from pages: [ExtractedPage], ignoring boilerplate: Set<String> = [], limit: Int = 80) -> [Found] {
        var result: [Found] = []
        var seen = Set<String>()
        for page in pages {
            let lines = page.lines.map(\.trimmed)
            for i in lines.indices {
                let text = lines[i]
                guard !text.isEmpty, !boilerplate.contains(DocumentStructurer.boilerplateKey(text)) else { continue }
                guard let found = split(text), isFormula(found.expression) else { continue }
                var expression = found.expression
                var label = found.label
                // Bezeichnung aus der vorigen Zeile („Leistung:“ / „Ohmsches Gesetz“).
                if label == nil, i > 0, let previous = labelCandidate(lines[i - 1]) { label = previous }
                // Formelzeichen-Erklärungen in den folgenden Zeilen bzw. hinter „mit“ in derselben Zeile.
                var symbols: [String] = []
                if let inline = ICURegex.firstMatch(#"(?i)[,;]?\s+(?:mit|wobei|where|with)\s+(.+)$"#, in: expression), let tail = inline[1] {
                    let parsed = symbolDescriptions(in: tail)
                    if !parsed.isEmpty {
                        symbols += parsed
                        expression = String(expression[..<inline.range.lowerBound]).trimmingCharacters(in: .whitespaces)
                    }
                }
                var j = i + 1
                while j < lines.count, symbols.count < 8 {
                    let parsed = symbolDescriptions(in: lines[j])
                    guard !parsed.isEmpty else { break }
                    symbols += parsed
                    j += 1
                }
                let key = normalizedKey(expression)
                guard key.count >= 3, seen.insert(key).inserted else { continue }
                result.append(Found(expression: clean(expression), label: label, symbols: symbols,
                                    position: TextPosition(page: page.index, line: i)))
                if result.count >= limit { return result }
            }
        }
        return result
    }

    /// Trennt „Bezeichnung: Formel“ in Bezeichnung und Formel.
    static func split(_ text: String) -> (expression: String, label: String?)? {
        guard text.contains(where: { relationCharacters.contains($0) }) else { return nil }
        if let colon = text.firstIndex(of: ":") {
            let head = text[..<colon].trimmingCharacters(in: .whitespaces)
            let tail = text[text.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            let headWords = head.split(separator: " ")
            if !head.contains(where: { relationCharacters.contains($0) }), tail.contains(where: { relationCharacters.contains($0) }),
               head.filter(\.isLetter).count >= 4, (1...6).contains(headWords.count) {
                return (tail, head)
            }
        }
        return (text, nil)
    }

    /// Formel statt Fließtext? Kurze linke Seite, Relationszeichen, wenig Prosa.
    static func isFormula(_ text: String) -> Bool {
        guard (3...180).contains(text.count) else { return false }
        if ICURegex.contains(#"(?i)(https?://|www\.|@|\bseite\b|\bpage\b)"#, in: text) { return false }
        guard let relation = text.firstIndex(where: { relationCharacters.contains($0) }) else { return false }
        let left = text[..<relation].trimmingCharacters(in: .whitespaces)
        let right = text[text.index(after: relation)...].trimmingCharacters(in: .whitespaces)
        guard !left.isEmpty, !right.isEmpty, left.count <= 40 else { return false }
        guard left.contains(where: { $0.isLetter || $0.isNumber }), right.contains(where: { $0.isLetter || $0.isNumber }) else { return false }
        // Daten/Uhrzeiten/Aufzählungen wie „Note = 1,3“ sind okay, „Termin = 12.03.2024“ nicht.
        if ICURegex.contains(#"\d{1,2}\.\d{1,2}\.\d{2,4}"#, in: text) { return false }
        let longWords = text.split(whereSeparator: { !$0.isLetter }).filter { $0.count >= 4 }.count
        let mathCount = text.filter { mathCharacters.contains($0) || relationCharacters.contains($0) }.count
        if text.hasSuffix("."), longWords > 6 { return false }
        // Linke Seite ist ein Formelzeichen („U“, „P_el“, „η“, „F(x)“) oder kurz.
        let leftIsSymbol = left.count <= 12 && left.split(separator: " ").count <= 3
        if KeyPointClassifier.isFormula(text) { return leftIsSymbol || mathCount >= 3 }
        return leftIsSymbol && (longWords <= 3 || mathCount >= 2)
    }

    /// Bezeichnung in der Zeile vor einer Formel.
    static func labelCandidate(_ line: String) -> String? {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !text.contains(where: { relationCharacters.contains($0) }) else { return nil }
        let words = text.split(separator: " ").count
        guard (1...7).contains(words), text.filter(\.isLetter).count >= 4 else { return nil }
        if text.hasSuffix(".") || text.hasSuffix("?") || text.hasSuffix(",") { return nil }
        let cleaned = DocumentStructurer.stripBullet(text)
            .replacingOccurrences(of: #"[\s:]+$"#, with: "", options: .regularExpression)
        guard let first = cleaned.first, first.isUppercase || first.isNumber else { return nil }
        return cleaned
    }

    /// „U: Spannung [V]“, „R = Widerstand“, „mit I: Strom, t: Zeit“ → einzelne Erklärungen.
    static func symbolDescriptions(in line: String) -> [String] {
        var text = line.trimmingCharacters(in: .whitespaces)
        text = text.replacingOccurrences(of: #"(?i)^(mit|wobei|where|with|und|dabei ist|dabei sind)\s+"#, with: "", options: .regularExpression)
        let pieces = text.split(whereSeparator: { $0 == "," || $0 == ";" }).map { $0.trimmingCharacters(in: .whitespaces) }
        var result: [String] = []
        for piece in pieces where !piece.isEmpty {
            guard let match = ICURegex.firstMatch(
                #"^([\p{L}][\p{L}\d_'’ˆ^]{0,5}(?:\s?\([^)]{1,6}\))?)\s*(?::|=|…|\.{2,}|–|—|\s-\s|\.\.\.|\bist\b|\bsind\b|\bdie\b|\bder\b|\bdas\b)\s*(\p{L}[^=≈]{2,70})$"#,
                in: piece), let symbol = match[1], let meaning = match[2] else { return [] }
            // Formelzeichen sind kurz; die Bedeutung ist Text (keine weitere Formel).
            guard symbol.count <= 8, meaning.filter(\.isLetter).count >= 3 else { return [] }
            result.append("\(symbol): \(meaning.trimmingCharacters(in: .whitespaces))")
        }
        return result
    }

    static func normalizedKey(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace }
            .replacingOccurrences(of: "·", with: "*")
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "−", with: "-")
    }

    static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",;")))
    }
}

/// Zieht aus Definitionssätzen Begriff + Erklärung heraus („Unter X versteht man …“).
enum DefinitionExtractor {
    static func entry(from text: String) -> (term: String, explanation: String)? {
        if TermNoise.isCaptionLine(text) { return nil }
        // „Definition 2.1: Die Kapazität ist …“ → Präfix entfernen und den eigentlichen Satz auswerten.
        if let prefix = ICURegex.firstMatch(#"(?i)^(?:definition|def\.)\s*(?:\d+(?:\.\d+)*)?\s*[\-–.:]\s*(.{8,})$"#, in: text),
           let rest = prefix[1], let inner = entry(from: rest) {
            return (inner.term, text)
        }
        let patterns: [String] = [
            #"(?i)^(?:definition|def\.)\s*(?:\d+(?:\.\d+)*)?\s*\(([^)]{2,50})\)\s*[\-–.:]?\s*(.+)$"#,
            #"(?i)^(?:definition|def\.)\s*(?:\d+(?:\.\d+)*)?\s*[\-–.:]\s*([^:]{2,40}?)\s*[\-–:]\s+(.+)$"#,
            #"(?i)^unter\s+(?:einem|einer|einen|dem|der|den|die|das)?\s*(.{2,50}?)\s+(?:versteht|verstehen)\s+(?:man|wir)\s+(.+)$"#,
            #"(?i)^als\s+(.{2,50}?)\s+(?:bezeichnet|versteht|definiert)\s+man\s+(.+)$"#,
            #"(?i)^(.{2,60}?)\s+(?:wird|werden)\s+als\s+(.{2,50}?)\s+(?:bezeichnet|definiert)"#,
            #"(?i)^(?:ein|eine|der|die|das)?\s*([^,.:;]{2,50}?)\s+(?:ist|sind)\s+(?:definiert als\s+)?((?:ein|eine|einer|der|die|das|diejenige|derjenige|dasjenige|definiert)\b.+)$"#,
            #"(?i)^(?:an?|the)?\s*([^,.:;]{2,50}?)\s+(?:is|are)\s+(?:defined as|called|known as)?\s*(.+)$"#,
            #"^([\p{Lu}][^:–]{1,40}?)\s*(?::|\s–\s|\s-\s)\s*(\S.{14,})$"#,
        ]
        for (index, pattern) in patterns.enumerated() {
            guard let match = ICURegex.firstMatch(pattern, in: text), var term = match[1], let rest = match[2] else { continue }
            // „X wird als Y bezeichnet“ → Begriff ist Y, Erklärung ist der ganze Satz.
            if index == 4 { term = rest }
            term = term.replacingOccurrences(of: #"(?i)^(ein|eine|einen|einem|einer|der|die|das|den|dem|the|an?)\s+"#, with: "",
                                             options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: " „“\"'»«:,."))
            let words = term.split(separator: " ").count
            guard (1...6).contains(words), term.filter(\.isLetter).count >= 2, !TermNoise.isNoiseTerm(term) else { continue }
            guard let first = term.first else { continue }
            if first.isLowercase { term = term.prefix(1).uppercased() + term.dropFirst() }
            return (term, text)
        }
        return nil
    }
}
