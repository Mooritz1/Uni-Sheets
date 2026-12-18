import Foundation
import Testing
@testable import UniSheets

@Suite("Lernnotizen: Titel, Dateiarten, Aufgaben")
struct DocumentIdentityTests {
    private func resolve(_ fileName: String, module: String? = "Elektromobilität", kind: DocumentKind = .lecture,
                         content: [String] = [], tasks: [String] = [], keywords: [String] = []) -> DocumentTitleResolver.Resolution {
        DocumentTitleResolver.resolve(fileName: fileName, moduleName: module, kind: kind, metadataTitle: nil,
                                      contentCandidates: content, taskTitles: tasks, topicTitles: [], keywords: keywords)
    }

    @Test func titleFromFileNameWhenTopicIsThere() {
        #expect(resolve("VL3_Batteriesysteme.pdf").title == "Batteriesysteme")
        #expect(resolve("VL3_Batteriesysteme.pdf").source == .fileName)
        #expect(resolve("Elektromobilität_VL04_Ladeinfrastruktur_v2.pdf").title == "Ladeinfrastruktur")
        #expect(resolve("03 - Elektrische Antriebe (Folien).pdf").title == "Elektrische Antriebe")
        #expect(resolve("Kapazität und Ladung.pdf").title == "Kapazität und Ladung")
        #expect(resolve("E-Mobilität im Verkehr 2024.pdf", module: nil).title == "E-Mobilität im Verkehr")
    }

    @Test func titleFromContentWhenFileNameIsGeneric() {
        let r = resolve("Vorlesung_3.pdf", content: ["Elektromobilität – Vorlesung 3: Batteriesysteme", "Prof. Dr. Muster"])
        #expect(r.title == "Batteriesysteme")
        #expect(r.source == .content)
        let skipped = resolve("Folien_05.pdf", content: ["Hochschule Beispielstadt", "Thermisches Management"])
        #expect(skipped.title == "Thermisches Management")
        let fallback = resolve("scan_0001.pdf", content: [], keywords: ["Ladekurve", "Zellchemie"])
        #expect(fallback.title == "Ladekurve · Zellchemie")
        #expect(fallback.source == .keywords)
    }

    @Test func exerciseAndExamTitles() {
        let sheet = resolve("Uebung_03_Loesung.pdf", kind: .solution, tasks: ["Ohmsches Gesetz", "Leistung", "Wirkungsgrad"])
        #expect(sheet.title == "Ohmsches Gesetz · Leistung")
        #expect(resolve("Klausur_SS2023.pdf", kind: .exam).title == "Klausur SS 2023")
        #expect(resolve("Altklausur Batterietechnik WS 22.pdf", kind: .exam).title == "Batterietechnik (WS 22)")
    }

    @Test func documentKinds() {
        func kind(_ path: String, text: String = "", tasks: Int = 0, slides: Bool = false, pages: Int = 5) -> DocumentKind {
            DocumentKindClassifier.classify(relativePath: path, firstPagesText: text, taskCount: tasks,
                                            looksLikeSlides: slides, pageCount: pages)
        }
        #expect(kind("VL3_Batteriesysteme.pdf", slides: true) == .lecture)
        #expect(kind("Übungsblatt 2.pdf") == .exercise)
        #expect(kind("Uebung_03_Loesung.pdf") == .solution)
        #expect(kind("Übungen/Blatt3.pdf") == .exercise)
        #expect(kind("Lösungen/Blatt3.pdf") == .solution)
        #expect(kind("Altklausuren/SS23.pdf") == .exam)
        #expect(kind("Klausurtermine.pdf") == .organisational || kind("Klausurtermine.pdf") == .other)
        #expect(kind("Modulbeschreibung.pdf") == .organisational)
        #expect(kind("Blattfeder.pdf", slides: true) == .lecture)
        #expect(kind("Kapitel 4.pdf", pages: 80) == .lecture)
        #expect(kind("notizen.pdf", text: "Aufgabe 1\nAufgabe 2", tasks: 2) == .exercise)
        #expect(kind("x.pdf", text: "Klausur Regelungstechnik\nBearbeitungszeit: 90 Minuten") == .exam)
        #expect(kind("Skript Regelungstechnik.pdf", pages: 120) == .script)
    }

    @Test func sequenceNumbers() {
        #expect(DocumentKindClassifier.sequenceNumber(fileName: "Uebung_03_Loesung.pdf", kind: .solution) == 3)
        #expect(DocumentKindClassifier.sequenceNumber(fileName: "Übungsblatt 12.pdf", kind: .exercise) == 12)
        #expect(DocumentKindClassifier.sequenceNumber(fileName: "VL04_Laden.pdf", kind: .lecture) == 4)
        #expect(DocumentKindClassifier.sequenceNumber(fileName: "Blatt-2-2024.pdf", kind: .exercise) == 2)
    }

    @Test func exerciseTasksAndParts() {
        let page = TestDocuments.page(0, landscape: false, [
            ("Übungsblatt 1", 16),
            ("Aufgabe 1 (10 Punkte): Ohmsches Gesetz", 12),
            ("Ein Widerstand liegt an einer Spannungsquelle.", 12),
            ("a) Berechnen Sie den Strom durch den Widerstand.", 12),
            ("b) Bestimmen Sie die umgesetzte Leistung.", 12),
            ("Aufgabe 2: Wirkungsgrad", 12),
            ("Aufgabe 3 zeigt, dass der Wirkungsgrad sinkt.", 12),
        ])
        let next = TestDocuments.page(1, landscape: false, [("Aufgabe 2 (Fortsetzung)", 12), ("c) Diskutieren Sie das Ergebnis.", 12)])
        let tasks = ExerciseStructurer.detectTasks(in: [page, next])
        #expect(tasks.map(\.number) == ["1", "2"])
        #expect(tasks[0].rawTitle == "Ohmsches Gesetz")
        #expect(tasks[0].points == 10)
        #expect(tasks[0].parts.map(\.letter) == ["a", "b"])
        #expect(tasks[1].parts.map(\.letter) == ["c"])
        #expect(ExerciseStructurer.isTitle("Ohmsches Gesetz"))
        #expect(!ExerciseStructurer.isTitle("Berechnen Sie den Strom durch den Widerstand bei gegebener Spannung."))
    }

    @Test func exerciseDocumentIsStructuredByTasks() {
        let doc = ExtractedDocument(pages: [
            TestDocuments.page(0, landscape: false, [
                ("Übungsblatt 1 – Grundlagen", 16),
                ("Aufgabe 1 (10 Punkte): Ohmsches Gesetz", 12),
                ("Ein Widerstand von 10 Ohm liegt an einer Spannungsquelle mit 12 Volt.", 12),
                ("a) Berechnen Sie den Strom durch den Widerstand.", 12),
                ("b) Bestimmen Sie die im Widerstand umgesetzte Leistung.", 12),
                ("Aufgabe 2 (6 Punkte): Wirkungsgrad", 12),
                ("Ein Elektromotor nimmt eine elektrische Leistung von 2 kW auf.", 12),
                ("Berechnen Sie den Wirkungsgrad bei einer mechanischen Leistung von 1,8 kW.", 12),
            ]),
        ], metadataTitle: nil)
        let analyzed = DocumentAnalyzer().build(from: doc, fileName: "Uebung_01.pdf", relativePath: "Übungen/Uebung_01.pdf",
                                                fileType: .pdf, fingerprint: FileFingerprint(size: 1, modifiedAt: .distantPast),
                                                moduleName: "Elektromobilität")
        #expect(analyzed.kind == .exercise)
        #expect(analyzed.sequenceNumber == 1)
        #expect(analyzed.topics.map(\.title) == ["Aufgabe 1: Ohmsches Gesetz", "Aufgabe 2: Wirkungsgrad"])
        #expect(analyzed.topics[0].subtopics.count == 2)
        let notes = analyzed.notes
        #expect(notes?.tasks.count == 2)
        #expect(notes?.overview.contains("Übungsblatt mit 2 Aufgaben (insgesamt 16 Punkte)") == true, "\(notes?.overview ?? "")")
        #expect(analyzed.displayTitle == "Grundlagen" || analyzed.displayTitle == "Ohmsches Gesetz · Wirkungsgrad",
                "\(analyzed.displayTitle ?? "nil")")
    }
}

@Suite("Lernnotizen: Formeln, Begriffe, Überblick")
struct NotesExtractionTests {
    @Test func formulasWithLabelAndSymbols() {
        let page = TestDocuments.page(0, landscape: false, [
            ("Ohmsches Gesetz", 14),
            ("U = R · I", 12),
            ("mit U: Spannung in V, I: Strom in A", 12),
            ("Elektrische Leistung: P = U · I", 12),
            ("Klausurtermin = 12.03.2025", 12),
            ("Die Kosten = hoch, weil sehr viele unterschiedliche Bauteile benötigt werden und teuer sind.", 12),
            ("U = R · I", 12),
        ])
        let found = FormulaExtractor.extract(from: [page])
        #expect(found.map(\.expression) == ["U = R · I", "P = U · I"])
        #expect(found[0].label == "Ohmsches Gesetz")
        #expect(found[0].symbols == ["U: Spannung in V", "I: Strom in A"])
        #expect(found[1].label == "Elektrische Leistung")
    }

    @Test func formulaHeuristics() {
        #expect(FormulaExtractor.isFormula("η = P_ab / P_zu"))
        #expect(FormulaExtractor.isFormula("E = m · c²"))
        #expect(!FormulaExtractor.isFormula("Termin = 12.03.2024"))
        #expect(!FormulaExtractor.isFormula("Siehe www.example.com = Quelle"))
        #expect(FormulaExtractor.symbolDescriptions(in: "R = Widerstand") == ["R: Widerstand"])
        #expect(FormulaExtractor.symbolDescriptions(in: "Der Strom fließt.").isEmpty)
    }

    @Test func definitionTerms() {
        #expect(DefinitionExtractor.entry(from: "Unter Rekuperation versteht man die Rückgewinnung von Bremsenergie.")?.term == "Rekuperation")
        #expect(DefinitionExtractor.entry(from: "Ein Akkumulator ist ein wiederaufladbarer Energiespeicher.")?.term == "Akkumulator")
        #expect(DefinitionExtractor.entry(from: "Definition: Die Kapazität ist die speicherbare Ladungsmenge.")?.term == "Kapazität")
        #expect(DefinitionExtractor.entry(from: "State of Charge: Ladezustand der Batterie in Prozent der Nennkapazität.")?.term == "State of Charge")
    }

    @Test func notesForLectureDocument() {
        let document = DocumentAnalyzer().build(from: StructureTests.slideDeck, fileName: "VL1_Sensoren.pdf",
                                                relativePath: "VL1_Sensoren.pdf", fileType: .pdf,
                                                fingerprint: FileFingerprint(size: 1, modifiedAt: .distantPast))
        let notes = document.notes
        #expect(document.kind == .lecture)
        #expect(document.displayTitle == "Sensoren")
        #expect(notes?.overview.isEmpty == false)
        #expect(notes?.digests.isEmpty == false)
        #expect(notes?.definitions.contains { $0.term.lowercased().contains("sensor") } == true,
                "\(notes?.definitions.map(\.term) ?? [])")
    }

    @Test func germanList() {
        #expect(NotesBuilder.list(["A"]) == "A")
        #expect(NotesBuilder.list(["A", "B", "C"]) == "A, B und C")
        #expect(NotesBuilder.format(7.5) == "7,5")
    }
}

@Suite("Lernzettel: Gliederung, Sammlung, Lernkarten")
struct StudyGuideTests {
    private func doc(_ path: String, kind: DocumentKind, number: Int? = nil, title: String, keywords: [String] = [],
                     formulas: [FormulaEntry] = [], definitions: [DefinitionEntry] = [], tasks: [ExerciseTask] = [],
                     hints: [KeyPoint] = []) -> IndexedDocument {
        var d = IndexedDocument(relativePath: path, fileType: .pdf, fingerprint: FileFingerprint(size: 1, modifiedAt: .distantPast),
                                pageCount: 10, title: title, usedOCR: false, keywords: keywords, topics: [],
                                analyzedAt: .distantPast)
        d.kind = kind
        d.sequenceNumber = number
        d.displayTitle = title
        d.notes = DocumentNotes(overview: "Überblick \(title)", digests: [], importantPoints: [], definitions: definitions,
                                formulas: formulas, tasks: tasks, examHints: hints)
        return d
    }

    private var sampleDocuments: [IndexedDocument] {
        let ohm = FormulaEntry(expression: "U = R · I", label: "Ohmsches Gesetz", symbols: ["U: Spannung"], pageIndex: 2)
        return [
            doc("VL1_Grundlagen.pdf", kind: .lecture, number: 1, title: "Grundlagen", keywords: ["Spannung", "Widerstand", "Batterie"],
                formulas: [ohm], definitions: [DefinitionEntry(term: "Spannung", explanation: "Spannung ist …", pageIndex: 1)]),
            doc("VL2_Batterie.pdf", kind: .lecture, number: 2, title: "Batterie", keywords: ["Batterie", "Zelle", "Kapazität"],
                formulas: [FormulaEntry(expression: "U = R·I", label: nil, symbols: [], pageIndex: 4)],
                hints: [KeyPoint(text: "Die Kapazität ist klausurrelevant.", kind: .keyPoint, pageIndex: 3, score: 1)]),
            doc("Übungen/Blatt_2.pdf", kind: .exercise, number: 2, title: "Batteriezellen", keywords: ["Batterie", "Kapazität"],
                tasks: [ExerciseTask(number: "1", title: "Kapazität", pageIndex: 0, endPageIndex: 0, parts: ["a"], points: 5,
                                     keywords: ["Kapazität", "Zelle"])]),
            doc("Übungen/Blatt_1.pdf", kind: .exercise, number: 1, title: "Ohm", keywords: ["Widerstand", "Spannung"]),
            doc("Übungen/Blatt_1_Loesung.pdf", kind: .solution, number: 1, title: "Ohm", keywords: ["Widerstand"]),
            doc("Altklausuren/SS23.pdf", kind: .exam, title: "Klausur SS 2023", keywords: ["Batterie", "Kapazität", "Widerstand"]),
        ]
    }

    @Test func groupingSeparatesPracticeAndExams() {
        let documents = sampleDocuments
        let groups = ModuleGrouper.groups(for: documents, mode: .structured)
        #expect(groups.map(\.title) == ["Grundlagen", "Batterie", ModuleGrouper.exercisesTitle, ModuleGrouper.examsTitle])
        let byID = Dictionary(documents.map { ($0.id, $0.relativePath) }, uniquingKeysWith: { a, _ in a })
        #expect(groups[2].documentIDs.compactMap { byID[$0] }
                == ["Übungen/Blatt_1.pdf", "Übungen/Blatt_1_Loesung.pdf", "Übungen/Blatt_2.pdf"])
        #expect(groups[2].kind == .exercise)
    }

    @Test func outlineShowsBadgesAndExtractedTitles() {
        var index = ModuleIndex(moduleNodeID: UUID(), mode: .structured)
        index.documents = sampleDocuments
        index.groups = ModuleGrouper.groups(for: index.documents, mode: .structured)
        let sections = ModuleOutline.sections(for: index)
        let practice = sections.first { $0.kind == .exercise }
        #expect(practice?.rows.map(\.badge) == ["Ü 1", "Lösung 1", "Ü 2"])
        #expect(practice?.rows.map(\.title) == ["Ohm", "Ohm", "Batteriezellen"])
    }

    @Test func guideCollectsAndRanks() {
        var index = ModuleIndex(moduleNodeID: UUID(), mode: .structured)
        index.documents = sampleDocuments
        index.groups = ModuleGrouper.groups(for: index.documents, mode: .structured)
        let guide = StudyGuide.make(from: index, moduleName: "Elektromobilität")
        #expect(guide.formulas.count == 1, "gleiche Formel aus VL2 wird zusammengeführt")
        #expect(guide.formulas[0].chapterTitle == "VL 1: Grundlagen")
        #expect(guide.glossary.map(\.definition.term) == ["Spannung"])
        #expect(guide.focus.first?.term == "Kapazität" || guide.focus.first?.term == "Batterie", "\(guide.focus.map(\.term))")
        #expect(guide.focus.first { $0.term == "Kapazität" }?.hinted == true)
        #expect(guide.practice.count == 4)
        #expect(guide.practice.first { $0.document.title.hasPrefix("Übung 2") }?.relatedChapter == "VL 2: Batterie")
        #expect(guide.flashcards.map(\.kind) == [.definition, .formula])
        #expect(guide.lectureCount == 2 && guide.practiceCount == 2 && guide.examCount == 1)
        #expect(guide.overview.contains("Elektromobilität umfasst 2 Vorlesungsunterlagen, 2 Übungsblätter und 1 Altklausur."))

        let markdown = StudyGuideExport.markdown(guide)
        #expect(markdown.contains("# Elektromobilität – Lernzettel"))
        #expect(markdown.contains("## Formelsammlung"))
        #expect(markdown.contains("**Ohmsches Gesetz:** `U = R · I`"))
    }

    /// Vollständig ausgewertete Datei: Rohfunde verschwinden aus dem Lernzettel, „Original“ zeigt sie weiter.
    @Test func deepDocumentsShowOnlyAIFindings() {
        let id = UUID()
        func topic(_ title: String, ai: String? = nil) -> Topic {
            Topic(title: title, level: 0, documentID: id, pageIndex: 0, keyPoints: [], subtopics: [], aiExplanation: ai)
        }
        func term(_ t: String, _ e: String) -> DefinitionEntry { DefinitionEntry(term: t, explanation: e, pageIndex: 0) }
        var d = doc("VL_1.pdf", kind: .lecture, number: 1, title: "Antrieb", keywords: ["Elektrische", "Pause"])
        d.topics = [topic("Kurze Pause"), topic("Feldschwächung", ai: "Über der Eckdrehzahl sinkt der Fluss.")]
        d.notes = .empty
        d.notes?.definitions = [term("Anmeldeschluss", "Anmeldeschluss ist der 14.11.")]
        d.notes?.formulas = [FormulaEntry(expression: "Kosten = 18", symbols: [], pageIndex: 0)]
        d.notes?.aiTerms = [term("Feldschwächung", "Betrieb oberhalb der Eckdrehzahl.")]
        d.notes?.aiFormulas = [FormulaEntry(expression: "P = M · ω", label: "Leistung", symbols: [], pageIndex: 0)]
        d.notes?.aiKeyPoints = [KeyPoint(text: "Feldschwächung senkt das Moment.", kind: .keyPoint, pageIndex: 0, score: 1)]
        d.notes?.aiExamFocus = ["Feldschwächung erklären können"]
        d.notes?.aiRefinedAt = Date(timeIntervalSince1970: 0)
        d.notes?.aiDepth = "deep"
        var source = d
        source.id = UUID(); source.relativePath = "Quelle.pdf"
        source.topics = [topic("Impressum")]
        source.notes?.aiKeyPoints = []; source.notes?.aiTerms = []; source.notes?.aiFormulas = []
        var index = ModuleIndex(moduleNodeID: UUID(), mode: .unstructured)
        index.documents = [d, source]

        let guide = StudyGuide.make(from: index, moduleName: "EM")
        #expect(guide.glossary.map(\.definition.term) == ["Feldschwächung"])
        #expect(guide.formulas.map(\.formula.expression) == ["P = M · ω"])
        #expect(guide.chapters.flatMap(\.documents).flatMap(\.topics).map(\.title) == ["Feldschwächung"])
        #expect(guide.focus.map(\.term) == ["Feldschwächung"])

        let original = StudyGuide.make(from: index, moduleName: "EM", useAI: false)
        #expect(original.glossary.map(\.definition.term) == ["Anmeldeschluss"])
        #expect(original.chapters.flatMap(\.documents).flatMap(\.topics).count == 3)

        // Nur teilweise ausgewertet: die eingebaute Analyse bleibt als Ergänzung sichtbar.
        index.documents[0].notes?.aiDepth = nil
        #expect(StudyGuide.make(from: index, moduleName: "EM").glossary.count == 2)
    }

    @Test func leitnerScheduling() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var card = CardState()
        #expect(card.isDue(at: start))
        card = card.reviewed(knewIt: true, at: start)
        #expect(card.box == 1)
        #expect(!card.isDue(at: start.addingTimeInterval(3600)))
        #expect(card.isDue(at: start.addingTimeInterval(86_400)))
        card = card.reviewed(knewIt: true, at: start).reviewed(knewIt: false, at: start)
        #expect(card.box == 0 && card.lapses == 1)
        #expect(card.isDue(at: start.addingTimeInterval(601)))
    }

    @Test func progressDecodesTolerantly() throws {
        let id = UUID()
        let json = #"{"moduleNodeID":"\#(id.uuidString)","topics":{"a.pdf#x":"understood"}}"#
        let decoded = try JSONDecoder().decode(StudyProgress.self, from: Data(json.utf8))
        #expect(decoded.topics["a.pdf#x"] == .understood)
        #expect(decoded.cards.isEmpty && decoded.doneTasks.isEmpty)
        #expect(decoded.status(documentPath: "a.pdf", topicTitle: "X") == .understood)
    }
}
