import Foundation
import NaturalLanguage

/// Deterministische Offline-Analyse eines Dokuments – ohne Netzwerk, ohne KI.
///
/// Pipeline: Extraktion (PDFKit / Vision-OCR / Office-XML) → Struktur (Schriftgrößen-Hierarchie,
/// Kopf-/Fußzeilen entfernen) → NaturalLanguage-Tokenisierung → Schlüsselbegriffe (TextRank) →
/// Themenbaum → Stichpunkte je Thema (TF-IDF-Satzgraph + TextRank, Definitionen bevorzugt)
/// mit exakter Seitenreferenz.
struct DocumentAnalyzer: DocumentAnalyzing {
    var processor = TextProcessor()
    var structurer = DocumentStructurer()
    var maxKeywords = 15
    var maxKeyPointLength = 280

    /// Ergebnis inklusive Rohseiten (für die Klausurtermin-Suche).
    struct Detailed: Sendable {
        var document: IndexedDocument
        var pages: [ExtractedPage]
    }

    func analyze(fileAt url: URL, relativePath: String, fileType: DocumentFileType) async throws -> IndexedDocument {
        try analyzeDetailed(fileAt: url, relativePath: relativePath, fileType: fileType).document
    }

    func analyzeDetailed(fileAt url: URL, relativePath: String, fileType: DocumentFileType,
                         documentID: UUID = UUID(), moduleName: String? = nil) throws -> Detailed {
        let extracted = try Self.extractor(for: fileType).extract(from: url)
        let fingerprint = FileFingerprint(url: url) ?? FileFingerprint(size: 0, modifiedAt: .distantPast)
        let document = build(from: extracted, fileName: url.lastPathComponent, relativePath: relativePath,
                             fileType: fileType, fingerprint: fingerprint, documentID: documentID, moduleName: moduleName)
        return Detailed(document: document, pages: extracted.pages)
    }

    static func extractor(for type: DocumentFileType) -> any TextExtracting {
        switch type {
        case .pdf: PDFTextExtractor()
        case .image: ImageTextExtractor()
        case .docx: DOCXTextExtractor()
        case .pptx: PPTXTextExtractor()
        }
    }

    // MARK: Kern (rein, testbar)

    func build(from extracted: ExtractedDocument, fileName: String, relativePath: String, fileType: DocumentFileType,
               fingerprint: FileFingerprint, documentID: UUID = UUID(), analyzedAt: Date = Date(),
               moduleName: String? = nil) -> IndexedDocument {
        let structured = structurer.structure(extracted, fileName: fileName)
        let units = structured.units
        let sample = units.prefix(400).map(\.text).joined(separator: " ")
        let language = processor.dominantLanguage(of: sample.isEmpty ? structured.title : sample)

        // Tokenisieren: Inhaltseinheiten + Überschriften (Überschriften-Begriffe sind wichtige Signale).
        let headingTexts = structured.headings.filter { !$0.isIgnored }.map(\.title)
        let allTokens = processor.tokenize(units.map(\.text) + headingTexts, language: language)
        let unitTokens = Array(allTokens.prefix(units.count))

        let keywordRanking = Ranking.keywordTextRank(allTokens)
        let keywordScore = Dictionary(keywordRanking.prefix(60).map { ($0.term, $0.score) }, uniquingKeysWith: max)
        let surfaces = Self.surfaceForms(allTokens)
        let keywords = Self.keywords(ranking: keywordRanking, tokens: allTokens, surfaces: surfaces, limit: maxKeywords)

        let candidateTerms = unitTokens.map { $0.filter(\.isCandidate).map(\.term) }
        let idf = Ranking.inverseDocumentFrequency(candidateTerms.map(Set.init))
        let vectors = candidateTerms.map { Ranking.tfidf(terms: $0, idf: idf) }

        let context = RankingContext(units: units, tokens: unitTokens, vectors: vectors, keywordScore: keywordScore,
                                     surfaces: surfaces, documentID: documentID, maxLength: maxKeyPointLength)
        var topics = buildTopics(structured: structured, context: context, pageCount: extracted.pages.count)
        if topics.isEmpty, !units.isEmpty {
            topics = fallbackTopics(context: context, pageCount: extracted.pages.count, title: structured.title)
        }

        // Art der Unterlage; Übungen/Lösungen/Altklausuren werden nach Aufgaben gegliedert.
        let detectedTasks = ExerciseStructurer.detectTasks(in: extracted.pages)
        let firstPagesText = extracted.pages.prefix(2).map(\.plainText).joined(separator: "\n")
        let kind = DocumentKindClassifier.classify(relativePath: relativePath, firstPagesText: firstPagesText,
                                                   taskCount: detectedTasks.count, looksLikeSlides: extracted.looksLikeSlides,
                                                   pageCount: extracted.pages.count)
        var tasks: [ExerciseTask] = []
        if !detectedTasks.isEmpty,
           kind.isPractice || (detectedTasks.count >= 2 && !extracted.looksLikeSlides && kind != .lecture && kind != .script) {
            let structure = taskStructure(detectedTasks, context: context, pageCount: extracted.pages.count)
            topics = structure.topics
            tasks = structure.tasks
        }

        let boilerplate = DocumentStructurer.boilerplateKeys(in: extracted.pages)
        let formulas = FormulaExtractor.extract(from: extracted.pages, ignoring: boilerplate)
        let notes = NotesBuilder().build(NotesBuilder.Input(
            title: structured.title, kind: kind, keywords: keywords, topics: topics, units: units,
            context: context, formulas: formulas, tasks: tasks))
        let resolution = DocumentTitleResolver.resolve(
            fileName: fileName, moduleName: moduleName, kind: kind,
            metadataTitle: DocumentStructurer.usableMetadataTitle(extracted.metadataTitle),
            contentCandidates: [structured.title] + DocumentTitleResolver.contentCandidates(from: extracted.pages),
            taskTitles: tasks.map(\.title), topicTitles: NotesBuilder.overviewTopicTitles(topics), keywords: keywords)

        var document = IndexedDocument(id: documentID, relativePath: relativePath, fileType: fileType, fingerprint: fingerprint,
                                       pageCount: extracted.pages.count, title: structured.title, usedOCR: extracted.usedOCR,
                                       keywords: keywords, topics: topics, analyzedAt: analyzedAt)
        document.displayTitle = resolution.title
        document.titleSource = resolution.source
        document.kind = kind
        document.sequenceNumber = DocumentKindClassifier.sequenceNumber(fileName: fileName, kind: kind)
        // Überblick mit dem endgültigen Titel neu formulieren (Notizen nennen den Titel bei Übungen).
        var finalNotes = notes
        if resolution.title != structured.title, kind.isPractice || kind == .organisational {
            finalNotes = NotesBuilder().build(NotesBuilder.Input(
                title: resolution.title, kind: kind, keywords: keywords, topics: topics, units: units,
                context: context, formulas: formulas, tasks: tasks))
        }
        document.notes = finalNotes
        return document
    }

    // MARK: Aufgaben (Übungen, Lösungen, Altklausuren)

    private func taskStructure(_ detected: [ExerciseStructurer.DetectedTask], context: RankingContext,
                               pageCount: Int) -> (topics: [Topic], tasks: [ExerciseTask]) {
        let units = context.units
        let lastPage = max(0, pageCount - 1)
        var topics: [Topic] = []
        var tasks: [ExerciseTask] = []
        for (k, task) in detected.enumerated() {
            let end = k + 1 < detected.count ? detected[k + 1].position : TextPosition(page: Int.max, line: 0)
            let ids = units.indices.filter { units[$0].position >= task.position && units[$0].position < end }
            let title = ExerciseStructurer.isTitle(task.rawTitle)
                ? task.rawTitle
                : context.topTerms(in: ids, limit: 2).joined(separator: " · ")

            var subtopics: [Topic] = []
            for (p, part) in task.parts.enumerated() {
                let partEnd = p + 1 < task.parts.count ? task.parts[p + 1].position : end
                let partIDs = ids.filter { units[$0].position >= part.position && units[$0].position < partEnd }
                let (points, _) = context.selectKeyPoints(partIDs)
                let partLast = partIDs.last.map { units[$0].position.page } ?? part.position.page
                subtopics.append(Topic(title: "\(part.letter)) " + Self.shortened(part.text, words: 9), level: 1,
                                       documentID: context.documentID, pageIndex: part.position.page, keyPoints: points,
                                       subtopics: [], endPageIndex: min(max(partLast, part.position.page), lastPage)))
            }
            let ownIDs = task.parts.first.map { first in ids.filter { units[$0].position < first.position } } ?? ids
            let (points, summary) = context.selectKeyPoints(ownIDs)
            var keyPoints = points
            if let summary { keyPoints.insert(summary, at: 0) }
            let lastUnitPage = ids.last.map { units[$0].position.page } ?? task.position.page
            let endPage = min(max(lastUnitPage, task.position.page, subtopics.compactMap(\.endPageIndex).max() ?? 0), lastPage)
            let topicTitle = title.isEmpty ? "Aufgabe \(task.number)" : "Aufgabe \(task.number): \(title)"
            topics.append(Topic(title: topicTitle, level: 0, documentID: context.documentID, pageIndex: task.position.page,
                                keyPoints: keyPoints, subtopics: subtopics, endPageIndex: endPage))
            tasks.append(ExerciseTask(number: task.number, title: title, pageIndex: task.position.page, endPageIndex: endPage,
                                      parts: task.parts.map(\.letter), points: task.points,
                                      keywords: context.topTerms(in: ids, limit: 4)))
        }
        return (topics, tasks)
    }

    static func shortened(_ text: String, words: Int) -> String {
        let parts = text.split(separator: " ")
        guard parts.count > words else { return text }
        return parts.prefix(words).joined(separator: " ") + " …"
    }

    // MARK: Themenbaum

    private struct Node {
        var heading: DetectedHeading
        var unitIDs: [Int]
        var children: [Node] = []
    }

    private func buildTopics(structured: StructuredDocument, context: RankingContext, pageCount: Int) -> [Topic] {
        var headings = structured.headings
        guard !headings.isEmpty else { return [] }
        let units = structured.units

        // Inhalt vor der ersten Überschrift → „Einleitung“, wenn er substanziell ist.
        let firstPosition = headings[0].position
        let leading = units.indices.filter { units[$0].position < firstPosition }
        if leading.count >= 3 {
            headings.insert(DetectedHeading(title: "Einleitung", level: headings.map(\.level).min() ?? 0,
                                            position: units[leading[0]].position, isIgnored: false), at: 0)
        }

        // Einheiten den Überschriften zuordnen (bis zur nächsten Überschrift, egal welcher Ebene).
        var spans = Array(repeating: [Int](), count: headings.count)
        var h = 0
        for (i, unit) in units.enumerated() {
            while h + 1 < headings.count, headings[h + 1].position <= unit.position { h += 1 }
            if headings[h].position <= unit.position { spans[h].append(i) }
        }

        // Baum über einen Stapel aufbauen; ignorierte Überschriften beenden nur den Abschnitt.
        var roots: [Node] = []
        var stack: [Node] = []
        func popTo(level: Int) {
            while let top = stack.last, top.heading.level >= level {
                stack.removeLast()
                if stack.isEmpty { roots.append(top) } else { stack[stack.count - 1].children.append(top) }
            }
        }
        for (index, heading) in headings.enumerated() {
            if heading.isIgnored {
                continue
            }
            popTo(level: heading.level)
            stack.append(Node(heading: heading, unitIDs: spans[index]))
        }
        popTo(level: Int.min)
        return roots.map { topic(from: $0, context: context, pageCount: pageCount) }
    }

    private func topic(from node: Node, context: RankingContext, pageCount: Int) -> Topic {
        let children = node.children.map { topic(from: $0, context: context, pageCount: pageCount) }
        let (points, summary) = context.selectKeyPoints(node.unitIDs)
        var keyPoints = points
        if let summary { keyPoints.insert(summary, at: 0) }
        let lastUnitPage = node.unitIDs.last.map { context.units[$0].position.page } ?? node.heading.position.page
        let endPage = max(lastUnitPage, children.compactMap(\.endPageIndex).max() ?? 0, node.heading.position.page)
        return Topic(title: node.heading.title, level: node.heading.level, documentID: context.documentID,
                     pageIndex: node.heading.position.page, keyPoints: keyPoints, subtopics: children,
                     endPageIndex: min(endPage, max(0, pageCount - 1)))
    }

    /// Ohne erkennbare Überschriften: Seitenabschnitte bilden, benannt nach ihren Schlüsselbegriffen.
    private func fallbackTopics(context: RankingContext, pageCount: Int, title: String) -> [Topic] {
        let units = context.units
        if pageCount <= 2 {
            let (points, summary) = context.selectKeyPoints(Array(units.indices))
            return [Topic(title: title, level: 0, documentID: context.documentID, pageIndex: 0,
                          keyPoints: (summary.map { [$0] } ?? []) + points, subtopics: [],
                          endPageIndex: max(0, pageCount - 1))]
        }
        let chunkSize = max(1, Int((Double(pageCount) / 10).rounded(.up)))
        let grouped = Dictionary(grouping: units.indices) { units[$0].position.page / chunkSize }
        return grouped.keys.sorted().compactMap { chunk -> Topic? in
            guard let ids = grouped[chunk], !ids.isEmpty else { return nil }
            let first = chunk * chunkSize, last = min(pageCount - 1, first + chunkSize - 1)
            let (points, summary) = context.selectKeyPoints(ids)
            let terms = context.topTerms(in: ids, limit: 2)
            let pages = first == last ? "Seite \(first + 1)" : "Seiten \(first + 1)–\(last + 1)"
            return Topic(title: terms.isEmpty ? pages : terms.joined(separator: " · "), level: 0,
                         documentID: context.documentID, pageIndex: first,
                         keyPoints: (summary.map { [$0] } ?? []) + points, subtopics: [], endPageIndex: last)
        }
    }

    // MARK: Schlüsselbegriffe

    /// Häufigste Schreibweise je Begriff (für die Anzeige, z. B. „Sensoren“ statt „sensor“).
    static func surfaceForms(_ tokens: [[WordToken]]) -> [String: String] {
        var counts: [String: [String: Int]] = [:]
        for unit in tokens { for token in unit where token.isCandidate { counts[token.term, default: [:]][token.surface, default: 0] += 1 } }
        return counts.mapValues { forms in
            forms.max { a, b in
                a.value < b.value || (a.value == b.value && (a.key.first?.isUppercase == false && b.key.first?.isUppercase == true))
            }?.key ?? ""
        }
    }

    /// Top-Begriffe plus Mehrwort-Begriffe („neuronales Netz“), die mindestens zweimal vorkommen.
    static func keywords(ranking: [(term: String, score: Double)], tokens: [[WordToken]],
                         surfaces: [String: String], limit: Int) -> [String] {
        let top = Dictionary(ranking.prefix(40).map { ($0.term, $0.score) }, uniquingKeysWith: max)
        var phraseCounts: [String: (count: Int, score: Double, surface: String, parts: [String])] = [:]
        for unit in tokens {
            guard unit.count >= 2 else { continue }
            for i in 0..<(unit.count - 1) {
                let a = unit[i], b = unit[i + 1]
                guard a.isCandidate, b.isCandidate, b.isNoun, let sa = top[a.term], let sb = top[b.term] else { continue }
                let key = a.term + " " + b.term
                let surface = a.surface + " " + b.surface
                let existing = phraseCounts[key]
                phraseCounts[key] = (count: (existing?.count ?? 0) + 1, score: (sa + sb) / 2 * 1.1,
                                     surface: existing?.surface ?? surface, parts: [a.term, b.term])
            }
        }
        var entries: [(text: String, score: Double, covers: [String])] = phraseCounts.values
            .filter { $0.count >= 2 }
            .map { (text: $0.surface, score: $0.score, covers: $0.parts) }
        entries += ranking.prefix(40).compactMap { item -> (text: String, score: Double, covers: [String])? in
            guard let surface = surfaces[item.term], !surface.isEmpty else { return nil }
            return (text: surface, score: item.score, covers: [item.term])
        }
        entries.sort { $0.score > $1.score || ($0.score == $1.score && $0.text < $1.text) }
        var result: [String] = []
        var seen = Set<String>()
        for entry in entries where result.count < limit {
            let key = entry.text.lowercased()
            guard !seen.contains(key), !TermNoise.isNoiseTerm(entry.text) else { continue }
            // Einzelbegriff überspringen, wenn er schon in einem gewählten Mehrwort-Begriff steckt.
            if entry.covers.count == 1, result.contains(where: { $0.lowercased().split(separator: " ").contains(Substring(key)) }) { continue }
            seen.insert(key)
            result.append(entry.text)
        }
        return result
    }
}

/// Gemeinsamer Kontext für die Stichpunkt-Auswahl innerhalb eines Dokuments.
struct RankingContext: Sendable {
    var units: [ContentUnit]
    var tokens: [[WordToken]]
    var vectors: [TermVector]
    var keywordScore: [String: Double]
    var surfaces: [String: String]
    var documentID: UUID
    var maxLength: Int

    /// Wählt die wichtigsten Stichpunkte eines Abschnitts aus und liefert optional eine Kurz-Zusammenfassung.
    /// Ergebnis in Lesereihenfolge, Scores auf 0…1 normiert.
    func selectKeyPoints(_ unitIDs: [Int]) -> (points: [KeyPoint], summary: KeyPoint?) {
        guard !unitIDs.isEmpty else { return ([], nil) }
        var pool = unitIDs
        // Große Abschnitte vorfiltern (TextRank ist O(n²)).
        if pool.count > 80 {
            pool = Array(pool.sorted { coverage($0) > coverage($1) }.prefix(80)).sorted()
        }
        let ranks = Ranking.sentenceTextRank(pool.map { vectors[$0] })
        let maxCoverage = max(pool.map(coverage).max() ?? 1, 0.0001)
        var scored: [(id: Int, score: Double)] = pool.enumerated().map { k, id -> (id: Int, score: Double) in
            let text = units[id].text
            let words = text.split(separator: " ").count
            var score = ranks[k] * 0.65 + coverage(id) / maxCoverage * 0.35 + KeyPointClassifier.bonus(for: text)
            if words < 5 { score *= 0.6 }
            if words > 45 { score *= 0.75 }
            return (id: id, score: score)
        }
        scored.sort { $0.score > $1.score || ($0.score == $1.score && $0.id < $1.id) }

        let n = unitIDs.count
        let target = n <= 4 ? n : min(8, max(3, Int((Double(n).squareRoot() * 1.6).rounded())))

        var summary: KeyPoint?
        if n >= 6 {
            let sentences = scored.filter { s in
                let text = units[s.id].text
                return text.split(separator: " ").count >= 8 && KeyPointClassifier.kind(of: text) == .keyPoint
            }.prefix(2)
            if !sentences.isEmpty {
                let ordered = sentences.sorted { $0.id < $1.id }
                let text = ordered.map { units[$0.id].text }.joined(separator: " ")
                summary = KeyPoint(text: truncate(text, to: maxLength * 2), kind: .summary,
                                   pageIndex: units[ordered[0].id].position.page, score: 1)
                let used = Set(ordered.map(\.id))
                scored.removeAll { used.contains($0.id) }
            }
        }

        var chosen: [(id: Int, score: Double)] = []
        func isDuplicate(_ id: Int) -> Bool {
            chosen.contains { Ranking.cosine(vectors[$0.id], vectors[id]) > 0.85 || units[$0.id].text == units[id].text }
        }
        // Bis zu zwei Definitionen garantieren.
        for entry in scored where chosen.count < 2 && KeyPointClassifier.isDefinition(units[entry.id].text) && !isDuplicate(entry.id) {
            chosen.append(entry)
        }
        for entry in scored where chosen.count < target && !chosen.contains(where: { $0.id == entry.id }) && !isDuplicate(entry.id) {
            chosen.append(entry)
        }
        let top = max(chosen.map(\.score).max() ?? 1, 0.0001)
        let points = chosen.sorted { units[$0.id].position < units[$1.id].position }.map { entry in
            let text = units[entry.id].text
            return KeyPoint(text: truncate(text, to: maxLength), kind: KeyPointClassifier.kind(of: text),
                            pageIndex: units[entry.id].position.page, score: min(1, entry.score / top))
        }
        return (points, summary)
    }

    /// Anteil wichtiger Begriffe in einer Einheit (TF-IDF-gewichtete Schlüsselbegriff-Abdeckung).
    func coverage(_ id: Int) -> Double {
        let terms = tokens[id].filter(\.isCandidate).map(\.term)
        guard !terms.isEmpty else { return 0 }
        let sum = Set(terms).reduce(0.0) { $0 + (keywordScore[$1] ?? 0) }
        return sum / Double(terms.count).squareRoot()
    }

    /// Wichtigste Begriffe innerhalb einiger Einheiten (für Abschnittstitel ohne Überschrift).
    func topTerms(in ids: [Int], limit: Int) -> [String] {
        var score: [String: Double] = [:]
        for id in ids {
            for token in tokens[id] where token.isCandidate && token.isNoun {
                score[token.term, default: 0] += (keywordScore[token.term] ?? 0) + 0.01
            }
        }
        return score.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }
            .prefix(limit)
            .compactMap { surfaces[$0.key] }
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
    }

    func truncate(_ text: String, to length: Int) -> String {
        guard text.count > length else { return text }
        let cut = text.prefix(length)
        let boundary = cut.lastIndex(of: " ") ?? cut.endIndex
        return String(cut[..<boundary]) + " …"
    }
}
