import Foundation

/// Klausurvorbereitung eines Moduls, zusammengesetzt aus den Lernnotizen aller Dateien.
/// Wächst automatisch mit jeder neuen Datei (wird bei jeder Analyse neu berechnet; rein, testbar).
struct StudyGuide: Sendable {
    struct DocumentRef: Sendable, Hashable {
        var id: UUID
        var relativePath: String
        var title: String
        var kind: DocumentKind
        var fileType: DocumentFileType
    }

    struct Chapter: Identifiable, Sendable {
        var id: UUID
        var number: Int?
        var title: String
        var kind: DocumentKind?
        var documents: [ChapterDocument]
    }

    struct ChapterDocument: Identifiable, Sendable {
        var id: UUID { ref.id }
        var ref: DocumentRef
        var overview: String
        var digests: [TopicDigest]
        var importantPoints: [KeyPoint]
        var topics: [Topic]
        var pageCount: Int
    }

    struct FormulaItem: Identifiable, Sendable {
        var id: UUID { formula.id }
        var formula: FormulaEntry
        var document: DocumentRef
        var chapterTitle: String
    }

    struct GlossaryItem: Identifiable, Sendable {
        var id: UUID { definition.id }
        var definition: DefinitionEntry
        var document: DocumentRef
        /// Weitere Dateien, die denselben Begriff definieren.
        var alsoIn: Int
    }

    struct FocusTopic: Identifiable, Sendable {
        var id: String { key }
        var key: String
        var term: String
        var score: Double
        var lectureCount: Int
        var practiceCount: Int
        var examCount: Int
        var hinted: Bool
        var documentIDs: [UUID]
    }

    struct PracticeSheet: Identifiable, Sendable {
        var id: UUID { document.id }
        var document: DocumentRef
        var number: Int?
        var tasks: [ExerciseTask]
        /// Passende Vorlesung (über gemeinsame Schlüsselbegriffe).
        var relatedChapter: String?
        var relatedDocumentID: UUID?
    }

    struct Hint: Identifiable, Sendable {
        var id: UUID { point.id }
        var point: KeyPoint
        var document: DocumentRef
    }

    struct Flashcard: Identifiable, Sendable, Hashable {
        enum Kind: String, Sendable { case definition, formula }
        var id: String
        var kind: Kind
        var front: String
        var back: String
        var detail: String?
        var documentID: UUID
        var pageIndex: Int
        var source: String
    }

    var moduleName: String
    var overview: String
    var lectureCount: Int
    var practiceCount: Int
    var examCount: Int
    var chapters: [Chapter]
    var formulas: [FormulaItem]
    var glossary: [GlossaryItem]
    var focus: [FocusTopic]
    var practice: [PracticeSheet]
    var hints: [Hint]
    var flashcards: [Flashcard]

    var isEmpty: Bool { chapters.isEmpty }

    /// Eintrag im automatischen Inhaltsverzeichnis (Kapitel → Datei → Themen mit Seite).
    struct ContentEntry: Identifiable, Sendable {
        var id: UUID
        var title: String
        var documentID: UUID
        var pageIndex: Int?
        var topics: [Topic]
    }

    struct ContentChapter: Identifiable, Sendable {
        var id: UUID
        var title: String
        var kind: DocumentKind?
        var entries: [ContentEntry]
    }

    /// Inhaltsverzeichnis des ganzen Moduls: nummerierte Kapitel, je Datei die Themen oberster Ebene.
    var contents: [ContentChapter] {
        chapters.map { chapter in
            ContentChapter(
                id: chapter.id, title: ModuleOutline.numbered(chapter.title, number: chapter.number), kind: chapter.kind,
                entries: chapter.documents.map { document in
                    ContentEntry(id: document.ref.id, title: document.ref.title, documentID: document.ref.id,
                                 pageIndex: nil, topics: document.topics)
                })
        }
    }

    // MARK: Aufbau

    /// `useAI`: KI-Fassung (Überblick, Stichpunkte, Begriffe der lokalen KI) verwenden, falls vorhanden.
    static func make(from rawIndex: ModuleIndex, moduleName: String, useAI: Bool = true) -> StudyGuide {
        var index = rawIndex
        if useAI { index.documents = rawIndex.documents.map(\.withoutRawFindings) }
        let sections = ModuleOutline.sections(for: index)
        let byID = Dictionary(index.documents.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func ref(_ d: IndexedDocument) -> DocumentRef {
            DocumentRef(id: d.id, relativePath: d.relativePath, title: ModuleOutline.labeledTitle(of: d),
                        kind: d.resolvedKind, fileType: d.fileType)
        }

        var chapters: [Chapter] = []
        var chapterOf: [UUID: String] = [:]
        for section in sections {
            let docs = section.documentIDs.compactMap { byID[$0] }
            for d in docs { chapterOf[d.id] = section.number.map { "VL \($0): \(section.title)" } ?? section.title }
            chapters.append(Chapter(
                id: section.id, number: section.number, title: section.title, kind: section.kind,
                documents: docs.map { d in
                    let notes = d.notes ?? .empty
                    let ai = useAI && notes.aiRefinedAt != nil
                    return ChapterDocument(ref: ref(d), overview: ai ? notes.bestOverview : notes.overview,
                                           digests: ai ? notes.digests : notes.digests.map { var x = $0; x.aiSummary = nil; return x },
                                           importantPoints: ai ? (notes.aiKeyPoints ?? notes.importantPoints) : notes.importantPoints,
                                           topics: d.topics, pageCount: d.pageCount)
                }))
        }
        let orderedDocs = sections.flatMap { $0.documentIDs.compactMap { byID[$0] } }

        // Formelsammlung (über das Modul dedupliziert, in Kapitel-Reihenfolge).
        var formulas: [FormulaItem] = []
        var seenFormulas = Set<String>()
        for d in orderedDocs {
            for f in DocumentNotes.mergedFormulas(ai: useAI ? d.notes?.aiFormulas : nil, base: d.notes?.formulas ?? []) where seenFormulas.insert(FormulaExtractor.normalizedKey(f.expression)).inserted {
                formulas.append(FormulaItem(formula: f, document: ref(d), chapterTitle: chapterOf[d.id] ?? ""))
            }
        }

        // Begriffe (alphabetisch, gleicher Begriff einmal – aus der Vorlesung bevorzugt).
        var glossaryByKey: [String: GlossaryItem] = [:]
        for d in orderedDocs {
            let defs = DocumentNotes.mergedTerms(ai: useAI ? d.notes?.aiTerms : nil, base: d.notes?.definitions ?? [])
            for def in defs where !TermNoise.isNoiseTerm(def.term) { // alte Indizes können „Abb. 1“ & Co. enthalten
                let key = ModuleOutline.normalize(def.term)
                if var existing = glossaryByKey[key] {
                    existing.alsoIn += 1
                    glossaryByKey[key] = existing
                } else {
                    glossaryByKey[key] = GlossaryItem(definition: def, document: ref(d), alsoIn: 0)
                }
            }
        }
        let glossary = glossaryByKey.values.sorted {
            $0.definition.term.localizedStandardCompare($1.definition.term) == .orderedAscending
        }

        let hints = orderedDocs.flatMap { d in (d.notes?.examHints ?? []).map { Hint(point: $0, document: ref(d)) } }
        let aiFocus = useAI ? orderedDocs.flatMap { $0.notes?.aiRefinedAt == nil ? [] : $0.notes?.aiExamFocus ?? [] } : []
        let focus = focusTopics(orderedDocs, hints: hints.map(\.point.text) + aiFocus, useAI: useAI)
        let practice = practiceSheets(orderedDocs, chapterOf: chapterOf, ref: ref)
        let flashcards = makeFlashcards(glossary: glossary, formulas: formulas)

        let lectures = orderedDocs.filter { [.lecture, .script, .other].contains($0.resolvedKind) }.count
        let practiceCount = orderedDocs.filter { $0.resolvedKind == .exercise }.count
        let exams = orderedDocs.filter { $0.resolvedKind == .exam }.count
        let overview = moduleOverview(name: moduleName, chapters: chapters, lectures: lectures, practice: practiceCount,
                                      exams: exams, focus: focus, formulas: formulas.count, terms: glossary.count)
        return StudyGuide(moduleName: moduleName, overview: overview, lectureCount: lectures, practiceCount: practiceCount,
                          examCount: exams, chapters: chapters, formulas: formulas, glossary: glossary, focus: focus,
                          practice: practice, hints: hints, flashcards: flashcards)
    }

    // MARK: Schwerpunkte

    /// Begriffe, die in mehreren Unterlagen vorkommen – besonders in Übungen und Altklausuren –
    /// oder ausdrücklich als klausurrelevant markiert sind.
    static func focusTopics(_ documents: [IndexedDocument], hints: [String], limit: Int = 12, useAI: Bool = false) -> [FocusTopic] {
        // Hat die KI Begriffe bestimmt, zählen nur diese (Fachbegriffe statt Einzelwörter wie „Elektrische“ oder „Back“).
        func words(_ s: String) -> String {
            ModuleOutline.normalize(s).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        }
        var vocabulary: [(words: String, term: String)] = []
        if useAI {
            var known = Set<String>()
            for t in documents.flatMap({ $0.notes?.aiRefinedAt == nil ? [] : $0.notes?.aiTerms ?? [] }) {
                let key = ModuleOutline.normalize(t.term)
                guard key.count >= 3, !TermNoise.isNoiseTerm(t.term), known.insert(key).inserted else { continue }
                vocabulary.append((words(t.term), t.term))
            }
        }
        func aiTerms(in d: IndexedDocument) -> [(String, Double)] {
            var parts = d.keywords
            if let n = d.notes {
                parts.append(n.aiOverview ?? "")
                parts += (n.aiKeyPoints ?? []).map(\.text)
                parts += (n.aiTerms ?? []).flatMap { [$0.term, $0.explanation] }
                parts += n.aiExamFocus ?? []
                parts += n.tasks.flatMap { [$0.title] + $0.keywords }
            }
            let text = " " + words(parts.joined(separator: " ")) + " "
            return vocabulary.filter { text.contains(" \($0.words) ") }.map { ($0.term, 1) }
        }
        struct Acc { var surface: String; var score = 0.0; var lecture = 0; var practice = 0; var exam = 0; var docs: [UUID] = [] }
        var acc: [String: Acc] = [:]
        for d in documents {
            let kind = d.resolvedKind
            let weight: Double = switch kind {
            case .exam: 3
            case .exercise, .solution: 2
            case .organisational: 0
            default: 1
            }
            guard weight > 0 else { continue }
            var terms: [(String, Double)]
            if vocabulary.isEmpty {
                terms = d.keywords.enumerated().map { ($0.element, 1 / Double($0.offset + 1).squareRoot()) }
                terms += (d.notes?.definitions ?? []).map { ($0.term, 0.6) }
                terms += (d.notes?.tasks ?? []).flatMap(\.keywords).map { ($0, 0.5) }
            } else {
                terms = aiTerms(in: d)
            }
            terms.removeAll { TermNoise.isNoiseTerm($0.0) }
            var seen = Set<String>()
            for (term, w) in terms {
                let key = ModuleOutline.normalize(term)
                guard key.count >= 3, seen.insert(key).inserted else { continue }
                var entry = acc[key] ?? Acc(surface: term)
                entry.score += weight * w
                switch kind {
                case .exam: entry.exam += 1
                case .exercise, .solution: entry.practice += 1
                default: entry.lecture += 1
                }
                entry.docs.append(d.id)
                acc[key] = entry
            }
        }
        let hintText = hints.map(ModuleOutline.normalize).joined(separator: " ")
        var result: [FocusTopic] = acc.compactMap { key, entry in
            let hinted = !hintText.isEmpty && hintText.contains(key)
            let spread = entry.docs.count
            guard spread >= 2 || entry.exam > 0 || hinted else { return nil }
            let kinds = [entry.lecture, entry.practice, entry.exam].filter { $0 > 0 }.count
            let score = entry.score * (1 + 0.35 * Double(kinds - 1)) + (hinted ? 2 : 0)
            return FocusTopic(key: key, term: entry.surface.prefix(1).uppercased() + entry.surface.dropFirst(), score: score,
                              lectureCount: entry.lecture, practiceCount: entry.practice, examCount: entry.exam,
                              hinted: hinted, documentIDs: entry.docs)
        }
        result.sort { $0.score > $1.score || ($0.score == $1.score && $0.term < $1.term) }
        // Teilbegriffe eines bereits gewählten Mehrwort-Begriffs überspringen.
        var chosen: [FocusTopic] = []
        for topic in result where chosen.count < limit {
            if chosen.contains(where: { $0.key.split(separator: " ").contains(Substring(topic.key)) }) { continue }
            chosen.append(topic)
        }
        return chosen
    }

    // MARK: Übungen

    static func practiceSheets(_ documents: [IndexedDocument], chapterOf: [UUID: String],
                               ref: (IndexedDocument) -> DocumentRef) -> [PracticeSheet] {
        let vectors = ModuleGrouper.keywordVectors(documents)
        let lectureIndices = documents.indices.filter { [.lecture, .script, .other].contains(documents[$0].resolvedKind) }
        return documents.indices.compactMap { i -> PracticeSheet? in
            let d = documents[i]
            guard d.resolvedKind.isPractice else { return nil }
            let best = lectureIndices.max { Ranking.cosine(vectors[i], vectors[$0]) < Ranking.cosine(vectors[i], vectors[$1]) }
            let related = best.flatMap { Ranking.cosine(vectors[i], vectors[$0]) > 0.08 ? documents[$0] : nil }
            return PracticeSheet(document: ref(d), number: d.sequenceNumber, tasks: d.notes?.tasks ?? [],
                                 relatedChapter: related.flatMap { chapterOf[$0.id] }, relatedDocumentID: related?.id)
        }
    }

    // MARK: Lernkarten

    static func makeFlashcards(glossary: [GlossaryItem], formulas: [FormulaItem]) -> [Flashcard] {
        var cards: [Flashcard] = glossary.map { item in
            Flashcard(id: "def|" + ModuleOutline.normalize(item.definition.term), kind: .definition,
                      front: item.definition.term, back: item.definition.explanation, detail: nil,
                      documentID: item.document.id, pageIndex: item.definition.pageIndex, source: item.document.title)
        }
        cards += formulas.compactMap { item in
            guard let label = item.formula.label else { return nil }
            return Flashcard(id: "f|" + FormulaExtractor.normalizedKey(item.formula.expression), kind: .formula,
                             front: label, back: item.formula.expression,
                             detail: item.formula.symbols.isEmpty ? nil : item.formula.symbols.joined(separator: "\n"),
                             documentID: item.document.id, pageIndex: item.formula.pageIndex, source: item.document.title)
        }
        return cards
    }

    /// Fällige Karten (neue zuerst nach Reihenfolge, dann nach Fälligkeit).
    static func dueCards(_ cards: [Flashcard], progress: StudyProgress, at date: Date) -> [Flashcard] {
        cards.filter { (progress.cards[$0.id] ?? CardState()).isDue(at: date) }
            .sorted { (progress.cards[$0.id]?.due ?? .distantPast) < (progress.cards[$1.id]?.due ?? .distantPast) }
    }

    // MARK: Fortschritt

    /// Anteil der Themen (oberste Ebene je Datei), die als verstanden markiert sind.
    func topicProgress(_ progress: StudyProgress) -> (understood: Int, review: Int, total: Int) {
        var understood = 0, review = 0, total = 0
        for chapter in chapters {
            for document in chapter.documents {
                for topic in document.topics {
                    total += 1
                    switch progress.status(documentPath: document.ref.relativePath, topicTitle: topic.title) {
                    case .understood: understood += 1
                    case .review: review += 1
                    case .new: break
                    }
                }
            }
        }
        return (understood, review, total)
    }

    // MARK: Text

    static func moduleOverview(name: String, chapters: [Chapter], lectures: Int, practice: Int, exams: Int,
                               focus: [FocusTopic], formulas: Int, terms: Int) -> String {
        var parts: [String] = []
        var counts: [String] = []
        if lectures > 0 { counts.append(lectures == 1 ? "1 Vorlesungsunterlage" : "\(lectures) Vorlesungsunterlagen") }
        if practice > 0 { counts.append(practice == 1 ? "1 Übungsblatt" : "\(practice) Übungsblätter") }
        if exams > 0 { counts.append(exams == 1 ? "1 Altklausur" : "\(exams) Altklausuren") }
        if !counts.isEmpty { parts.append("\(name) umfasst \(NotesBuilder.list(counts)).") }
        let titles = chapters.filter { $0.kind == nil && $0.title != ModuleOutline.otherFilesTitle
            && $0.title != ModuleGrouper.otherFilesTitle }.map(\.title)
        if !titles.isEmpty {
            let shown = Array(titles.prefix(8))
            parts.append("Inhalte: \(NotesBuilder.list(shown))" + (titles.count > shown.count ? " u. a." : "."))
        }
        if !focus.isEmpty {
            parts.append("Klausur-Schwerpunkte: \(NotesBuilder.list(focus.prefix(5).map(\.term))).")
        }
        var collected: [String] = []
        if formulas > 0 { collected.append(formulas == 1 ? "1 Formel" : "\(formulas) Formeln") }
        if terms > 0 { collected.append(terms == 1 ? "1 Begriff" : "\(terms) Begriffe") }
        if !collected.isEmpty { parts.append("Gesammelt: \(NotesBuilder.list(collected)).") }
        return parts.joined(separator: " ")
    }
}
