import Foundation

/// Nachprüfung der KI-Antworten gegen den Quelltext: Begriffe, Karten, Stichpunkte und Formeln, die offensichtlich nicht
/// aus den Seiten stammen, fallen weg. Bewusst großzügig (umformuliert ist erlaubt). Spiegel: `windows/src/core/localai/grounding.ts`.
/// shortcut: Aufrufe mit Seitenbildern und sehr kurze Texte werden nur auf Organisatorisches geprüft (Bildinhalt ist hier
/// nicht nachlesbar); bei Bedarf den erkannten Text der Bilder mitgeben.
struct AIGrounding {
    static let minSourceChars = 200

    private let words: Set<String>
    /// Ohne Leerzeichen, damit Trennungen und Bindestriche nicht stören. `nil`: nicht prüfbar.
    private let compact: String?
    private let formulaText: String

    init(_ batch: AIBatch) {
        let text = batch.sections.map { "\($0.title)\n\($0.text)\n\($0.hints)" }.joined(separator: "\n")
        let list = Self.words(text)
        words = Set(list)
        let joined = list.joined()
        compact = batch.imagePages.isEmpty && joined.count >= Self.minSourceChars ? joined : nil
        formulaText = Self.formulaKey(text)
    }

    static func words(_ s: String) -> [String] {
        s.precomposedStringWithCanonicalMapping.lowercased().replacingOccurrences(of: "ß", with: "ss")
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func formulaKey(_ s: String) -> String {
        // Groß/Klein zählt hier: „e = …“ belegt nicht „E = …“.
        String(s.precomposedStringWithCanonicalMapping.compactMap { c in
            c.isWhitespace || c == "_" ? nil : "·⋅×".contains(c) ? "*" : c == "−" ? "-" : c
        })
    }

    /// Wortstamm ohne Beugung: längere Wörter ohne die letzten zwei Zeichen.
    private static func stem(_ w: String) -> String { w.count > 5 ? String(w.prefix(w.count - 2)) : w }

    /// Kommt der Begriff (oder seine Abkürzung in Klammern) im Text vor?
    func hasTerm(_ term: String) -> Bool {
        guard let compact else { return true }
        let inner = ICURegex.firstMatch(#"\(([^)]+)\)"#, in: term)?[1] ?? ""
        let core = Self.words(term.replacingOccurrences(of: #"\([^)]*\)"#, with: " ", options: .regularExpression))
        if !core.isEmpty, compact.contains(core.joined()) || core.allSatisfy({ $0.count < 4 ? words.contains($0) : compact.contains(Self.stem($0)) }) { return true }
        let abbreviation = Self.words(inner)
        return !abbreviation.isEmpty && abbreviation.allSatisfy { words.contains($0) }
    }

    /// Mindestens ein Viertel der längeren Wörter steht (gebeugt) im Text; kurze Aussagen bleiben immer.
    func supports(_ text: String) -> Bool {
        guard let compact else { return true }
        let long = Set(Self.words(text).filter { $0.count >= 5 })
        return long.count < 4 || long.filter { compact.contains(Self.stem($0)) }.count * 4 >= long.count
    }

    /// Steht die Formel im Text oder wenigstens ihre linke Seite samt Gleichheitszeichen?
    func hasFormula(_ expression: String) -> Bool {
        guard compact != nil else { return true }
        let key = Self.formulaKey(expression)
        guard let relation = key.firstIndex(where: { "=≈≤≥≠∝<>".contains($0) }) else { return false }
        return formulaText.contains(key) || formulaText.contains(key[...relation])
    }

    func notes(_ r: LocalAIPrompts.NotesResult) -> LocalAIPrompts.NotesResult {
        var out = r
        out.keyPoints.removeAll { TermNoise.isNoiseLine($0.text) || !supports($0.text) }
        out.terms.removeAll { TermNoise.isNoiseTerm($0.term) || !hasTerm($0.term) }
        out.formulas.removeAll { !hasFormula($0.expression) }
        return out
    }

    func cards(_ list: [LocalAIPrompts.AICard]) -> [LocalAIPrompts.AICard] {
        // Kleine Modelle geraten in Schleifen und liefern dieselbe Karte mehrfach.
        var seen = Set<String>()
        return list.filter { !TermNoise.isNoiseLine($0.front) && !TermNoise.isNoiseLine($0.back) && supports($0.front + " " + $0.back)
            && seen.insert(CardQuality.genKey("ai", $0.front.replacingOccurrences(of: #"\{\{c\d+::"#, with: "", options: .regularExpression))).inserted }
    }
}
