import Foundation

/// Erkennt Aufgaben („Aufgabe 2 (8 Punkte): Wärmeleitung“) und Teilaufgaben („a)“, „(b)“)
/// in Übungsblättern, Lösungen und Altklausuren.
enum ExerciseStructurer {
    struct DetectedPart: Sendable, Hashable {
        var letter: String
        var text: String
        var position: TextPosition
    }

    struct DetectedTask: Sendable, Hashable {
        var number: String
        /// Text hinter der Nummer (ohne Punkteangabe).
        var rawTitle: String
        var points: Double?
        var position: TextPosition
        var parts: [DetectedPart] = []
    }

    static let taskPattern = #"(?i)^(?:aufgabe|aufg\.|übungsaufgabe|exercise|problem|task|frage|question)\s*(?:nr\.?\s*)?(\d{1,2}(?:\.\d{1,2})?)(?!\d)\s*(.*)$"#
    static let numberFirstPattern = #"(?i)^(\d{1,2})\.?\s+(?:aufgabe|exercise|problem)\b\s*(.*)$"#
    static let shortTaskPattern = #"^A\s?(\d{1,2})(?:\s*[.):]\s*|\s+)(.*)$"#
    static let partPattern = #"^\(?([a-hA-H])\)\s+(\S.*)$|^([a-h])[.)]\s+(\S.*)$"#
    static let pointsPattern = #"(?i)[\(\[]\s*(\d{1,3}(?:[.,]\d)?)\s*(?:punkte|pkt\.?|p\.?|points?|pts\.?|bonuspunkte|p\.)\s*[\)\]]|(\d{1,3}(?:[.,]\d)?)\s*(?:punkte|points)\b"#

    static func detectTasks(in pages: [ExtractedPage]) -> [DetectedTask] {
        var tasks: [DetectedTask] = []
        var seen = Set<String>()
        for page in pages {
            for (i, line) in page.lines.enumerated() {
                let text = line.trimmed
                guard !text.isEmpty, text.count <= 160 else { continue }
                let position = TextPosition(page: page.index, line: i)
                if let task = parseTask(text, position: position) {
                    // Wiederholte Kopfzeile („Aufgabe 2 (Fortsetzung)“) → keine neue Aufgabe.
                    guard !seen.contains(task.number) else { continue }
                    seen.insert(task.number)
                    tasks.append(task)
                } else if !tasks.isEmpty, let part = parsePart(text, position: position) {
                    var last = tasks[tasks.count - 1]
                    if !last.parts.contains(where: { $0.letter == part.letter }) {
                        last.parts.append(part)
                        tasks[tasks.count - 1] = last
                    }
                }
            }
        }
        return tasks
    }

    static func parseTask(_ text: String, position: TextPosition) -> DetectedTask? {
        let match = ICURegex.firstMatch(taskPattern, in: text)
            ?? ICURegex.firstMatch(numberFirstPattern, in: text)
            ?? ICURegex.firstMatch(shortTaskPattern, in: text)
        guard let match, let number = match[1] else { return nil }
        var rest = match[2] ?? ""
        // Fließtext wie „Aufgabe 3 zeigt, dass …“ ausschließen: nach der Nummer folgt Trennzeichen,
        // Punkteangabe, Großschreibung oder nichts.
        let trimmedRest = rest.trimmingCharacters(in: .whitespaces)
        if let first = trimmedRest.first, first.isLowercase, !trimmedRest.hasPrefix("(") { return nil }
        var points: Double?
        if let p = ICURegex.firstMatch(pointsPattern, in: rest) {
            points = (p[1] ?? p[2]).flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
            rest.removeSubrange(p.range)
        }
        rest = rest.replacingOccurrences(of: #"^[\s:.)\-–—]+|[\s:\-–—]+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return DetectedTask(number: number, rawTitle: rest, points: points, position: position)
    }

    static func parsePart(_ text: String, position: TextPosition) -> DetectedPart? {
        guard let match = ICURegex.firstMatch(partPattern, in: text),
              let letter = (match[1] ?? match[3])?.lowercased(),
              let body = match[2] ?? match[4], body.count >= 3 else { return nil }
        return DetectedPart(letter: letter, text: body, position: position)
    }

    /// Ist der Text hinter der Aufgabennummer ein Titel (kurz) oder schon die Aufgabenstellung?
    static func isTitle(_ raw: String) -> Bool {
        let words = raw.split(separator: " ").count
        guard words >= 1, words <= 8, raw.filter(\.isLetter).count >= 3 else { return false }
        if let last = raw.last, ".?!".contains(last) { return false }
        return true
    }
}
