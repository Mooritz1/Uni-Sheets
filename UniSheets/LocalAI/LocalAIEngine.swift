import Foundation

/// Führt die KI-Aufgaben mit einem lokalen Server aus (Ollama / OpenAI-kompatibel).
/// Spiegel: `refineDocument`, `explain`, `generateCards` in `windows/src/main/ai-service.ts`.
struct LocalAIEngine: Sendable {
    var settings: LocalAISettings
    var client: LocalAIClient { LocalAIClient(settings: settings) }

    static func title(of doc: IndexedDocument) -> String {
        doc.displayTitle ?? (doc.title.isEmpty ? (doc.relativePath as NSString).lastPathComponent : doc.title)
    }

    /// Eine Datei auswerten: Abschnitte (mit Seitenbildern) → Kurzfassungen, Stichpunkte, Begriffe → Überblick.
    func refine(_ doc: IndexedDocument, fileURL: URL) async throws -> IndexedDocument {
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
        let sections = src.batches.flatMap(\.sections)

        if type == .image {
            let images = src.images[0].map { [$0] } ?? []
            let r = LocalAIPrompts.parseImage(try await client.chat(AIChatRequest(
                system: LocalAIPrompts.system, prompt: LocalAIPrompts.imagePrompt(fileTitle: title, ocrText: src.ocrText),
                images: images, schema: LocalAIPrompts.imageSchema, maxTokens: 1_200)))
            let result = LocalAIPrompts.NotesResult(summaries: [r.overview], keyPoints: r.keyPoints.map { ($0, 0) },
                                                    terms: r.terms.map { ($0.term, $0.explanation, 0) })
            return LocalAIRefinement.apply(.init(sections: sections, results: [result], overview: r.overview, examFocus: [], model: settings.model), to: doc)
        }

        var results: [LocalAIPrompts.NotesResult] = []
        // Passt die Unterlage in einen Aufruf, kommt der Überblick gleich mit (eine Anfrage weniger, deutlich schneller).
        let single = src.batches.count == 1
        var overview: String?, focus: [String] = []
        for (i, batch) in src.batches.enumerated() {
            try Task.checkCancellation()
            let images = batch.imagePages.compactMap { src.images[$0] }
            let text = try await client.chat(AIChatRequest(
                system: LocalAIPrompts.system,
                prompt: LocalAIPrompts.notesPrompt(documentTitle: title, kind: kind, batch: batch, part: i + 1, parts: src.batches.count, withOverview: single),
                images: images, schema: single ? LocalAIPrompts.notesOverviewSchema : LocalAIPrompts.notesSchema, maxTokens: single ? 3_000 : 2_400))
            results.append(LocalAIPrompts.parseNotes(text, batch: batch))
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
                system: LocalAIPrompts.system, prompt: LocalAIPrompts.overviewPrompt(documentTitle: title, kind: kind, summaries: summaries),
                schema: LocalAIPrompts.overviewSchema, maxTokens: 900)))
            overview = o.overview
            focus = o.examFocus
        }
        return LocalAIRefinement.apply(.init(sections: sections, results: results, overview: overview, examFocus: focus, model: settings.model), to: doc)
    }

    /// Erklärung zu einem Thema (Fließtext).
    /// `fileURL`/`type`: Mit Bildverständnis gehen Seiten des Themas mit Abbildungen, Diagrammen oder Scans als Bild mit.
    func explain(topic: Topic, sourceText: String, fileURL: URL? = nil, type: DocumentFileType = .pdf) async throws -> String {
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
                                                     imagePages: images.isEmpty ? [] : pages),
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
    func cards(for doc: IndexedDocument, fileURL: URL, moduleTitle: String, wanted: Int?, focus: String?, existingFronts: [String]) async throws -> [GeneratedCard] {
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
        for batch in src.batches {
            try Task.checkCancellation()
            let share = max(2, Int((Double(target) * Double(batch.sections.count) / Double(totalSections)).rounded()))
            let images = batch.imagePages.compactMap { src.images[$0] }
            let text = try await client.chat(AIChatRequest(
                system: LocalAIPrompts.system,
                prompt: LocalAIPrompts.cardsPrompt(moduleTitle: moduleTitle, documentTitle: title, batch: batch, count: share, focus: focus, existingFronts: fronts),
                images: images, schema: LocalAIPrompts.cardsSchema, maxTokens: 3_000, temperature: 0.3))
            for c in LocalAIPrompts.parseCards(text, batch: batch) {
                out.append(GeneratedCard(card: c, documentPath: doc.relativePath, documentTitle: title))
                fronts.append(c.front)
            }
        }
        return out
    }
}
