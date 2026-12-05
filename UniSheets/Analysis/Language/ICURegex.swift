import Foundation

/// Treffer eines ICU-Regex (NSRegularExpression) mit Swift-Ranges.
struct RegexMatch: Sendable {
    var range: Range<String.Index>
    /// Gruppe 0 = gesamter Treffer; nicht beteiligte Gruppen sind `nil`.
    var groups: [String?]

    subscript(_ index: Int) -> String? { index < groups.count ? groups[index] : nil }
    func int(_ index: Int) -> Int? { self[index].flatMap { Int($0) } }
}

/// Dünne Hülle um `NSRegularExpression`. Wird dort genutzt, wo Lookbehind (`(?<!…)`) nötig ist,
/// das Swift-Regex-Literale nicht unterstützen. Kompilierte Ausdrücke werden zwischengespeichert.
enum ICURegex {
    nonisolated(unsafe) private static var cache: [String: NSRegularExpression] = [:]
    private static let lock = NSLock()

    static func compiled(_ pattern: String) -> NSRegularExpression? {
        lock.lock(); defer { lock.unlock() }
        if let cached = cache[pattern] { return cached }
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            assertionFailure("Ungültiges Regex: \(pattern)")
            return nil
        }
        cache[pattern] = regex
        return regex
    }

    static func matches(_ pattern: String, in text: String) -> [RegexMatch] {
        guard let regex = compiled(pattern) else { return [] }
        let ns = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: ns).compactMap { result in
            guard let range = Range(result.range, in: text) else { return nil }
            let groups = (0..<result.numberOfRanges).map { i -> String? in
                Range(result.range(at: i), in: text).map { String(text[$0]) }
            }
            return RegexMatch(range: range, groups: groups)
        }
    }

    static func firstMatch(_ pattern: String, in text: String) -> RegexMatch? {
        guard let regex = compiled(pattern),
              let result = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(result.range, in: text) else { return nil }
        let groups = (0..<result.numberOfRanges).map { i -> String? in
            Range(result.range(at: i), in: text).map { String(text[$0]) }
        }
        return RegexMatch(range: range, groups: groups)
    }

    static func contains(_ pattern: String, in text: String) -> Bool {
        guard let regex = compiled(pattern) else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
