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
        bemerkung bemerkungen satz lemma beweis lösung lösungen antwort antworten aufgabe aufgaben übung übungen \
        vorteile nachteile eigenschaften voraussetzungen vorgehen schritte ergebnis ergebnisse anwendung anwendungen fortsetzung note notes \
        example examples source sources summary outline contents overview introduction question questions answer answers solution exercise \
        remark hint tip warning
        """.split(separator: " ").map(String.init))

    /// `true` bei Bildunterschriften wie „Abb. 1: Schaltplan …“ oder „Tabelle 2 – Werte …“ (keine Definition!).
    static func isCaptionLine(_ text: String) -> Bool {
        ICURegex.contains("(?i)" + refPrefix, in: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // Bild-/Quellennachweise und Urheberhinweise („Quelle: …“, „© 2021 …“).
    private static let credit = #"(?i)^(?:(?:bild|foto|abbildungs|grafik)?(?:quellen?|nachweis)|foto|photo|image|picture|credits?|sources?)\s*:|^(?:abbildung|bild|foto|grafik)\s*(?:©|\(c\))|©|\(c\)\s*(?:19|20)\d\d|^\W*copyright\b|\bcopyright\s*(?:\(c\)|\d{4}|by\b)|alle rechte vorbehalten|all rights reserved"#
    /// Wörter, die ein Datum zu einem Termin machen. Historische Jahreszahlen im Lernstoff bleiben so unberührt.
    private static let organisational = #"(?i)\babgabe|abzugeben|einreich|frist(?:en)?\b|deadline|(?<!de)termin(?:e|en|s)?\b|anmeld|einschreib|sprechstunde|klausur|(?<!über)prüfung|pruefung|testat|hörsaal|hoersaal|vorlesungsbeginn|vorlesungsfrei|tutorium|exkursion|\buhr\b|\braum\s+[a-z]{0,2}\s?\d"#
    private static let months = ["jan", "feb", "mär", "apr", "mai", "jun", "jul", "aug", "sep", "okt", "nov", "dez"]

    /// Quellen-, Bild- oder Urheberzeile ohne Lernstoff.
    static func isCreditLine(_ text: String) -> Bool { ICURegex.contains(credit, in: text.trimmingCharacters(in: .whitespacesAndNewlines)) }

    /// Organisatorische Zeile, deren Termine alle vor `now` liegen („Abgabe bis 12.11.2025“). Künftige Termine bleiben.
    static func isPastDeadline(_ text: String, now: Date = Date()) -> Bool {
        guard ICURegex.contains(organisational, in: text) else { return false }
        let dates = dates(in: text)
        guard !dates.isEmpty else { return false }
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
        let today = c.year! * 10_000 + c.month! * 100 + c.day!
        return dates.allSatisfy { $0 < today }
    }

    /// Datumsangaben mit Jahr als JJJJMMTT.
    private static func dates(in text: String) -> [Int] {
        func value(_ year: Int?, _ month: Int?, _ day: Int?) -> Int? {
            guard let year, let month, let day, (1...12).contains(month), (1...31).contains(day) else { return nil }
            return (year < 100 ? year + 2_000 : year) * 10_000 + month * 100 + day
        }
        func int(_ m: RegexMatch, _ i: Int) -> Int? { m[i].flatMap { Int($0) } }
        return ICURegex.matches(#"\b(\d{1,2})\.\s?(\d{1,2})\.\s?(\d{4}|\d{2})\b"#, in: text).compactMap { value(int($0, 3), int($0, 2), int($0, 1)) }
            + ICURegex.matches(#"\b(\d{4})-(\d{2})-(\d{2})\b"#, in: text).compactMap { value(int($0, 1), int($0, 2), int($0, 3)) }
            + ICURegex.matches(#"(?i)\b(\d{1,2})\.\s?(jan(?:uar)?|feb(?:ruar)?|mär(?:z)?|maerz|apr(?:il)?|mai|jun(?:i)?|jul(?:i)?|aug(?:ust)?|sep(?:t(?:ember)?)?|okt(?:ober)?|nov(?:ember)?|dez(?:ember)?)\.?\s+(\d{4})\b"#, in: text).compactMap { m in
                let name = String((m[2] ?? "").lowercased().replacingOccurrences(of: "ae", with: "ä").prefix(3))
                return value(int(m, 3), months.firstIndex(of: name).map { $0 + 1 }, int(m, 1))
            }
    }

    /// „Abb. 3 zeigt den Verlauf …“ ist ein Satz mit Aussage, keine Bildunterschrift.
    private static let figureSentence = #"(?i)^\p{L}+\.?\s*[(\[]?\s*\d[\d.,\-–/]*[a-z]?[)\]]?\s+(?:zeigt|zeigen|stellt|veranschaulicht|verdeutlicht|beschreibt|illustriert|ist|sind|wird|werden|gibt|dargestellt|gezeigt|zu|und|shows?|illustrates)(?!\p{L})"#

    /// Zeile, die in Stichpunkten, Klausurhinweisen und Karten nichts zu suchen hat.
    static func isNoiseLine(_ text: String, now: Date = Date()) -> Bool {
        (isCaptionLine(text) && !ICURegex.contains(figureSentence, in: text.trimmingCharacters(in: .whitespaces))) || isCreditLine(text) || isPastDeadline(text, now: now)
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
