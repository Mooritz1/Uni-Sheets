import Foundation

/// Anki-SM-2-Verfahren mit Lernschritten (Port von `scheduler.ts`).
enum FlashScheduler {
    private static let maxInterval = 36_500
    private static let minEase = 1.3

    /// Beginn des aktuellen Lerntags (Wechsel um 4 Uhr lokal, wie Anki).
    static func dayStart(_ now: Int, tzMin: Int) -> Int {
        let shift = tzMin * Flash.minute + Flash.rolloverHours * 3_600_000
        return Flash.floorDiv(now + shift, Flash.day) * Flash.day - shift
    }

    static func dayKey(_ now: Int, tzMin: Int) -> String {
        let shift = tzMin * Flash.minute + Flash.rolloverHours * 3_600_000
        let ms = dayStart(now, tzMin: tzMin) + shift
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let d = Date(timeIntervalSince1970: Double(ms) / 1000)
        let p = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }

    private static func round(_ x: Double) -> Int { Int(x.rounded(.toNearestOrAwayFromZero)) }

    /// Wartezeit (Minuten) für „Schwer“ im Lernschritt.
    private static func hardDelay(_ steps: [Double], _ step: Int) -> Double {
        let cur = steps.isEmpty ? 1 : steps[min(step, steps.count - 1)]
        if step == 0 && steps.count > 1 { return (steps[0] + steps[1]) / 2 }
        if step == 0 { return cur * 1.5 }
        return cur
    }

    private static func graduate(_ card: FlashCard, days: Int, now: Int, tzMin: Int) -> FlashCard {
        var c = card
        c.phase = .review; c.interval = days; c.step = 0
        c.due = dayStart(now, tzMin: tzMin) + days * Flash.day
        return c
    }

    private static func minutes(_ m: Double) -> Int { Int((m * Double(Flash.minute)).rounded()) }

    static func answer(_ card: FlashCard, rating: Int, now: Int, cfg: FlashConfig, tzMin: Int) -> FlashCard {
        var c = card
        c.reps += 1; c.lastReview = now; c.buriedUntil = nil
        if c.phase == .new { c.phase = .learning; c.step = 0; c.ease = cfg.startEase }
        if c.phase == .learning || c.phase == .relearning {
            let back = c.phase == .relearning
            let steps = back ? cfg.relearnSteps : cfg.learningSteps
            if rating == 1 { c.step = 0; c.due = now + minutes(steps.first ?? 1); return c }
            if rating == 2 { c.due = now + minutes(hardDelay(steps, c.step)); return c }
            if rating == 4 {
                return graduate(c, days: back ? max(1, c.interval) : cfg.easyDays, now: now, tzMin: tzMin)
            }
            let next = c.step + 1
            if next >= steps.count {
                return graduate(c, days: back ? max(1, c.interval) : cfg.graduatingDays, now: now, tzMin: tzMin)
            }
            c.step = next; c.due = now + minutes(steps[next]); return c
        }
        // Wiederholung
        let late = max(0, Flash.floorDiv(dayStart(now, tzMin: tzMin) - c.due, Flash.day))
        let ivl = Double(c.interval)
        if rating == 1 {
            c.lapses += 1; c.ease = max(minEase, c.ease - 0.2)
            c.interval = 1; c.phase = .relearning; c.step = 0
            c.due = now + minutes(cfg.relearnSteps.first ?? 10)
            if c.lapses >= cfg.leechThreshold && !c.tags.contains("leech") { c.tags.append("leech"); c.suspended = true }
            return c
        }
        let hard = max(c.interval + 1, round((ivl + Double(late) / 4) * 1.2))
        let good = max(hard + 1, round((ivl + Double(late) / 2) * c.ease))
        let easy = max(good + 1, round((ivl + Double(late)) * c.ease * 1.3))
        switch rating {
        case 2: c.interval = min(maxInterval, hard); c.ease = max(minEase, c.ease - 0.15)
        case 3: c.interval = min(maxInterval, good)
        default: c.interval = min(maxInterval, easy); c.ease += 0.15
        }
        c.due = dayStart(now, tzMin: tzMin) + c.interval * Flash.day
        return c
    }

    static func formatInterval(_ ms: Int) -> String {
        let m = Double(ms) / Double(Flash.minute)
        if m < 1 { return "<1 Min" }
        if m < 60 { return "\(Int(m.rounded())) Min" }
        let h = m / 60
        if h < 24 { return "\(Int(h.rounded())) Std" }
        let d = h / 24
        if d < 31 { return "\(Int(d.rounded())) T" }
        func one(_ x: Double) -> String {
            var s = String(format: "%.1f", x)
            if s.hasSuffix(".0") { s.removeLast(2) }
            return s.replacingOccurrences(of: ".", with: ",")
        }
        if d < 365 { return "\(one(d / 30.4)) Mon" }
        return "\(one(d / 365)) J"
    }

    /// Beschriftungen der vier Antwort-Knöpfe („10 Min“, „3 T“ …).
    static func previewLabels(_ card: FlashCard, now: Int, cfg: FlashConfig, tzMin: Int) -> [String] {
        (1...4).map { r in
            let n = answer(card, rating: r, now: now, cfg: cfg, tzMin: tzMin)
            return formatInterval(n.phase == .review ? n.interval * Flash.day : n.due - now)
        }
    }
}

// MARK: Lückentext

/// Lückentext im Anki-Format: `{{c1::Antwort::Hinweis}}`.
struct ClozeSegment: Equatable, Sendable {
    enum Kind: String, Sendable { case plain, hidden, revealed }
    var text: String
    var kind: Kind
}

enum Cloze {
    private static let regex = try! NSRegularExpression(pattern: #"\{\{c(\d+)::(.*?)(?:::(.*?))?\}\}"#,
                                                        options: [.dotMatchesLineSeparators])

    private static func matches(_ text: String) -> [(range: NSRange, n: Int, answer: String, hint: String?)] {
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            let hintRange = m.range(at: 3)
            return (m.range, Int(ns.substring(with: m.range(at: 1))) ?? 0, ns.substring(with: m.range(at: 2)),
                    hintRange.location == NSNotFound ? nil : ns.substring(with: hintRange))
        }
    }

    static func numbers(_ text: String) -> [Int] {
        Array(Set(matches(text).map(\.n))).sorted()
    }

    /// Karte `ord` (0-basiert, Index in `numbers`) als Segmente; `reveal` zeigt die Antwort.
    static func render(_ text: String, ord: Int, reveal: Bool) -> [ClozeSegment] {
        let nums = numbers(text)
        let active = ord < nums.count ? nums[ord] : nil
        let ns = text as NSString
        var segs: [ClozeSegment] = []
        var last = 0
        func push(_ t: String, _ k: ClozeSegment.Kind) { if !t.isEmpty { segs.append(ClozeSegment(text: t, kind: k)) } }
        for m in matches(text) {
            push(ns.substring(with: NSRange(location: last, length: m.range.location - last)), .plain)
            if m.n == active {
                if reveal { push(m.answer, .revealed) } else { push(m.hint.map { "[\($0)]" } ?? "[…]", .hidden) }
            } else {
                push(m.answer, .plain)
            }
            last = m.range.location + m.range.length
        }
        push(ns.substring(from: last), .plain)
        return segs
    }

    static func strip(_ text: String) -> String {
        let ns = text as NSString
        var out = ""
        var last = 0
        for m in matches(text) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last)) + m.answer
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    static func plain(_ segs: [ClozeSegment]) -> String { segs.map(\.text).joined() }
}
