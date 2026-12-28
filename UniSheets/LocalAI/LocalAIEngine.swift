import Foundation

/// Führt die KI-Aufgaben mit einem lokalen Server aus (Ollama / OpenAI-kompatibel).
/// Spiegel: `refineDocument`, `explain`, `generateCards` in `windows/src/main/ai-service.ts`.
struct LocalAIEngine: Sendable {
    var settings: LocalAISettings
    /// Zeitlimit je Anfrage; der Nachtlauf erlaubt großen Modellen deutlich mehr.
    var timeout: TimeInterval = 300
    /// Zwischenstand der Datei, damit ein unterbrochener Lauf dort weitermacht.
    var journal: ReplyJournal?
    var client: LocalAIClient {
        var c = LocalAIClient(settings: settings)
        c.timeout = timeout
        c.journal = journal
        return c
    }

    static func title(of doc: IndexedDocument) -> String {
        doc.displayTitle ?? (doc.title.isEmpty ? (doc.relativePath as NSString).lastPathComponent : doc.title)
    }

    /// Eine Datei auswerten: Abschnitte (mit Seitenbildern) → Kurzfassungen, Stichpunkte, Begriffe → Überblick.
    /// Markierungen und Kommentare (`annotations`) gehen als Hinweise mit.
    func refine(_ doc: IndexedDocument, fileURL: URL, depth: LocalAIPrompts.Depth = .standard,
                annotations: DocAnnotations = DocAnnotations()) async throws -> IndexedDocument {
        let client = self.client
        let tuning = settings.tuning
        let vision = await client.supportsVision()
        let specs = LocalAIRefinement.sectionSpecs(doc)
        let type = doc.fileType
        let src = await Task.detached(priority: .utility) {
            AISourceLoader.load(fileURL, type: type, sections: specs, vision: vision, tuning: tuning)
        }.value
        let title = Self.title(of: doc)
        let kind = doc.resolvedKind
        let batches = AnnotationHints.attach(annotations, to: src.batches)
        let sections = batches.flatMap(\.sections)

        if type == .image {
            let images = src.images[0].map { [$0] } ?? []
            let r = LocalAIPrompts.parseImage(try await client.chat(AIChatRequest(
                system: LocalAIPrompts.system, prompt: LocalAIPrompts.imagePrompt(fileTitle: title, ocrText: src.ocrText, hints: sections.first?.hints ?? ""),
                images: images, schema: LocalAIPrompts.imageSchema, maxTokens: 1_200)))
            let result = LocalAIPrompts.NotesResult(summaries: [r.overview], keyPoints: r.keyPoints.filter { !TermNoise.isNoiseLine($0) }.map { ($0, 0) },
                                                    terms: r.terms.map { ($0.term, $0.explanation, 0) })
            var refined = LocalAIRefinement.apply(.init(sections: sections, results: [result], overview: r.overview, examFocus: [], model: settings.model), to: doc)
            refined.notes?.aiDepth = depth == .deep ? "deep" : nil
            refined.notes?.aiAnnotationKeys = AnnotationHints.keys(annotations)
            return refined
        }

        var results: [LocalAIPrompts.NotesResult] = []
        // Passt die Unterlage in einen Aufruf, kommt der Überblick gleich mit (eine Anfrage weniger, deutlich schneller).
        let single = batches.count == 1
        var overview: String?, focus: [String] = []
        for (i, batch) in batches.enumerated() {
            try Task.checkCancellation()
            let images = batch.imagePages.compactMap { src.images[$0] }
            let text = try await client.chat(AIChatRequest(
                system: LocalAIPrompts.system,
                prompt: LocalAIPrompts.notesPrompt(documentTitle: title, kind: kind, batch: batch, part: i + 1, parts: batches.count,
                                                   withOverview: single, depth: depth),
                images: images, schema: single ? LocalAIPrompts.notesOverviewSchema : LocalAIPrompts.notesSchema,
                maxTokens: (single ? 3_000 : 2_400) * (depth == .deep ? 2 : 1)))
            results.append(AIGrounding(batch).notes(LocalAIPrompts.parseNotes(text, batch: batch)))
            if single {
                let o = LocalAIPrompts.parseOverview(text)
                overview = o.overview
                focus = o.examFocus
            }
        }
        let all = results.flatMap(\.summaries)
        let summaries = sections.enumerated().compactMap { i, s in i < all.count ? all[i].map { (title: s.title, summary: $0) } : nil }
        if !single, !summaries.isEmpty {
            try Task.checkCancellation()
            let o = LocalAIPrompts.parseOverview(try await client.chat(AIChatRequest(
                system: LocalAIPrompts.system, prompt: LocalAIPrompts.overviewPrompt(documentTitle: title, kind: kind, summaries: summaries, depth: depth),
                schema: LocalAIPrompts.overviewSchema, maxTokens: depth == .deep ? 1_600 : 900)))
            overview = o.overview
            focus = o.examFocus
        }
        var refined = LocalAIRefinement.apply(.init(sections: sections, results: results, overview: overview, examFocus: focus, model: settings.model), to: doc)
        refined.notes?.aiDepth = depth == .deep ? "deep" : nil
        refined.notes?.aiAnnotationKeys = AnnotationHints.keys(annotations)
        return refined
    }

    /// Neue Markierungen/Kommentare in einer schon ausgewerteten Datei: nur die betroffenen Seiten ansehen und anhängen,
    /// was dazu fehlt (Stichpunkte, Begriffe und – falls es vorbereitete Karten gibt – Karten).
    func supplement(_ doc: IndexedDocument, fileURL: URL, moduleTitle: String, annotations: DocAnnotations) async throws -> IndexedDocument {
        let client = self.client
        let tuning = settings.tuning
        let vision = await client.supportsVision()
        let specs = LocalAIRefinement.supplementSpecs(doc, newKeys: AnnotationHints.newKeys(doc, annotations))
        let type = doc.fileType
        let src = await Task.detached(priority: .utility) {
            AISourceLoader.load(fileURL, type: type, sections: specs, vision: vision, tuning: tuning)
        }.value
        let title = Self.title(of: doc)
        var results: [LocalAIPrompts.NotesResult] = []
        var cards: [LocalAIPrompts.AICard] = []
        for batch in AnnotationHints.attach(annotations, to: src.batches) {
            try Task.checkCancellation()
            let images = batch.imagePages.compactMap { src.images[$0] }
            let pages = Set(batch.sections.map(\.firstPage))
            // Vorhandene Stichpunkte der betroffenen Themen nennen.
            let touched = LocalAIRefinement.sectionSpecs(doc).filter { s in pages.contains { s.firstPage <= $0 && $0 <= s.lastPage } }
            func near(_ page: Int) -> Bool { pages.contains(page) || touched.contains { $0.firstPage <= page && page <= $0.lastPage } }
            let existing = (doc.notes?.aiKeyPoints ?? []).filter { near($0.pageIndex) }.map(\.text)
            let text = try await client.chat(AIChatRequest(
                system: LocalAIPrompts.system,
                prompt: LocalAIPrompts.supplementPrompt(documentTitle: title, kind: doc.resolvedKind, batch: batch, existing: existing),
                images: images, schema: LocalAIPrompts.notesSchema, maxTokens: 2_000))
            results.append(AIGrounding(batch).notes(LocalAIPrompts.parseNotes(text, batch: batch)))
            guard let prepared = doc.notes?.aiCards else { continue }
            try Task.checkCancellation()
            let fronts = prepared.filter { near($0.pageIndex) }.map(\.front) + cards.map(\.front)
            let reply = try await client.chat(AIChatRequest(
                system: LocalAIPrompts.system,
                prompt: LocalAIPrompts.cardsPrompt(moduleTitle: moduleTitle, documentTitle: title, batch: batch, count: batch.sections.count, focus: nil,
                                                   existingFronts: fronts, depth: .deep),
                images: images, schema: LocalAIPrompts.cardsSchema, maxTokens: 3_000, temperature: 0.3))
            cards += AIGrounding(batch).cards(LocalAIPrompts.parseCards(reply, batch: batch))
        }
        return LocalAIRefinement.supplement(doc, results: results, cards: cards, annotationKeys: AnnotationHints.keys(annotations))
    }

    /// Kartenzahl, die der Nachtlauf je Datei vorbereitet (nach Umfang).
    static func preparedCardCount(_ doc: IndexedDocument) -> Int { min(40, max(6, Int((Double(doc.pageCount) * 0.9).rounded()))) }

    /// Nachtlauf: ausführliche Lernkarten einer Datei vorbereiten (landen in `notes.aiCards`, nicht im Stapel).
    func prepareCards(for doc: IndexedDocument, fileURL: URL, moduleTitle: String, annotations: DocAnnotations = DocAnnotations()) async throws -> [LocalAIPrompts.AICard] {
        try await cards(for: doc, fileURL: fileURL, moduleTitle: moduleTitle, wanted: Self.preparedCardCount(doc), focus: nil,
                        existingFronts: [], depth: .deep, usePrepared: false, annotations: annotations).map(\.card)
    }

    /// Erklärung zu einem Thema (Fließtext).
    /// `fileURL`/`type`: Mit Bildverständnis gehen Seiten des Themas mit Abbildungen, Diagrammen oder Scans als Bild mit.
    func explain(topic: Topic, sourceText: String, fileURL: URL? = nil, type: DocumentFileType = .pdf,
                 annotations: DocAnnotations = DocAnnotations()) async throws -> String {
        var images: [Data] = []
        var pages: [Int] = []
        if let fileURL, await client.supportsVision() {
            let tuning = settings.tuning
            let first = topic.pageIndex, last = max(topic.pageIndex, topic.endPageIndex ?? topic.pageIndex)
            let spec = LocalAIRefinement.SectionSpec(title: topic.title, firstPage: first, lastPage: last, topicID: topic.id)
            let src = await Task.detached(priority: .userInitiated) {
                AISourceLoader.load(fileURL, type: type, sections: [spec], vision: true, tuning: tuning)
            }.value
            pages = src.batches.flatMap(\.imagePages).prefix(tuning.imagesPerCall).map { $0 }
            images = pages.compactMap { src.images[$0] }
        }
        let text = try await client.chat(AIChatRequest(
            system: LocalAIPrompts.systemPlain,
            prompt: LocalAIPrompts.explanationPrompt(topicTitle: topic.title, keyPoints: topic.keyPoints.map(\.text), sourceText: sourceText,
                                                     imagePages: images.isEmpty ? [] : pages,
                                                     hints: AnnotationHints.text(AnnotationHints.hints(annotations), pages: topic.pageIndex...max(topic.pageIndex, topic.endPageIndex ?? topic.pageIndex))),
            images: images, maxTokens: 600))
        return LocalAIPrompts.tidy(text, max: 1_600)
    }

    /// Karte samt Herkunft.
    struct GeneratedCard: Sendable, Equatable {
        var card: LocalAIPrompts.AICard
        var documentPath: String
        var documentTitle: String
    }

    /// Lernkarten aus einer Datei. `wanted` = ungefähre Anzahl (sonst nach Seitenzahl).
    /// Liegen vorbereitete Karten aus dem Nachtlauf vor (und kein Schwerpunkt), kommen sie ohne Wartezeit zurück.
    func cards(for doc: IndexedDocument, fileURL: URL, moduleTitle: String, wanted: Int?, focus: String?, existingFronts: [String],
               depth: LocalAIPrompts.Depth = .standard, usePrepared: Bool = true, annotations: DocAnnotations = DocAnnotations()) async throws -> [GeneratedCard] {
        if usePrepared, (focus ?? "").trimmingCharacters(in: .whitespaces).isEmpty,
           let fresh = Self.unusedPrepared(doc, existingFronts: existingFronts), !fresh.isEmpty {
            return fresh.prefix(wanted ?? fresh.count).map { GeneratedCard(card: $0, documentPath: doc.relativePath, documentTitle: Self.title(of: doc)) }
        }
        let client = self.client
        let tuning = settings.tuning
        let vision = await client.supportsVision()
        let specs = LocalAIRefinement.sectionSpecs(doc)
        let type = doc.fileType
        let src = await Task.detached(priority: .userInitiated) {
            AISourceLoader.load(fileURL, type: type, sections: specs, vision: vision, tuning: tuning)
        }.value
        let target = wanted ?? min(30, max(4, Int((Double(doc.pageCount) * 0.6).rounded())))
        let totalSections = max(1, src.batches.reduce(0) { $0 + $1.sections.count })
        var fronts = existingFronts
        var out: [GeneratedCard] = []
        let title = Self.title(of: doc)
        for batch in AnnotationHints.attach(annotations, to: src.batches) {
            try Task.checkCancellation()
            let share = max(2, Int((Double(target) * Double(batch.sections.count) / Double(totalSections)).rounded()))
            let images = batch.imagePages.compactMap { src.images[$0] }
            let text = try await client.chat(AIChatRequest(
                system: LocalAIPrompts.system,
                prompt: LocalAIPrompts.cardsPrompt(moduleTitle: moduleTitle, documentTitle: title, batch: batch, count: share, focus: focus,
                                                   existingFronts: fronts, depth: depth),
                images: images, schema: LocalAIPrompts.cardsSchema, maxTokens: depth == .deep ? 6_000 : 3_000, temperature: 0.3))
            for c in AIGrounding(batch).cards(LocalAIPrompts.parseCards(text, batch: batch)) {
                out.append(GeneratedCard(card: c, documentPath: doc.relativePath, documentTitle: title))
                fronts.append(c.front)
            }
        }
        return out
    }

    /// Vorbereitete Karten, deren Frage es noch nicht gibt (nil = keine vorbereitet).
    static func unusedPrepared(_ doc: IndexedDocument, existingFronts: [String]) -> [LocalAIPrompts.AICard]? {
        guard let prepared = doc.notes?.aiCards, !prepared.isEmpty else { return nil }
        let known = Set(existingFronts.map { CardQuality.genKey("ai", $0) })
        return prepared.filter { !known.contains(CardQuality.genKey("ai", $0.front)) }
    }
}
