import Foundation

/// Gefundener Klausurtermin-Kandidat mit Begründung.
struct ExamDateCandidate: Sendable, Hashable, Identifiable {
    var id: String { "\(examDate.date.timeIntervalSince1970)-\(examDate.hasTime)" }
    var examDate: ExamDate
    /// 0…1 – wie sicher es sich um den Klausurtermin *dieses* Moduls handelt.
    var confidence: Double
    /// Textzeile, in der das Datum gefunden wurde (für die Anzeige „gefunden in …“).
    var snippet: String
    /// Der Modulname (oder ein Teil davon) steht in der Zeile bzw. der zugehörigen Tabellenzeile.
    var moduleMatch = false
    /// Ein Prüfungs-Schlüsselwort steht in der Zeile/Tabellenzeile (oder die Datei ist ein Prüfungsplan).
    var examKeyword = false
}

/// Findet Klausurtermine in Text (PDF-Text oder OCR eines Prüfungsplans/Screenshots).
///
/// Erkennt deutsche und englische Schreibweisen („12.02.2027“, „12. Feb. 2027“, „Mo, 12.2.27“,
/// „2027-02-12“, „February 12, 2027“), Uhrzeiten („10:00 Uhr“, „10.00–12.00“, „10 Uhr“),
/// Dauer („90 min“) und Räume („Raum A1.02“, „HS 3“). Bewertet jede Fundstelle nach Nähe zu
/// Prüfungs-Schlüsselwörtern und – bei Prüfungsplänen mit vielen Modulen – nach Übereinstimmung
/// mit dem Modulnamen in derselben Zeile.
struct ExamDateExtractor: Sendable {
    var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }()

    // MARK: Einstieg

    /// Liest eine Datei (PDF mit Text/OCR oder Bild per OCR) und liefert Kandidaten, beste zuerst.
    func extract(fromFileAt url: URL, moduleName: String, referenceDate: Date = Date()) throws -> [ExamDateCandidate] {
        guard let type = DocumentFileType.from(url: url) else { throw AnalysisError.unsupported(url.lastPathComponent) }
        let extracted = try DocumentAnalyzer.extractor(for: type).extract(from: url)
        let source: ExamDate.Source = (type == .image || extracted.usedOCR) ? .extractedFromImage : .extractedFromPDF
        return candidates(in: extracted.pages.flatMap { $0.lines.map(\.text) }, moduleName: moduleName,
                          source: source, referenceDate: referenceDate)
    }

    // MARK: Kern

    func candidates(in lines: [String], moduleName: String, source: ExamDate.Source,
                    referenceDate: Date = Date(), planFile: Bool = false) -> [ExamDateCandidate] {
        let matcher = ModuleNameMatcher(moduleName)
        let trimmed = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let dated: [[FoundDate]] = trimmed.map { $0.isEmpty ? [] : findDates(in: $0, referenceDate: referenceDate) }
        let dateIndices = dated.indices.filter { !dated[$0].isEmpty }
        // Tabellenzeilen zerfallen in PDF-Text/OCR oft in Zellen (eine Zeile je Zelle): Zeilen ohne Datum
        // gehören zum nächstgelegenen Datum (höchstens 3 Zeilen weit; bei Gleichstand zu beiden).
        var owned: [Int: [Int]] = [:]
        for j in trimmed.indices where dated[j].isEmpty {
            var bestDistance = 4
            var winners: [Int] = []
            for i in dateIndices {
                let distance = abs(i - j)
                if distance < bestDistance { bestDistance = distance; winners = [i] }
                else if distance == bestDistance && bestDistance < 4 { winners.append(i) }
            }
            if bestDistance <= 3 { for i in winners { owned[i, default: []].append(j) } }
        }

        var best: [String: ExamDateCandidate] = [:]
        for i in dateIndices {
            let line = trimmed[i]
            let nearIndices = (owned[i] ?? []).sorted().filter { abs($0 - i) <= 2 }
            let near = nearIndices.map { trimmed[$0] }
            let nearText = near.joined(separator: " ")
            let adjacent = nearIndices.filter { abs($0 - i) <= 1 }.map { trimmed[$0] }.joined(separator: " ")
            let dates = dated[i]
            // Datumsangaben ausblenden, damit „12.02“ nicht als Uhrzeit gelesen wird.
            let masked = String(line.indices.map { index in dates.contains { $0.range.contains(index) } ? " " : line[index] })

            for found in dates {
                let time = Self.findTime(in: masked) ?? near.lazy.compactMap { Self.findTime(in: $0) }.first
                let duration = time?.durationMinutes ?? Self.findDuration(in: line)
                    ?? near.lazy.compactMap { Self.findDuration(in: $0) }.first
                let location = Self.findLocation(in: line) ?? near.lazy.compactMap { Self.findLocation(in: $0) }.first

                var components = calendar.dateComponents([.year, .month, .day], from: found.date)
                if let time { components.hour = time.hour; components.minute = time.minute }
                guard let date = calendar.date(from: components) else { continue }

                var score = 0.2
                let ownKeyword = Self.containsExamKeyword(line)
                let nearKeyword = !ownKeyword && Self.containsExamKeyword(nearText)
                if ownKeyword { score += 0.35 } else if nearKeyword { score += 0.2 } else if planFile { score += 0.3 }
                if Self.containsDeadlineKeyword(line) || Self.containsDeadlineKeyword(adjacent) { score -= 0.6 }
                if Self.containsRetakeKeyword(line) || Self.containsRetakeKeyword(adjacent) { score -= 0.15 }
                let lineFraction = matcher.fraction(in: line)
                let nearFraction = lineFraction > 0 ? 0 : matcher.fraction(in: nearText)
                // Modulname in derselben Zeile zählt voll (Prüfungsplan-Zeile), in zugehörigen Zellen etwas weniger.
                score += lineFraction > 0 ? 0.45 * lineFraction : 0.35 * nearFraction
                let moduleMatch = lineFraction > 0 || nearFraction > 0
                if planFile && !matcher.isEmpty && !moduleMatch { score -= 0.3 } // Termin eines anderen Moduls im Plan
                if time != nil { score += 0.1 }
                if dates.count > 1 && time == nil { score -= 0.05 }
                let days = date.timeIntervalSince(referenceDate) / 86_400
                if days >= -1 && days <= 400 { score += 0.1 } else if days < -180 || days > 730 { score -= 0.3 }

                let exam = ExamDate(date: date, hasTime: time != nil, durationMinutes: duration,
                                    location: location, source: source, calendarEventIdentifier: nil)
                let candidate = ExamDateCandidate(examDate: exam, confidence: min(1, max(0, score)),
                                                  snippet: String(line.prefix(160)),
                                                  moduleMatch: moduleMatch, examKeyword: ownKeyword || nearKeyword || planFile)
                if let existing = best[candidate.id], existing.confidence >= candidate.confidence { continue }
                best[candidate.id] = candidate
            }
        }
        return best.values.sorted {
            $0.confidence > $1.confidence || ($0.confidence == $1.confidence && $0.examDate.date < $1.examDate.date)
        }
    }

    /// Bester Kandidat, wenn er sicher genug ist und ein Prüfungs-Schlüsselwort in der Nähe steht
    /// (für die automatische Übernahme während der Modul-Analyse). Bei Prüfungsplänen muss der Modulname passen.
    /// Vergangene Termine stammen meist aus Altklausuren und zählen nicht.
    func confidentCandidate(in lines: [String], moduleName: String, source: ExamDate.Source,
                            referenceDate: Date = Date(), planFile: Bool = false, threshold: Double = 0.6) -> ExamDateCandidate? {
        candidates(in: lines, moduleName: moduleName, source: source, referenceDate: referenceDate, planFile: planFile)
            .first { $0.confidence >= threshold && $0.examKeyword && (!planFile || $0.moduleMatch)
                && $0.examDate.date > referenceDate.addingTimeInterval(-86_400) }
    }

    /// Dateinamen, die auf einen Prüfungsplan hindeuten („Klausurplan“, „Prüfungstermine“, „Exam schedule“ …).
    static func isExamPlanName(_ fileName: String) -> Bool {
        ICURegex.contains(#"(?i)(klausur|pr[üu]e?fung|exam|termin|schedule|stundenplan|semesterplan|pr[üu]fplan|\bplan\b)"#, in: fileName)
    }

    // MARK: Datum

    struct FoundDate {
        var date: Date
        var range: Range<String.Index>
    }

    private static let months: [String: Int] = [
        "januar": 1, "jan": 1, "jänner": 1, "january": 1,
        "februar": 2, "feb": 2, "february": 2,
        "märz": 3, "mär": 3, "mrz": 3, "maerz": 3, "march": 3, "mar": 3,
        "april": 4, "apr": 4,
        "mai": 5, "may": 5,
        "juni": 6, "jun": 6, "june": 6,
        "juli": 7, "jul": 7, "july": 7,
        "august": 8, "aug": 8,
        "september": 9, "sept": 9, "sep": 9,
        "oktober": 10, "okt": 10, "october": 10, "oct": 10,
        "november": 11, "nov": 11,
        "dezember": 12, "dez": 12, "december": 12, "dec": 12,
    ]
    private static let monthAlternation = months.keys.sorted { $0.count > $1.count }.joined(separator: "|")

    func findDates(in line: String, referenceDate: Date) -> [FoundDate] {
        var results: [FoundDate] = []
        func overlaps(_ range: Range<String.Index>) -> Bool { results.contains { $0.range.overlaps(range) } }
        func add(day: Int, month: Int, year: Int?, range: Range<String.Index>) {
            guard !overlaps(range), (1...31).contains(day), (1...12).contains(month),
                  let date = makeDate(day: day, month: month, year: year, referenceDate: referenceDate) else { return }
            results.append(FoundDate(date: date, range: range))
        }

        // ISO: 2027-02-12
        for m in ICURegex.matches(#"(?<!\d)(\d{4})-(\d{1,2})-(\d{1,2})(?!\d)"#, in: line) {
            if let d = m.int(3), let mo = m.int(2), let y = m.int(1) { add(day: d, month: mo, year: y, range: m.range) }
        }
        // Numerisch: 12.02.2027, 12.2.27, 12.02. (Jahr optional)
        for m in ICURegex.matches(#"(?<![\d.])(\d{1,2})\.\s?(\d{1,2})\.(?:\s?(\d{4}|\d{2})(?![\d:.]))?"#, in: line) {
            if let d = m.int(1), let mo = m.int(2) { add(day: d, month: mo, year: m.int(3), range: m.range) }
        }
        // Textuell: 12. Februar 2027, 12 Feb 2027, 12. Feb.
        let textual = #"(?i)(?<!\d)(\d{1,2})\.?\s*("# + Self.monthAlternation + #")\.?(?:\s*,?\s*(\d{4}))?(?![a-zäöü])"#
        for m in ICURegex.matches(textual, in: line) {
            if let d = m.int(1), let mo = m[2].flatMap({ Self.months[$0.lowercased()] }) {
                add(day: d, month: mo, year: m.int(3), range: m.range)
            }
        }
        // Englisch: February 12, 2027
        let english = #"(?i)(?<![a-zäöü])("# + Self.monthAlternation + #")\.?\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s*(\d{4}))?(?!\d)"#
        for m in ICURegex.matches(english, in: line) {
            if let d = m.int(2), let mo = m[1].flatMap({ Self.months[$0.lowercased()] }) {
                add(day: d, month: mo, year: m.int(3), range: m.range)
            }
        }
        return results.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    func makeDate(day: Int, month: Int, year: Int?, referenceDate: Date) -> Date? {
        var components = DateComponents(year: year.map { $0 < 100 ? 2000 + $0 : $0 }, month: month, day: day, hour: 0, minute: 0)
        if year == nil {
            // Ohne Jahr: nächstes Vorkommen ab (Referenz − 30 Tage).
            let refYear = calendar.component(.year, from: referenceDate)
            components.year = refYear
            if let candidate = calendar.date(from: components), candidate < referenceDate.addingTimeInterval(-30 * 86_400) {
                components.year = refYear + 1
            }
        }
        guard let date = calendar.date(from: components) else { return nil }
        // Ungültige Daten (31.02.) normalisiert Calendar still → prüfen.
        let check = calendar.dateComponents([.day, .month], from: date)
        return check.day == day && check.month == month ? date : nil
    }

    // MARK: Uhrzeit, Dauer, Ort

    struct FoundTime: Equatable {
        var hour: Int
        var minute: Int
        var durationMinutes: Int?
    }

    static func findTime(in text: String) -> FoundTime? {
        // 10:00 – 12:00 Uhr, 10.15-11.45, 9:00 Uhr
        if let m = ICURegex.firstMatch(#"(?<![\p{L}\d.:])([01]?\d|2[0-3])[:.]([0-5]\d)(?:\s*(?:Uhr|h))?(?:\s*(?:-|–|—|bis|to)\s*([01]?\d|2[0-3])[:.]([0-5]\d))?(?!\d)"#, in: text),
           let hour = m.int(1), let minute = m.int(2) {
            var duration: Int?
            if let endHour = m.int(3), let endMinute = m.int(4) {
                let span = (endHour * 60 + endMinute) - (hour * 60 + minute)
                if span > 0 { duration = span }
            }
            return FoundTime(hour: hour, minute: minute, durationMinutes: duration)
        }
        // 10 Uhr, 14 h
        if let m = ICURegex.firstMatch(#"(?i)(?<!\d)([01]?\d|2[0-3])\s*(?:uhr|h)\b"#, in: text), let hour = m.int(1) {
            return FoundTime(hour: hour, minute: 0, durationMinutes: nil)
        }
        // 10am / 2 pm
        if let m = ICURegex.firstMatch(#"(?i)(?<!\d)(1[0-2]|0?[1-9])(?::([0-5]\d))?\s*(am|pm)\b"#, in: text), let h = m.int(1) {
            var hour = h % 12
            if m[3]?.lowercased() == "pm" { hour += 12 }
            return FoundTime(hour: hour, minute: m.int(2) ?? 0, durationMinutes: nil)
        }
        return nil
    }

    static func findDuration(in text: String) -> Int? {
        if let m = ICURegex.firstMatch(#"(?i)(\d{2,3})\s*(?:min\.?|minuten|minutes|mins)\b"#, in: text) {
            return m.int(1)
        }
        if let m = ICURegex.firstMatch(#"(?i)(?<![\d:.])(\d(?:[.,]\d)?)\s*(?:std\.?|stunden|hours|h)\b(?!\s*\d)"#, in: text),
           let hours = m[1].flatMap({ Double($0.replacingOccurrences(of: ",", with: ".")) }), hours <= 5 {
            // „2 h“ ist mehrdeutig (Uhrzeit vs. Dauer) – nur mit Dauer-Kontext übernehmen.
            if text.lowercased().contains("dauer") || text.lowercased().contains("duration") { return Int(hours * 60) }
        }
        return nil
    }

    static func findLocation(in text: String) -> String? {
        guard let m = ICURegex.firstMatch(#"(?i)\b(raum|hörsaal|hoersaal|hs|room|ort|gebäude|geb\.|audimax)(?![\p{L}])(?:\s*[:.]?\s*([\p{L}\d][\p{L}\d.\-/ ]{0,24}))?"#, in: text),
              let label = m[1] else {
            return nil
        }
        var value = m[2] ?? ""
        // An Spaltentrennern abschneiden (doppelte Leerzeichen, |, Uhrzeiten).
        if let cut = value.range(of: #"\s{2,}|\||\s\d{1,2}[:.]\d{2}"#, options: .regularExpression) {
            value = String(value[..<cut.lowerBound])
        }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: " .-/"))
        guard !value.isEmpty else { return label.lowercased() == "audimax" ? "Audimax" : nil }
        let prefix: String
        switch label.lowercased() {
        case "hs": prefix = "HS "
        case "ort": prefix = ""
        case "audimax": prefix = "Audimax "
        default: prefix = label.prefix(1).uppercased() + label.dropFirst() + " "
        }
        return prefix + value
    }

    // MARK: Schlüsselwörter

    static func containsExamKeyword(_ text: String) -> Bool {
        ICURegex.contains(#"(?i)(klausur|prüfung|pruefung|examen|\bexam\b|examination|\bfinal\b|midterm|testat)"#, in: text)
    }

    /// Anmelde-/Rücktrittsfristen sind keine Klausurtermine.
    static func containsDeadlineKeyword(_ text: String) -> Bool {
        ICURegex.contains(#"(?i)(anmeld|abmeld|rücktritt|ruecktritt|frist|deadline|registration|einsicht|abgabe|bekanntgabe|ergebnis)"#, in: text)
    }

    /// Aussagekräftige Wörter des Modulnamens (für den Abgleich im Prüfungsplan).
    static func significantTokens(_ name: String) -> [String] {
        name.lowercased()
            .split { !$0.isLetter }
            .map(String.init)
            .filter { $0.count >= 3 && !StopWords.contains($0) && !nameStopWords.contains($0) }
    }

    static let nameStopWords: Set<String> = ["und", "and", "modul", "module", "grundlagen", "der", "die", "das", "für", "von", "des", "the", "of"]

    /// Wiederholungs-/Nachholtermine sollen den Erstversuch nicht verdrängen.
    static func containsRetakeKeyword(_ text: String) -> Bool {
        ICURegex.contains(#"(?i)(wiederhol|nachklausur|nachprüfung|nachpruefung|zweittermin|zweitversuch|retake|re-?exam|resit|nachholtermin)"#, in: text)
    }
}

/// Abgleich von Modulname und Textstelle: Tokens, Wortteile (auch über Trennstriche) und Initialen („FE“).
struct ModuleNameMatcher: Sendable {
    let tokens: [String]
    let initials: String

    init(_ name: String) {
        tokens = ExamDateExtractor.significantTokens(name)
        let words = name.split { !$0.isLetter }.map(String.init)
            .filter { $0.count >= 2 && !ExamDateExtractor.nameStopWords.contains($0.lowercased()) }
        initials = words.count >= 2 ? words.compactMap(\.first).map { String($0).uppercased() }.joined() : ""
    }

    var isEmpty: Bool { tokens.isEmpty }

    /// Anteil (0…1) des Modulnamens, der im Text vorkommt.
    func fraction(in text: String) -> Double {
        guard !tokens.isEmpty, !text.isEmpty else { return 0 }
        if initials.count >= 2, ICURegex.contains("(?<![\\p{L}])" + initials + "(?![\\p{L}])", in: text) { return 1 }
        let lower = text.lowercased()
        let compactText = Self.compact(text)
        let hits = tokens.filter { lower.contains($0) || ($0.count >= 5 && compactText.contains(Self.compact($0))) }.count
        return min(1, Double(hits) / Double(min(tokens.count, 2)))
    }

    static func compact(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }
}
