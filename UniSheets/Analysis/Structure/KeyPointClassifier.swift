import Foundation

/// Ordnet Inhaltseinheiten einer Stichpunkt-Art zu (Definition, Formel, normaler Stichpunkt)
/// und liefert einen Relevanz-Bonus für Merksätze.
enum KeyPointClassifier {
    static func kind(of text: String) -> KeyPointKind {
        if isFormula(text) { return .formula }
        if isDefinition(text) { return .definition }
        return .keyPoint
    }

    /// Zusätzliche Relevanz (0…0,3) für Definitionen und markierte Merksätze.
    static func bonus(for text: String) -> Double {
        var bonus = 0.0
        if isDefinition(text) { bonus += 0.25 }
        if ICURegex.contains(#"(?i)^(merke|wichtig|achtung|beachte|note|important|key point|fazit|kernaussage)\b"#, in: text) {
            bonus += 0.2
        }
        return min(0.3, bonus)
    }

    static func isDefinition(_ text: String) -> Bool {
        // „Abb. 1: …“ ist eine Bildunterschrift, „Beispiel 3: …“ / „Hinweis: …“ nur eine Marke – keine Definitionen.
        if TermNoise.isCaptionLine(text) { return false }
        if let label = ICURegex.firstMatch(#"^([^:–]{1,40}?)\s*(?::|\s–\s|\s-\s)\s"#, in: text), let name = label[1],
           TermNoise.isNoiseTerm(name) { return false }
        // Explizit markiert: „Definition: …“, „Def. 2.1 …“
        if ICURegex.contains(#"(?i)^(definition|def\.)(\s*\d+(\.\d+)*)?\s*[:\-–.]?\s"#, in: text) { return true }
        // „Ein Sensor ist ein …“, „Sensoren sind Bauteile, die …“ (kurzes Subjekt am Satzanfang)
        if let match = ICURegex.firstMatch(#"(?i)^(?:ein|eine|der|die|das|unter)?\s*([^,.:;]{2,50}?)\s+(ist|sind)\s+(ein|eine|einer|der|die|das|definiert|diejenige|derjenige|dasjenige)\b"#, in: text), let subject = match[1],
           subject.split(separator: " ").count <= 5 {
            return true
        }
        // Typische Definitionsverben.
        if ICURegex.contains(#"(?i)\b(versteht man|bezeichnet man|nennt man|wird als .{1,60}? bezeichnet|wird definiert als|ist definiert als|heißt man|spricht man von)\b"#, in: text) {
            return true
        }
        // „Begriff: Erklärung …“ bzw. „Begriff – Erklärung“
        if let match = ICURegex.firstMatch(#"^([^:–]{2,40}?)\s*(?::|\s–\s|\s-\s)\s*(\S.{14,})$"#, in: text), let subject = match[1],
           subject.split(separator: " ").count <= 4, subject.first?.isUppercase == true {
            return true
        }
        // Englisch
        if ICURegex.contains(#"(?i)\b(is defined as|are defined as|refers to|is called|are called|is known as)\b"#, in: text) { return true }
        if let match = ICURegex.firstMatch(#"(?i)^(?:an?|the)?\s*([^,.:;]{2,50}?)\s+(is|are)\s+(an?|the)\s"#, in: text), let subject = match[1],
           subject.split(separator: " ").count <= 4 {
            return true
        }
        return false
    }

    static func isFormula(_ text: String) -> Bool {
        let mathSymbols = Set("=≈≠≤≥∑∏∫√∂∆Δπ±×÷^→⇒∞∈")
        let symbolCount = text.filter { mathSymbols.contains($0) }.count
        guard symbolCount > 0, text.contains(where: { "=≈≤≥⇒→".contains($0) }) else { return false }
        let letters = text.filter(\.isLetter).count
        let words = text.split(separator: " ").filter { $0.count > 3 && $0.allSatisfy(\.isLetter) }.count
        return Double(letters) / Double(max(1, text.count)) < 0.6 || words <= 3
    }
}
