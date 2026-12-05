import Foundation
import NaturalLanguage

/// Ein Wort-Token mit normalisiertem Schlüssel für Statistiken.
struct WordToken: Sendable, Hashable {
    /// Wort wie im Text (für die Anzeige von Schlüsselbegriffen).
    var surface: String
    /// Normalisierter Begriff (Lemma bzw. Kleinschreibung) – Grundlage für TF-IDF/TextRank.
    var term: String
    /// Inhaltswort (Nomen, Eigenname, Adjektiv) und kein Stoppwort → Kandidat für Schlüsselbegriffe.
    var isCandidate: Bool
    /// Nomen bzw. Eigenname (für die Bildung von Mehrwort-Begriffen).
    var isNoun: Bool
}

/// Sprachverarbeitung über Apples `NaturalLanguage` (offline): Spracherkennung, Wortarten,
/// Lemmatisierung, Satzgrenzen.
struct TextProcessor: Sendable {
    /// Erkennt die dominante Sprache; Standard Deutsch.
    func dominantLanguage(of text: String) -> NLLanguage {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.german, .english]
        recognizer.processString(String(text.prefix(20_000)))
        return recognizer.dominantLanguage ?? .german
    }

    /// Zerlegt Text in Sätze.
    func sentences(in text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex).map {
            text[$0].trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
    }

    /// Tokenisiert viele Texteinheiten in einem Durchlauf (ein Tagger für alles ist deutlich
    /// schneller als ein Tagger pro Einheit). Ergebnis hat dieselbe Reihenfolge wie `units`.
    func tokenize(_ units: [String], language: NLLanguage) -> [[WordToken]] {
        guard !units.isEmpty else { return [] }
        let separator = "\n\n"
        let joined = units.joined(separator: separator)
        // Startoffsets (in UTF-16) jeder Einheit, um Tokens zurückzuordnen.
        var starts: [Int] = []
        var offset = 0
        for unit in units {
            starts.append(offset)
            offset += unit.utf16.count + separator.utf16.count
        }

        let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma])
        tagger.string = joined
        let fullRange = joined.startIndex..<joined.endIndex
        tagger.setLanguage(language, range: fullRange)
        let options: NLTagger.Options = [.omitWhitespace, .omitPunctuation, .omitOther]

        var lemmas: [Int: String] = [:]
        tagger.enumerateTags(in: fullRange, unit: .word, scheme: .lemma, options: options) { tag, range in
            if let tag { lemmas[range.lowerBound.utf16Offset(in: joined)] = tag.rawValue }
            return true
        }

        var result = Array(repeating: [WordToken](), count: units.count)
        var unitIndex = 0
        tagger.enumerateTags(in: fullRange, unit: .word, scheme: .lexicalClass, options: options) { tag, range in
            let position = range.lowerBound.utf16Offset(in: joined)
            while unitIndex + 1 < starts.count, starts[unitIndex + 1] <= position { unitIndex += 1 }
            let surface = String(joined[range])
            if let token = Self.makeToken(surface: surface, lemma: lemmas[position], tag: tag, language: language) {
                result[unitIndex].append(token)
            }
            return true
        }
        return result
    }

    static func makeToken(surface: String, lemma: String?, tag: NLTag?, language: NLLanguage) -> WordToken? {
        let cleaned = surface.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count >= 2, cleaned.contains(where: \.isLetter) else { return nil }
        let lower = cleaned.lowercased()
        var term = (lemma?.isEmpty == false ? lemma! : cleaned).lowercased()
        // Lemmatizer liefert für unbekannte Fachbegriffe gelegentlich Unsinn → bei starker Abweichung Wortform nutzen.
        if !lower.hasPrefix(String(term.prefix(3))) { term = lower }

        let isStop = StopWords.contains(lower) || StopWords.contains(term)
        let capitalized = cleaned.first?.isUppercase == true
        var isNoun = tag == .noun || tag == .personalName || tag == .placeName || tag == .organizationName
        // Deutsche Fachbegriffe kennt der Tagger nicht immer: Großschreibung ist ein starkes Nomen-Signal.
        if !isNoun, language == .german, capitalized, tag == nil || tag == .otherWord || tag == .adjective {
            isNoun = tag != .adjective
        }
        // Abkürzungen wie „PID“, „ADC“, „TCP“ sind fast immer Fachbegriffe.
        let isAcronym = cleaned.count >= 2 && cleaned.count <= 6 && cleaned.allSatisfy { $0.isUppercase || $0.isNumber }
            && cleaned.contains(where: \.isLetter)
        let isContent = isNoun || isAcronym || tag == .adjective
        let isCandidate = !isStop && isContent && cleaned.count >= 3 && !cleaned.allSatisfy(\.isNumber)
        return WordToken(surface: cleaned, term: term, isCandidate: isCandidate, isNoun: isNoun || isAcronym)
    }
}
