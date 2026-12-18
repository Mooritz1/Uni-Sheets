import Foundation
import Testing
@testable import UniSheets

/// Filter für Bildunterschriften, Quellen und vergangene Termine, Nachprüfung der KI-Antworten, Prompts.
/// Gegenstück: `windows/tests/ai-quality.test.ts`.
@Suite("Nur Lernstoff")
struct AIQualityTests {
    static let now = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 12))!
    static let source = """
        Ein Regelkreis ist ein geschlossener Wirkungsablauf mit Rückführung. Die Regelabweichung e = w - y ist die Differenz aus Sollwert und Istwert.
        Ein PI-Regler beseitigt die bleibende Regelabweichung durch den Integralanteil. Die Pulsweiten-
        modulation steuert den Motor. Die Verstärkung wird über die PWM eingestellt.
        """
    static let batch = AIBatch(sections: [AISection(title: "Regelkreis", firstPage: 0, lastPage: 1, text: source, hints: "- Markiert (S. 1): „x“")], imagePages: [])

    @Test func recognisesNoiseLines() {
        for t in ["Abb. 3: Aufbau des Regelkreises", "Quelle: Hagmann, 2019", "Bildquelle: pixabay.com", "© 2021 TH Köln", "Foto: M. Muster", "Copyright 2020 by Muster", "Alle Rechte vorbehalten",
                  "Abgabe der Übung bis 12.11.2025", "Klausur am 03.02.26 um 9 Uhr", "Anmeldefrist: 2026-01-15", "Die Prüfung findet am 12. März 2026 statt", "Abgabetermin 17.12.2026"] {
            #expect(TermNoise.isNoiseLine(t, now: Self.now), "\(t)")
        }
        for t in ["Abgabe bis 18.12.2026", "Klausur am 12.02.2027", "Anmeldung 01.10.2026 bis 15.01.2027", "Am 26.04.1986 explodierte der Reaktor in Tschernobyl", "Die Klausur dauert 90 Minuten", "Abb. 3 zeigt den Verlauf der Regelabweichung", "Abb. 3 und 4 zeigen den Verlauf",
                  "Eine Spannungsquelle liefert eine konstante Spannung", "Die Überprüfung vom 01.02.2020 ergab 5 V", "Der Wert wird am 01.02.2020 determiniert"] {
            #expect(!TermNoise.isNoiseLine(t, now: Self.now), "\(t)")
        }
        #expect(!TermNoise.isPastDeadline("Abgabe bis 32.13.2020", now: Self.now))
    }

    @Test func builtInAnalysisSkipsThem() async throws {
        let module = try TestDocuments.moduleDirectory()
        defer { TestDocuments.removeModuleDirectory(module) }
        let lines = ["Regelkreis", "Ein Regelkreis ist ein geschlossener Wirkungsablauf mit Rückführung.", "Abb. 1: Blockschaltbild eines geschlossenen Regelkreises mit Rückführung",
                     "Quelle: Hagmann, Grundlagen der Regelungstechnik, 2019", "Wichtig: Abgabe der ersten Übung spätestens am 12.11.2020 im Postfach",
                     "Die Herleitung ist für die Klausur besonders wichtig und wird abgefragt."]
        try TestDocuments.writePDF(to: module.appending(path: "VL1.pdf"), pages: [lines.enumerated().map { TestDocuments.Line(text: $1, size: $0 == 0 ? 24 : 12, bold: $0 == 0) }])
        let doc = try await ModuleAnalysisEngine().analyze(moduleURL: module, moduleNodeID: UUID(), moduleName: "RT", existing: nil).index.documents[0]
        let notes = try #require(doc.notes)
        let all = doc.topics.flatMap(\.flattened).flatMap(\.keyPoints).map(\.text) + notes.importantPoints.map(\.text) + notes.digests.map(\.summary) + [notes.overview]
            + notes.definitions.map { $0.term + $0.explanation } + notes.examHints.map(\.text)
        #expect(all.contains { $0.contains("geschlossener Wirkungsablauf") })
        #expect(notes.examHints.count == 1)
        for t in ["Abb. 1", "Hagmann", "12.11.2020"] { #expect(!all.contains { $0.contains(t) }, "\(t)") }
    }

    @Test func limitIsSharedAcrossPages() {
        let points = LocalAIRefinement.keyPoints((0..<80).map { (text: "Punkt \($0)", pageIndex: $0 / 8) })
        #expect(points.count == 60 && Set(points.map(\.pageIndex)).count == 10)
        #expect(points.filter { $0.pageIndex == 9 }.map(\.text) == (72..<78).map { "Punkt \($0)" })
    }

    @Test func inventedContentIsDropped() throws {
        let g = AIGrounding(Self.batch)
        for t in ["Regelkreis", "PI-Regler", "Pulsweitenmodulation (PWM)", "Regelabweichungen", "Pulsbreitensteuerung (PWM)"] { #expect(g.hasTerm(t), "\(t)") }
        for t in ["Kalman-Filter", "Photosynthese", "PID"] { #expect(!g.hasTerm(t), "\(t)") }
        let json = """
            {"sections":[{"n":1,"summary":"","keyPoints":["Der Integralanteil sorgt dafür, dass keine bleibende Abweichung übrig bleibt.","Chlorophyll absorbiert Sonnenlicht innerhalb grüner Pflanzenzellen.","Quelle: Hagmann 2019"]}],
            "terms":[{"term":"Regelabweichung","explanation":"Differenz aus Sollwert und Istwert.","page":1},{"term":"Photosynthese","explanation":"Umwandlung von Licht in Energie.","page":1}],
            "formulas":[{"expression":"e = w − y","label":"Regelabweichung","symbols":["w: Sollwert","y: Istwert"],"page":2},{"expression":"E = m · c²","label":"","symbols":[],"page":1},{"expression":"kein Term","label":"","symbols":[],"page":1}]}
            """
        let r = g.notes(LocalAIPrompts.parseNotes(json, batch: Self.batch))
        #expect(r.keyPoints.map(\.text) == ["Der Integralanteil sorgt dafür, dass keine bleibende Abweichung übrig bleibt."])
        #expect(r.terms.map(\.term) == ["Regelabweichung"])
        let f = try #require(r.formulas.first)
        #expect(r.formulas.count == 1 && f.expression == "e = w − y" && f.label == "Regelabweichung" && f.symbols == ["w: Sollwert", "y: Istwert"])
        #expect(f.pageIndex == 1 && f.topicTitle == "Regelkreis")
        func card(_ front: String, _ back: String) -> LocalAIPrompts.AICard { .init(type: .basic, front: front, back: back, tags: [], pageIndex: 0) }
        #expect(g.cards([card("Erklären Sie die Regelabweichung.", "Differenz aus Sollwert und Istwert."), card("Wann ist Abgabe?", "Abgabe am 12.11.2020"),
                         card("Welche Farbe absorbiert Chlorophyll hauptsächlich?", "Pflanzenzellen absorbieren bevorzugt rotes Sonnenlicht.")]).map(\.front) == ["Erklären Sie die Regelabweichung."])
        #expect(g.cards([card("Die Regelabweichung ist die {{c1::Differenz}} aus Sollwert und Istwert.", ""),
                         card("Die Regelabweichung ist die Differenz aus {{c2::Sollwert}} und Istwert.", "")]).count == 1)
        var withImage = Self.batch
        withImage.imagePages = [0]
        #expect(AIGrounding(withImage).hasTerm("Kalman-Filter"))

        var doc = IndexedDocument(relativePath: "VL1.pdf", fileType: .pdf, fingerprint: FileFingerprint(size: 1, modifiedAt: .now), pageCount: 2,
                                  title: "T", usedOCR: false, keywords: [], topics: [], analyzedAt: .now)
        doc.notes = .empty
        let out = LocalAIRefinement.apply(.init(sections: Self.batch.sections, results: [r, r], overview: nil, examFocus: [], model: "m"), to: doc)
        #expect(out.notes?.aiFormulas?.map(\.expression) == ["e = w − y"])
    }

    @Test func promptsAreIdenticalOnBothPlatforms() {
        let p = LocalAIPrompts.self, today = "2026-12-18", batch = Self.batch
        var withImage = batch
        withImage.imagePages = [0]
        let cards = p.cardsPrompt(moduleTitle: "M", documentTitle: "D", batch: batch, count: 6, focus: nil, existingFronts: ["Alt?"], today: today)
        #expect(cards.contains("Heute ist der 2026-12-18") && cards.contains("„Berechnen Sie …“"))
        let prompts = [p.system, p.notesPrompt(documentTitle: "D", kind: .lecture, batch: batch, part: 1, parts: 2, today: today),
                       p.notesPrompt(documentTitle: "D", kind: .lecture, batch: withImage, part: 1, parts: 1, withOverview: true, depth: .deep, today: today), cards,
                       p.cardsPrompt(moduleTitle: "M", documentTitle: "D", batch: batch, count: 6, focus: "F", existingFronts: [], depth: .deep, today: today),
                       p.overviewPrompt(documentTitle: "D", kind: .script, summaries: [("A", "B")], today: today),
                       p.imagePrompt(fileTitle: "T", ocrText: "O", hints: "H", today: today),
                       p.explanationPrompt(topicTitle: "T", keyPoints: ["K"], sourceText: "S", imagePages: [1], hints: "H"),
                       p.supplementPrompt(documentTitle: "D", kind: .lecture, batch: batch, existing: ["E"])]
        // Gleiche Werte wie im Windows-Test: wer einen Prompt ändert, ändert ihn auf beiden Seiten.
        #expect(prompts.map(AnnotationHints.shortHash) == ["58bdc652", "4736f90f", "2fd5ac01", "b293d40e", "65bb9874", "0929f77d", "b98eae6c", "97aea212", "3e894176"])
    }
}
