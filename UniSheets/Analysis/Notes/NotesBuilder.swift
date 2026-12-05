import Foundation

/// Erzeugt die Lernnotizen einer Datei (deterministisch, ohne KI): Überblick, Kurzfassung je Thema,
/// wichtigste Punkte, Begriffe, Formeln, Aufgaben und Klausurhinweise.
struct NotesBuilder: Sendable {
    var maxImportantPoints = 18
    var maxDigests = 40

    static let markerPattern = #"(?i)^(merke|wichtig|achtung|beachte|merksatz|kernaussage|fazit|zusammenfassung|zusammenfassend|take-?away|key point|important|note)\b|\b(klausurrelevant|prüfungsrelevant|pruefungsrelevant|besonders wichtig|unbedingt merken|grundsätzlich gilt|es gilt stets)\b"#
    static let examHintPattern = #"(?i)(klausur|prüfung|pruefung|exam)\w*[^.]{0,60}\b(relevant|wichtig|dran|abgefragt|vorkommen|kommt|gefragt|drankommen|können|beherrschen)|\b(relevant|wichtig|kommt)\b[^.]{0,40}\b(klausur|prüfung|pruefung|exam)"#
    static let examHintExclusion = #"(?i)(anmeld|termin|raum|hörsaal|uhr\b|\d{1,2}\.\d{1,2}\.|frist|ort:|datum)"#

    struct Input {
        var title: String
        var kind: DocumentKind
        var keywords: [String]
        var topics: [Topic]
        var units: [ContentUnit]
        var context: RankingContext
        var formulas: [FormulaExtractor.Found]
        var tasks: [ExerciseTask]
    }

    func build(_ input: Input) -> DocumentNotes {
        let allTopics = input.topics.flatMap(\.flattened)
        let definitions = collectDefinitions(input)
        let formulas = input.formulas.map { found in
            FormulaEntry(expression: found.expression, label: found.label, symbols: found.symbols,
                         pageIndex: found.position.page,
                         topicTitle: Self.deepestTopic(containing: found.position.page, in: input.topics)?.title)
        }
        let important = importantPoints(input, allTopics: allTopics)
        let hints = examHints(input)
        let digests = makeDigests(input.topics)
        let overview = makeOverview(input, definitions: definitions.count, formulas: formulas.count)
        return DocumentNotes(overview: overview, digests: digests, importantPoints: important, definitions: definitions,
                             formulas: formulas, tasks: input.tasks, examHints: hints)
    }

    // MARK: Überblick

    func makeOverview(_ input: Input, definitions: Int, formulas: Int) -> String {
        var sentences: [String] = []
        let topicTitles = Self.overviewTopicTitles(input.topics)
        switch input.kind {
        case .exercise, .solution, .exam:
            let noun = input.kind == .exam ? "Altklausur" : (input.kind == .solution ? "Lösung" : "Übungsblatt")
            if input.tasks.isEmpty {
                sentences.append("\(noun) „\(input.title)“.")
            } else {
                let count = input.tasks.count == 1 ? "einer Aufgabe" : "\(input.tasks.count) Aufgaben"
                let points = input.tasks.compactMap(\.points).reduce(0, +)
                let pointText = points > 0 ? " (insgesamt \(Self.format(points)) Punkte)" : ""
                sentences.append("\(noun) mit \(count)\(pointText).")
                let named = input.tasks.compactMap { task -> String? in
                    let title = task.title.trimmingCharacters(in: .whitespaces)
                    return title.isEmpty ? nil : title
                }
                if !named.isEmpty { sentences.append("Themen: \(Self.list(Array(named.prefix(6))))" + (named.count > 6 ? " u. a." : ".")) }
            }
        case .organisational:
            sentences.append("Organisatorische Unterlage „\(input.title)“.")
        default:
            if !topicTitles.isEmpty {
                let shown = Array(topicTitles.prefix(5))
                var sentence = "Behandelt \(Self.list(shown))"
                if topicTitles.count > shown.count { sentence += " sowie \(topicTitles.count - shown.count) weitere Themen" }
                sentences.append(sentence + ".")
            }
        }
        // Kernaussagen: die zentralsten Sätze des ganzen Dokuments.
        let (_, summary) = input.context.selectKeyPoints(Array(input.units.indices))
        if let summary, input.kind != .exam {
            sentences.append(summary.text)
        }
        if !input.keywords.isEmpty {
            sentences.append("Zentrale Begriffe: \(input.keywords.prefix(6).joined(separator: ", ")).")
        }
        var extras: [String] = []
        if definitions > 0 { extras.append(definitions == 1 ? "1 Definition" : "\(definitions) Definitionen") }
        if formulas > 0 { extras.append(formulas == 1 ? "1 Formel" : "\(formulas) Formeln") }
        if !extras.isEmpty { sentences.append("Enthält \(Self.list(extras)).") }
        return sentences.joined(separator: " ")
    }

    /// Themen für den Überblick: oberste Ebene; gibt es nur ein Oberthema, dessen Unterthemen.
    static func overviewTopicTitles(_ topics: [Topic]) -> [String] {
        var level = topics
        if level.count == 1, let only = level.first, only.subtopics.count >= 2 { level = only.subtopics }
        return level.map(\.title).filter { $0 != "Einleitung" }
    }

    // MARK: Themen-Kurzfassungen

    func makeDigests(_ topics: [Topic]) -> [TopicDigest] {
        var result: [TopicDigest] = []
        func visit(_ topic: Topic, depth: Int) {
            guard result.count < maxDigests else { return }
            if let summary = Self.summaryText(of: topic) {
                result.append(TopicDigest(topicID: topic.id, title: topic.title, pageIndex: topic.pageIndex, summary: summary))
            }
            if depth < 1 { topic.subtopics.forEach { visit($0, depth: depth + 1) } }
        }
        topics.forEach { visit($0, depth: 0) }
        return result
    }

    /// Kurzfassung eines Themas: Zusammenfassungs-Stichpunkt, sonst die zwei besten Stichpunkte.
    static func summaryText(of topic: Topic) -> String? {
        if let summary = topic.keyPoints.first(where: { $0.kind == .summary }) { return summary.text }
        let best = topic.keyPoints.filter { $0.kind != .formula }.sorted { $0.score > $1.score }.prefix(2)
        guard !best.isEmpty else {
            let childTitles = topic.subtopics.prefix(4).map(\.title)
            return childTitles.isEmpty ? nil : "Unterthemen: \(list(childTitles))."
        }
        return best.sorted { $0.pageIndex < $1.pageIndex }.map { point in
            let text = point.text
            return text.last.map { ".!?".contains($0) } == true || text.hasSuffix("…") ? text : text + "."
        }.joined(separator: " ")
    }

    // MARK: Wichtige Punkte

    func importantPoints(_ input: Input, allTopics: [Topic]) -> [KeyPoint] {
        var chosen: [KeyPoint] = []
        var seen = Set<String>()
        func add(_ point: KeyPoint) {
            let key = ModuleOutline.normalize(point.text)
            guard !key.isEmpty, seen.insert(key).inserted else { return }
            chosen.append(point)
        }
        // 1. Ausdrücklich markierte Merksätze.
        for unit in input.units where ICURegex.contains(Self.markerPattern, in: unit.text) && unit.text.split(separator: " ").count >= 4 {
            guard chosen.count < maxImportantPoints / 2 else { break }
            add(KeyPoint(text: input.context.truncate(unit.text, to: 280), kind: .keyPoint, pageIndex: unit.position.page, score: 1))
        }
        // 2. Beste Stichpunkte je Thema reihum, damit jedes Thema vertreten ist.
        let perTopic = allTopics.map { topic in
            topic.keyPoints.filter { $0.kind == .keyPoint || $0.kind == .definition }.sorted { $0.score > $1.score }
        }
        let target = min(maxImportantPoints, max(5, allTopics.count * 2))
        var round = 0
        while chosen.count < target, perTopic.contains(where: { $0.count > round }) {
            for points in perTopic where points.count > round && chosen.count < target {
                if points[round].score >= 0.35 || round == 0 { add(points[round]) }
            }
            round += 1
        }
        return chosen.sorted { ($0.pageIndex, $1.score) < ($1.pageIndex, $0.score) }
    }

    func examHints(_ input: Input) -> [KeyPoint] {
        var result: [KeyPoint] = []
        var seen = Set<String>()
        for unit in input.units where ICURegex.contains(Self.examHintPattern, in: unit.text)
            && !ICURegex.contains(Self.examHintExclusion, in: unit.text) {
            guard seen.insert(unit.text).inserted else { continue }
            result.append(KeyPoint(text: input.context.truncate(unit.text, to: 280), kind: .keyPoint,
                                   pageIndex: unit.position.page, score: 1))
            if result.count >= 10 { break }
        }
        return result
    }

    // MARK: Begriffe

    func collectDefinitions(_ input: Input) -> [DefinitionEntry] {
        var result: [DefinitionEntry] = []
        var seen = Set<String>()
        for unit in input.units where KeyPointClassifier.isDefinition(unit.text) {
            guard let entry = DefinitionExtractor.entry(from: unit.text) else { continue }
            let key = ModuleOutline.normalize(entry.term)
            guard seen.insert(key).inserted else { continue }
            result.append(DefinitionEntry(term: entry.term, explanation: input.context.truncate(entry.explanation, to: 400),
                                          pageIndex: unit.position.page))
            if result.count >= 60 { break }
        }
        return result
    }

    // MARK: Hilfen

    static func deepestTopic(containing page: Int, in topics: [Topic]) -> Topic? {
        topics.flatMap(\.flattened)
            .filter { page >= $0.pageIndex && page <= max($0.pageIndex, $0.endPageIndex ?? $0.pageIndex) }
            .max { ($0.level, $0.pageIndex) < ($1.level, $1.pageIndex) }
    }

    /// „A, B und C“.
    static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        default: return items.dropLast().joined(separator: ", ") + " und " + items[items.count - 1]
        }
    }

    static func format(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
    }
}
