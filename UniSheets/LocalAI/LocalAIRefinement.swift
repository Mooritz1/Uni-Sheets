import AppKit
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Ablauf-Logik der KI-Auswertung je Datei. Spiegel: `windows/src/core/localai/refine.ts`.
enum LocalAIRefinement {
    struct SectionSpec: Sendable, Equatable {
        var title: String
        var firstPage: Int
        var lastPage: Int
        var topicID: UUID?
    }

    /// Braucht die Datei (noch) eine KI-Auswertung?
    /// `replacingApple`: Ergebnisse von Apple Intelligence (ohne Modellnamen oder „Apple Intelligence“) gelten als
    /// offen, damit ein eingerichtetes lokales Modell sie durch die ausführlichere Auswertung ersetzt.
    static func needsRefinement(_ doc: IndexedDocument, replacingApple: Bool = false) -> Bool {
        guard let notes = doc.notes, doc.kind != .organisational, doc.pageCount > 0 else { return false }
        if notes.aiRefinedAt == nil || !matchesContent(doc) { return true }
        return replacingApple && isAppleResult(notes)
    }

    /// Beruhen die KI-Felder auf dem aktuellen Dateiinhalt? Ältere Einträge ohne Hash gelten als passend.
    static func matchesContent(_ doc: IndexedDocument) -> Bool {
        guard let source = doc.notes?.aiSourceHash, let content = doc.contentHash else { return true }
        return source == content
    }

    /// In voller Tiefe ausgewertet und der Inhalt ist unverändert: kein KI-Lauf fasst die Datei noch an, egal von welchem
    /// Modell die Fassung stammt. Verworfen wird sie nur über „Neu auswerten“ (`clear`).
    static func isFinal(_ doc: IndexedDocument) -> Bool {
        guard let notes = doc.notes else { return false }
        return notes.aiRefinedAt != nil && notes.aiDepth == "deep" && matchesContent(doc)
    }

    /// So oft versucht die KI eine Datei mit gleichem Inhalt von selbst; danach kostet jeder weitere Lauf nur Strom.
    static let maxFailures = 3
    static func hasGivenUp(_ doc: IndexedDocument) -> Bool { (doc.notes?.aiFailures ?? 0) >= maxFailures }

    /// Übernimmt alle KI-Felder einer Datei mit gleichem Inhalt in ihre neue eingebaute Analyse („Modul neu analysieren“).
    /// Themen bekommen dabei neue IDs, zugeordnet wird deshalb über Titel und Seite.
    static func carryAI(from old: IndexedDocument, to fresh: IndexedDocument) -> IndexedDocument {
        func key(_ title: String, _ page: Int) -> String { "\(page)|\(title)" }
        var doc = fresh
        let explanations = Dictionary(old.topics.flatMap(\.flattened).compactMap { t in t.aiExplanation.map { (key(t.title, t.pageIndex), $0) } },
                                      uniquingKeysWith: { a, _ in a })
        func explain(_ topic: Topic) -> Topic {
            var t = topic
            t.aiExplanation = explanations[key(t.title, t.pageIndex)]
            t.subtopics = t.subtopics.map(explain)
            return t
        }
        doc.topics = doc.topics.map(explain)
        guard let from = old.notes, var notes = fresh.notes else { return doc }
        notes.aiOverview = from.aiOverview; notes.aiKeyPoints = from.aiKeyPoints; notes.aiTerms = from.aiTerms
        notes.aiFormulas = from.aiFormulas; notes.aiExamFocus = from.aiExamFocus
        notes.aiModel = from.aiModel; notes.aiRefinedAt = from.aiRefinedAt; notes.aiDepth = from.aiDepth
        notes.aiCards = from.aiCards; notes.aiCardsModel = from.aiCardsModel
        notes.aiSourceHash = from.aiSourceHash ?? (from.aiRefinedAt == nil ? nil : fresh.contentHash)
        notes.aiAnnotationKeys = from.aiAnnotationKeys
        let summaries = Dictionary(from.digests.compactMap { d in d.aiSummary.map { (key(d.title, d.pageIndex), $0) } }, uniquingKeysWith: { a, _ in a })
        for i in notes.digests.indices { notes.digests[i].aiSummary = summaries[key(notes.digests[i].title, notes.digests[i].pageIndex)] }
        doc.notes = notes
        return doc
    }

    static func isAppleResult(_ notes: DocumentNotes) -> Bool {
        notes.aiRefinedAt != nil && (notes.aiModel == nil || notes.aiModel == "Apple Intelligence")
    }

    /// Lange Themen (z. B. ein einziges Thema über die ganze Vorlesung) zerfallen in ihre Unterthemen.
    private static func withSubtopics(_ t: Topic, first: Int, end: Int, maxPages: Int) -> [SectionSpec] {
        var subs: [Topic] = []
        if end - first + 1 > maxPages {
            for s in t.subtopics.sorted(by: { $0.pageIndex < $1.pageIndex }) where s.pageIndex >= first && s.pageIndex <= end && s.pageIndex != subs.last?.pageIndex {
                subs.append(s)
            }
        }
        guard let firstSub = subs.first else { return [SectionSpec(title: t.title, firstPage: first, lastPage: end, topicID: t.id)] }
        var out = firstSub.pageIndex > first ? [SectionSpec(title: t.title, firstPage: first, lastPage: firstSub.pageIndex - 1, topicID: t.id)] : []
        for (i, s) in subs.enumerated() {
            out += withSubtopics(s, first: s.pageIndex, end: i + 1 < subs.count ? subs[i + 1].pageIndex - 1 : end, maxPages: maxPages)
        }
        return out
    }

    /// Abschnitte: Themen der obersten Ebene mit Seitenbereich, sonst Seitenblöcke.
    static func sectionSpecs(_ doc: IndexedDocument, pagesPerBlock: Int = 4, maxSections: Int = 40) -> [SectionSpec] {
        let last = max(0, doc.pageCount - 1)
        let tops = doc.topics.sorted { $0.pageIndex < $1.pageIndex }
        var specs: [SectionSpec] = []
        if !tops.isEmpty {
            for (i, t) in tops.enumerated() {
                let next = i + 1 < tops.count ? tops[i + 1].pageIndex : nil
                let fallback = next.map { max(t.pageIndex, $0 - 1) } ?? last
                let end = min(last, max(t.pageIndex, t.endPageIndex ?? fallback))
                specs += withSubtopics(t, first: min(t.pageIndex, last), end: end, maxPages: pagesPerBlock * 2)
            }
            if tops[0].pageIndex >= 2 { specs.insert(SectionSpec(title: "Einleitung", firstPage: 0, lastPage: tops[0].pageIndex - 1), at: 0) }
        } else {
            var p = 0
            while p <= last {
                let e = min(last, p + pagesPerBlock - 1)
                specs.append(SectionSpec(title: doc.pageCount > 1 ? "Seiten \(p + 1)–\(e + 1)" : (doc.displayTitle ?? doc.title), firstPage: p, lastPage: e))
                p += pagesPerBlock
            }
        }
        guard specs.count > maxSections else { return specs }
        let per = Int((Double(specs.count) / Double(maxSections)).rounded(.up))
        return stride(from: 0, to: specs.count, by: per).map { i in
            let g = specs[i..<min(specs.count, i + per)]
            return SectionSpec(title: String(g.map(\.title).joined(separator: " · ").prefix(120)),
                               firstPage: g.first!.firstPage, lastPage: g.last!.lastPage, topicID: g.first!.topicID)
        }
    }

    /// Was nicht in `maxChars` passt, wird an Seitengrenzen geteilt: `planBatches` kürzt jeden Abschnitt auf dieses Maß,
    /// der Rest ginge sonst still verloren.
    static func fillSections(_ specs: [SectionSpec], pageTexts: [String], maxChars: Int = .max) -> [AISection] {
        specs.flatMap { s in
            var parts: [AISection] = []
            for p in s.firstPage...max(s.firstPage, s.lastPage) {
                let text = p < pageTexts.count ? pageTexts[p] : ""
                if let cur = parts.last, cur.text.count + text.count < maxChars {
                    parts[parts.count - 1].text += "\n" + text
                    parts[parts.count - 1].lastPage = p
                } else {
                    parts.append(AISection(title: s.title, firstPage: p, lastPage: p, text: text, topicID: s.topicID))
                }
            }
            return parts
        }
    }

    struct Output: Sendable {
        var sections: [AISection]
        var results: [LocalAIPrompts.NotesResult]
        var overview: String?
        var examFocus: [String]
        var model: String
    }

    /// Übernimmt die KI-Ergebnisse in die Notizen (die eingebaute Analyse bleibt vollständig erhalten).
    static func apply(_ out: Output, to doc: IndexedDocument, now: Date = Date()) -> IndexedDocument {
        guard var notes = doc.notes else { return doc }
        var result = doc
        let summaries = out.results.flatMap(\.summaries)
        var byTopic: [UUID: String] = [:]
        for (i, s) in out.sections.enumerated() where i < summaries.count {
            if let id = s.topicID, let t = summaries[i] { byTopic[id] = [byTopic[id], t].compactMap { $0 }.joined(separator: "\n") }
        }
        for i in notes.digests.indices { if let t = byTopic[notes.digests[i].topicID] { notes.digests[i].aiSummary = t } }
        let kps = keyPoints(out.results.flatMap(\.keyPoints))
        let terms = definitions(out.results.flatMap(\.terms))
        if let o = out.overview { notes.aiOverview = o }
        if !kps.isEmpty { notes.aiKeyPoints = kps }
        if !terms.isEmpty { notes.aiTerms = terms }
        var seen = Set<String>()
        let formulas = out.results.flatMap(\.formulas).filter { seen.insert(FormulaExtractor.normalizedKey($0.expression)).inserted }
        if !formulas.isEmpty { notes.aiFormulas = Array(formulas.prefix(60)) }
        if !out.examFocus.isEmpty { notes.aiExamFocus = out.examFocus }
        notes.aiModel = out.model
        notes.aiRefinedAt = now
        notes.aiSourceHash = doc.contentHash
        result.notes = notes
        return result
    }

    /// Je Seite mit neuen Hinweisen ein eigener Abschnitt (Titel des Themas, zu dem sie gehört).
    static func supplementSpecs(_ doc: IndexedDocument, newKeys: [String]) -> [SectionSpec] {
        let sections = sectionSpecs(doc)
        return Set(newKeys.compactMap { $0.split(separator: ":").first.flatMap { Int($0) } }).filter { $0 >= 0 && $0 < doc.pageCount }.sorted().map { page in
            let title = sections.last { $0.firstPage <= page && page <= $0.lastPage }?.title ?? "Seite \(page + 1)"
            return SectionSpec(title: title, firstPage: page, lastPage: page)
        }
    }

    /// Hängt Ergänzungen zu neuen Markierungen an. Vorhandene Fassung, Modell, Tiefe und Datum bleiben unverändert.
    static func supplement(_ doc: IndexedDocument, results: [LocalAIPrompts.NotesResult], cards: [LocalAIPrompts.AICard], annotationKeys: [String]) -> IndexedDocument {
        guard var notes = doc.notes else { return doc }
        var d = doc
        let points = notes.aiKeyPoints ?? [], terms = notes.aiTerms ?? []
        let knownPoints = Set(points.map { normKey($0.text) }), knownTerms = Set(terms.map { normKey($0.term) })
        let newPoints = keyPoints(results.flatMap(\.keyPoints)).filter { !knownPoints.contains(normKey($0.text)) }
        let newTerms = definitions(results.flatMap(\.terms)).filter { !knownTerms.contains(normKey($0.term)) }
        if !newPoints.isEmpty { notes.aiKeyPoints = points + newPoints }
        if !newTerms.isEmpty { notes.aiTerms = terms + newTerms }
        if let existing = notes.aiCards {
            var seen = Set(existing.map { CardQuality.genKey("ai", $0.front) })
            notes.aiCards = existing + cards.filter { seen.insert(CardQuality.genKey("ai", $0.front)).inserted }
        }
        notes.aiAnnotationKeys = annotationKeys
        d.notes = notes
        return d
    }

    static func clear(_ doc: IndexedDocument) -> IndexedDocument {
        guard var notes = doc.notes else { return doc }
        var d = doc
        notes.aiOverview = nil; notes.aiKeyPoints = nil; notes.aiTerms = nil; notes.aiExamFocus = nil
        notes.aiModel = nil; notes.aiRefinedAt = nil
        notes.aiDepth = nil; notes.aiCards = nil; notes.aiCardsModel = nil
        notes.aiFormulas = nil; notes.aiSourceHash = nil; notes.aiAnnotationKeys = nil; notes.aiFailures = nil
        for i in notes.digests.indices { notes.digests[i].aiSummary = nil }
        d.notes = notes
        return d
    }

    static func progress(_ docs: [IndexedDocument], replacingApple: Bool = false) -> (done: Int, total: Int) {
        let eligible = docs.filter { $0.notes != nil && $0.kind != .organisational && $0.pageCount > 0 }
        return (eligible.filter { !needsRefinement($0, replacingApple: replacingApple) }.count, eligible.count)
    }

    private static func normKey(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// Kürzt reihum über alle Seiten statt hinten abzuschneiden, sonst fehlt bei langen Unterlagen das Ende.
    private static func fairlyCapped<T>(_ items: [T], max: Int, page: (T) -> Int) -> [T] {
        guard items.count > max else { return items }
        var perPage: [Int: Int] = [:]
        let ranked = items.enumerated().map { i, item -> (rank: Int, index: Int) in
            perPage[page(item), default: 0] += 1
            return (perPage[page(item)]!, i)
        }
        return ranked.sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }.prefix(max).map(\.index).sorted().map { items[$0] }
    }

    static func keyPoints(_ items: [(text: String, pageIndex: Int)], max: Int = 60) -> [KeyPoint] {
        var seen = Set<String>(), out: [KeyPoint] = []
        for it in items {
            let k = normKey(it.text)
            guard !k.isEmpty, seen.insert(k).inserted else { continue }
            out.append(KeyPoint(text: it.text, kind: .keyPoint, pageIndex: it.pageIndex, score: 0))
        }
        out = fairlyCapped(out, max: max, page: \.pageIndex)
        for i in out.indices { out[i].score = 1 - Double(i) / Double(max * 2) }
        return out
    }

    static func definitions(_ items: [(term: String, explanation: String, pageIndex: Int)], max: Int = 40) -> [DefinitionEntry] {
        var seen = Set<String>(), out: [DefinitionEntry] = []
        for it in items {
            let k = normKey(it.term)
            guard !k.isEmpty, seen.insert(k).inserted else { continue }
            out.append(DefinitionEntry(term: it.term, explanation: it.explanation, pageIndex: it.pageIndex))
        }
        return fairlyCapped(out, max: max, page: \.pageIndex)
    }
}

/// Liest Seitentexte und rendert Seitenbilder für die KI (PDFKit, ImageIO). Läuft außerhalb des Main Actors.
enum AISourceLoader {
    /// Standard: längste Kante der Seitenbilder (Pixel). Groß genug für Formeln, klein genug für schnelle Modelle.
    static let maxSide: CGFloat = 1_280

    struct Source: Sendable {
        var batches: [AIBatch]
        var images: [Int: Data]
        var ocrText: String
    }

    static func load(_ url: URL, type: DocumentFileType, sections: [LocalAIRefinement.SectionSpec], vision: Bool,
                     tuning: AITuning = .preset(.balanced)) -> Source {
        let side = CGFloat(tuning.imageMaxSide)
        var texts: [String] = []
        var pages: [AIPageInfo] = []
        switch type {
        case .pdf:
            if let pdf = PDFDocument(url: url) {
                // Abbildungen nur zählen, wenn sie auch als Bild mitgehen können.
                let graphics = vision ? PDFGraphicsScanner.scan(url: url) : []
                for i in 0..<pdf.pageCount {
                    let t = pdf.page(at: i)?.string ?? ""
                    texts.append(t)
                    let g = i < graphics.count ? graphics[i] : PageGraphics(imageArea: 0, paths: 0)
                    pages.append(AIPageInfo(index: i, chars: t.trimmingCharacters(in: .whitespacesAndNewlines).count, ocr: false,
                                            imageArea: g.imageArea, paths: g.paths))
                }
            }
        case .image:
            texts = [""]
            pages = [AIPageInfo(index: 0, chars: 0, ocr: true)]
        case .pptx, .docx:
            if let extracted = try? DocumentAnalyzer.extractor(for: type).extract(from: url) {
                for p in extracted.pages {
                    let t = p.plainText
                    while texts.count < p.index { texts.append("") }
                    texts.append(t)
                    pages.append(AIPageInfo(index: p.index, chars: t.count, ocr: false))
                }
            }
        }
        // Ohne Bildverständnis: gescannte PDF-Seiten wenigstens per OCR lesen (Vision-Framework).
        if !vision, type != .pptx, type != .docx, pages.contains(where: { $0.chars < 25 }),
           let extracted = try? DocumentAnalyzer.extractor(for: type).extract(from: url) {
            for p in extracted.pages where p.index < texts.count && pages[p.index].chars < 25 {
                texts[p.index] = p.plainText
                pages[p.index].chars = p.plainText.count
            }
        }
        let batches = LocalAIPrompts.planBatches(LocalAIRefinement.fillSections(sections, pageTexts: texts, maxChars: tuning.budget.charsPerSection), pages: pages, vision: vision, budget: tuning.budget)
        var images: [Int: Data] = [:]
        if vision {
            let wanted = Array(Set(batches.flatMap(\.imagePages))).sorted()
            if type == .image {
                images[0] = imageJPEG(url, maxSide: side)
            } else if type == .pdf, let pdf = PDFDocument(url: url) {
                for p in wanted { if let page = pdf.page(at: p), let data = pageJPEG(page, maxSide: side) { images[p] = data } }
            }
        }
        return Source(batches: batches, images: images, ocrText: texts.joined(separator: "\n").prefix(4_000).description)
    }

    /// Seite als JPEG (weißer Hintergrund, längste Kante `maxSide`).
    static func pageJPEG(_ page: PDFPage, maxSide: CGFloat = maxSide) -> Data? {
        autoreleasepool {
            let bounds = page.bounds(for: .mediaBox)
            guard bounds.width > 0, bounds.height > 0 else { return nil }
            let scale = min(3, maxSide / max(bounds.width, bounds.height))
            let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
            let image = page.thumbnail(of: size, for: .mediaBox)
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            return jpeg(cg)
        }
    }

    /// Bilddatei verkleinert als JPEG (ImageIO-Vorschaubild, beachtet die EXIF-Ausrichtung).
    static func imageJPEG(_ url: URL, maxSide: CGFloat = maxSide) -> Data? {
        autoreleasepool {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxSide),
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
            return jpeg(cg)
        }
    }

    private static func jpeg(_ image: CGImage) -> Data? {
        // Auf Weiß zeichnen (transparente PNGs/PDFs würden sonst schwarz).
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let flat = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, flat, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}
