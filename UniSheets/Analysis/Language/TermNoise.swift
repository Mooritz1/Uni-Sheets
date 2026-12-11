import Foundation

/// Filter für „Pseudo-Begriffe“: Abbildungs-/Tabellenverweise („Abb. 1“), Beschriftungen („Beispiel:“,
/// „Hinweis“), Nummern und Füllwörter sollen weder als Schlüsselbegriff noch als Definition erscheinen.
/// Gegenstück in TypeScript: `windows/src/core/analysis/noise.ts` (beide Listen synchron halten).
enum TermNoise {
    private static let refWords = #"abb(?:ildung(?:en)?)?|bild(?:er)?|fig(?:ure|ures)?|tab(?:elle(?:n)?)?|table|gl(?:eichung(?:en)?)?|eq(?:uation)?|formel|folie|slide|seite|page|kap(?:itel)?|chapter|abschnitt|anhang|appendix|aufgabe|beispiel|bsp|listing|skizze|diagramm|quelle|source|übung|uebung|lösung|loesung|vl|vorlesung|teil|part|schritt|step|punkt|nr|no"#
    private static let refOnly = "^(?:" + refWords + #")\.?\s*[(\[]?\s*\d+(?:[.,\-–/]\d+)*[a-z]?\s*[)\]]?\.?$"#
    private static let refPrefix = #"^(?:abb(?:ildung)?|bild|fig(?:ure)?|tab(?:elle)?|table|listing|skizze)\.?\s*[(\[]?\s*\d"#

    /// Beschriftungs-Marken, die nur eine Rolle benennen, aber keinen Inhalt („Beispiel:“, „Hinweis:“).
    private static let labels: Set<String> = Set("""
        hinweis hinweise beispiel beispiele merke achtung wichtig quelle quellen fazit zusammenfassung inhalt inhalte gliederung agenda \
        übersicht überblick einleitung motivation ausblick lernziele lernziel ziele ziel fragen frage literatur anmerkung anmerkungen \
        bemerkung bemerkungen definition definitionen satz lemma beweis lösung lösungen antwort antworten aufgabe aufgaben übung übungen \
        vorteile nachteile eigenschaften voraussetzungen vorgehen schritte ergebnis ergebnisse anwendung anwendungen fortsetzung note notes \
        example examples source sources summary outline contents overview introduction question questions answer answers solution exercise \
        remark hint tip warning
        """.split(separator: " ").map(String.init))

    /// `true` bei Bildunterschriften wie „Abb. 1: Schaltplan …“ oder „Tabelle 2 – Werte …“ (keine Definition!).
    static func isCaptionLine(_ text: String) -> Bool {
        ICURegex.contains("(?i)" + refPrefix, in: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// `true`, wenn `term` kein sinnvoller Begriff ist (Verweis, Beschriftung, Nummer, Füllwort, Link).
    static func isNoiseTerm(_ term: String) -> Bool {
        let t = term.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n„“\"'»«(['"))
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t\n„“\"'»«:;,.)]"))
        guard !t.isEmpty else { return true }
        let letters = t.filter(\.isLetter).count
        if letters < 2 { return true }
        let visible = t.filter { !$0.isWhitespace }.count
        if Double(letters) < Double(visible) * 0.5 { return true } // überwiegend Ziffern/Symbole
        if ICURegex.contains("(?i)" + refOnly, in: t) || ICURegex.contains("(?i)" + refPrefix, in: t) { return true }
        if ICURegex.contains(#"(?i)(?:https?:|www\.|@)"#, in: t) { return true }
        let lower = t.lowercased()
        if labels.contains(lower) { return true }
        if ICURegex.contains(#"(?i)^(?:i{1,3}|iv|v|vi{1,3}|ix|x{1,3})$"#, in: t) { return true }
        let words = lower.split(whereSeparator: \.isWhitespace).map(String.init)
        if words.count == 1, StopWords.contains(lower) { return true }
        return words.allSatisfy { StopWords.contains($0) || labels.contains($0) }
    }
}
