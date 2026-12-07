import Foundation
import Testing
@testable import UniSheets

@Suite("Analyse: Sprache & Ranking")
struct LanguageRankingTests {
    @Test func pageRankFavoursHub() {
        // Knoten 0 ist mit allen verbunden, 1–3 nur mit 0.
        let w: [[Double]] = [[0, 1, 1, 1], [1, 0, 0, 0], [1, 0, 0, 0], [1, 0, 0, 0]]
        let scores = Ranking.pageRank(weights: w)
        #expect(scores[0] == 1)
        #expect(scores[1] < scores[0])
    }

    @Test func cosineSimilarity() {
        #expect(Ranking.cosine(["a": 1, "b": 1], ["a": 1, "b": 1]) > 0.999)
        #expect(Ranking.cosine(["a": 1], ["b": 1]) == 0)
    }

    @Test func germanKeywords() {
        let text = [
            "Ein Sensor wandelt eine physikalische Messgröße in ein elektrisches Signal um.",
            "Der Sensor liefert das Signal an den Mikrocontroller.",
            "Typische Sensoren messen Temperatur, Druck oder Beschleunigung.",
            "Die Kalibrierung des Sensors verbessert die Genauigkeit der Messung.",
            "Ein Temperatursensor nutzt oft einen temperaturabhängigen Widerstand.",
        ]
        let processor = TextProcessor()
        let tokens = processor.tokenize(text, language: .german)
        #expect(tokens.count == text.count)
        let ranking = Ranking.keywordTextRank(tokens)
        let top = ranking.prefix(5).map(\.term)
        #expect(top.contains { $0.hasPrefix("sensor") }, "Top-Begriffe: \(top)")
        #expect(!top.contains("der") && !top.contains("ein"))
    }

    @Test func definitionsAndFormulas() {
        #expect(KeyPointClassifier.isDefinition("Ein Sensor ist ein Bauteil, das physikalische Größen erfasst."))
        #expect(KeyPointClassifier.isDefinition("Definition: Eine Regelstrecke ist der zu regelnde Teil der Anlage."))
        #expect(KeyPointClassifier.isDefinition("Unter Regelung versteht man einen geschlossenen Wirkungsablauf."))
        #expect(KeyPointClassifier.isDefinition("A sensor is a device that detects changes in its environment."))
        #expect(!KeyPointClassifier.isDefinition("Die Messwerte werden anschließend gefiltert und gespeichert."))
        #expect(KeyPointClassifier.kind(of: "U = R · I") == .formula)
        #expect(KeyPointClassifier.kind(of: "Sensoren wandeln Messgrößen in elektrische Signale um.") == .keyPoint)
    }
}

@Suite("Analyse: Struktur & Themen")
struct StructureTests {
    /// Foliensatz: Titelfolie, Thema über zwei Folien (Forts.), zweites Thema, Literatur, Fußzeile auf jeder Folie.
    static let slideDeck = ExtractedDocument(pages: [
        TestDocuments.page(0, [("Regelungstechnik", 36), ("Prof. Dr. Beispiel", 18), ("Wintersemester", 14)]),
        TestDocuments.page(1, [
            ("Was ist ein Sensor?", 28),
            ("• Ein Sensor ist ein Bauteil, das physikalische Größen erfasst.", 18),
            ("• Sensoren wandeln Messgrößen in elektrische Signale um.", 18),
            ("• Die Genauigkeit eines Sensors hängt von der Kalibrierung ab.", 18),
            ("Hochschule Beispiel | Regelungstechnik", 10), ("2", 10),
        ]),
        TestDocuments.page(2, [
            ("Was ist ein Sensor? (Forts.)", 28),
            ("• Aktive Sensoren benötigen eine externe Energieversorgung.", 18),
            ("• Passive Sensoren erzeugen das Signal ohne Hilfsenergie.", 18),
            ("• Beispiele sind Thermoelemente und Fotodioden im Labor.", 18),
            ("Hochschule Beispiel | Regelungstechnik", 10), ("3", 10),
        ]),
        TestDocuments.page(3, [
            ("Aktoren", 28),
            ("• Aktoren setzen elektrische Signale in Bewegung um.", 18),
            ("• Ein Elektromotor ist ein typischer Aktor in Regelkreisen.", 18),
            ("• Ventile steuern den Durchfluss in hydraulischen Anlagen.", 18),
            ("Hochschule Beispiel | Regelungstechnik", 10), ("4", 10),
        ]),
        TestDocuments.page(4, [
            ("Literatur", 28),
            ("Lunze: Regelungstechnik 1, Springer Vieweg.", 18),
            ("Hochschule Beispiel | Regelungstechnik", 10), ("5", 10),
        ]),
    ], metadataTitle: "Microsoft PowerPoint - VL1.pptx")

    @Test func slideHeadingsMergeContinuationAndSkipBoilerplate() {
        let structured = DocumentStructurer().structure(Self.slideDeck, fileName: "VL1_Sensoren.pdf")
        #expect(structured.title == "Regelungstechnik")
        let visible = structured.headings.filter { !$0.isIgnored }
        #expect(visible.map(\.title) == ["Was ist ein Sensor?", "Aktoren"])
        #expect(structured.headings.contains { $0.title == "Literatur" && $0.isIgnored })
        #expect(!structured.units.contains { $0.text.contains("Hochschule Beispiel") })
        #expect(structured.units.allSatisfy { !$0.text.hasPrefix("•") })
    }

    @Test func analyzerBuildsTopicsWithPageReferences() {
        let document = DocumentAnalyzer().build(from: Self.slideDeck, fileName: "VL1_Sensoren.pdf", relativePath: "VL1_Sensoren.pdf",
                                               fileType: .pdf, fingerprint: FileFingerprint(size: 1, modifiedAt: .distantPast))
        #expect(document.topics.map(\.title) == ["Was ist ein Sensor?", "Aktoren"])
        let sensor = document.topics[0]
        #expect(sensor.pageIndex == 1)
        #expect(sensor.endPageIndex == 2)
        #expect(!sensor.keyPoints.isEmpty)
        #expect(sensor.keyPoints.allSatisfy { (1...2).contains($0.pageIndex) })
        #expect(sensor.keyPoints.contains { $0.kind == .definition && $0.text.hasPrefix("Ein Sensor ist ein Bauteil") })
        #expect(sensor.keyPoints.allSatisfy { (0...1).contains($0.score) })
        #expect(document.topics[1].keyPoints.allSatisfy { $0.pageIndex == 3 })
        #expect(!document.keywords.isEmpty)
        // Literatur-Folie erzeugt kein Thema und landet nicht in „Aktoren“.
        #expect(!document.topics[1].keyPoints.contains { $0.text.contains("Lunze") })
    }

    @Test func numberedDocumentHierarchy() {
        let p = { (i: Int, lines: [(String, Double)]) in TestDocuments.page(i, landscape: false, lines) }
        let body = "Dieser Abschnitt beschreibt die Grundlagen der Regelungstechnik ausführlich und verständlich."
        let doc = ExtractedDocument(pages: [
            p(0, [("1 Einleitung", 16), (body, 11), (body, 11), ("1.1 Motivation", 13), (body, 11), (body, 11)]),
            p(1, [("2 Grundlagen", 16), (body, 11), (body, 11), ("2.1 Der Regelkreis", 13), (body, 11)]),
        ], metadataTitle: "Skript Regelungstechnik")
        let analyzed = DocumentAnalyzer().build(from: doc, fileName: "Skript.pdf", relativePath: "Skript.pdf", fileType: .pdf,
                                                fingerprint: FileFingerprint(size: 1, modifiedAt: .distantPast))
        #expect(analyzed.title == "Skript Regelungstechnik")
        #expect(analyzed.topics.map(\.title) == ["1 Einleitung", "2 Grundlagen"])
        #expect(analyzed.topics[0].subtopics.map(\.title) == ["1.1 Motivation"])
        #expect(analyzed.topics[1].subtopics.first?.pageIndex == 1)
    }

    @Test func fallbackTopicsWithoutHeadings() {
        let sentences = [
            "Die Übertragungsfunktion beschreibt das dynamische Verhalten eines linearen Systems im Bildbereich.",
            "Pole und Nullstellen bestimmen die Stabilität des Systems deutlich.",
            "Das Bode-Diagramm zeigt Amplitudengang und Phasengang über der Frequenz.",
            "Die Sprungantwort zeigt das Einschwingverhalten eines Regelkreises.",
            "Ein PID-Regler kombiniert proportionale, integrale und differenzierende Anteile.",
            "Die Regelabweichung soll im stationären Zustand möglichst verschwinden.",
            "Totzeiten verschlechtern die Stabilität geschlossener Regelkreise erheblich.",
            "Der Frequenzgang ergibt sich aus der Übertragungsfunktion für imaginäre Argumente.",
            "Das Nyquist-Kriterium prüft die Stabilität anhand der Ortskurve.",
            "Störgrößen wirken von außen auf die Regelstrecke ein und verfälschen den Istwert.",
            "Eine Kaskadenregelung verbessert das Störverhalten bei langsamen Strecken.",
            "Digitale Regler arbeiten mit einer festen Abtastzeit auf dem Mikrocontroller.",
        ]
        let pages = (0..<6).map { TestDocuments.page($0, landscape: false, [(sentences[$0 * 2], 11), (sentences[$0 * 2 + 1], 11)]) }
        let analyzed = DocumentAnalyzer().build(from: ExtractedDocument(pages: pages, metadataTitle: nil), fileName: "notizen_2.pdf",
                                                relativePath: "notizen_2.pdf", fileType: .pdf,
                                                fingerprint: FileFingerprint(size: 1, modifiedAt: .distantPast))
        #expect(analyzed.title == "notizen 2")
        #expect(!analyzed.topics.isEmpty)
        #expect(analyzed.topics.allSatisfy { !$0.title.isEmpty })
    }
}

@Suite("Analyse: Dateiformate (PDFKit, Office, Vision)")
struct FileFormatTests {
    @Test func pdfFontHierarchyEndToEnd() throws {
        let dir = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "VL2_Aktoren.pdf")
        typealias L = TestDocuments.Line
        try TestDocuments.writePDF(to: url, pages: [
            [L(text: "Aktoren und Stellglieder", size: 34, bold: true), L(text: "Vorlesung 2", size: 16)],
            [L(text: "Elektromotoren", size: 28, bold: true),
             L(text: "Ein Elektromotor ist ein Aktor, der elektrische Energie in Bewegung umsetzt.", size: 16),
             L(text: "Gleichstrommotoren lassen sich über die Ankerspannung einfach regeln.", size: 16),
             L(text: "Schrittmotoren bewegen sich in festen Winkelschritten ohne Sensor.", size: 16)],
            [L(text: "Ventile", size: 28, bold: true),
             L(text: "Ventile steuern den Durchfluss von Flüssigkeiten und Gasen.", size: 16),
             L(text: "Proportionalventile erlauben eine stufenlose Einstellung des Durchflusses.", size: 16),
             L(text: "Magnetventile schalten den Durchfluss nur ein oder aus.", size: 16)],
        ], landscape: true)
        let analyzed = try DocumentAnalyzer().analyzeDetailed(fileAt: url, relativePath: "VL2_Aktoren.pdf", fileType: .pdf).document
        #expect(analyzed.pageCount == 3)
        #expect(!analyzed.usedOCR)
        #expect(analyzed.title == "Aktoren und Stellglieder")
        #expect(analyzed.topics.map(\.title) == ["Elektromotoren", "Ventile"])
        #expect(analyzed.topics.first?.pageIndex == 1)
        #expect(analyzed.topics.last?.keyPoints.allSatisfy { $0.pageIndex == 2 } == true)
    }

    @Test func pptxSlidesAndTitles() throws {
        let dir = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "VL3.pptx")
        try TestDocuments.writePPTX(to: url, title: "Signalverarbeitung", slides: [
            ("Signalverarbeitung", ["Vorlesung 3"]),
            ("Abtastung", ["Das Abtasttheorem verlangt die doppelte Signalfrequenz.", "Aliasing entsteht bei zu geringer Abtastrate des Signals."]),
            ("Filter", ["Ein Tiefpass ist ein Filter, der hohe Frequenzen dämpft.", "Digitale Filter arbeiten auf abgetasteten Signalwerten."]),
        ])
        let analyzed = try DocumentAnalyzer().analyzeDetailed(fileAt: url, relativePath: "VL3.pptx", fileType: .pptx).document
        #expect(analyzed.pageCount == 3)
        #expect(analyzed.title == "Signalverarbeitung")
        #expect(analyzed.topics.map(\.title) == ["Abtastung", "Filter"])
        #expect(analyzed.topics[1].keyPoints.contains { $0.kind == .definition })
    }

    @Test func docxHeadingsBySize() throws {
        let dir = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "Zusammenfassung.docx")
        typealias L = TestDocuments.Line
        let body = "Die Laplace-Transformation überführt Differentialgleichungen in algebraische Gleichungen im Bildbereich."
        try TestDocuments.writeDOCX(to: url, lines: [
            L(text: "Laplace-Transformation", size: 20, bold: true), L(text: body), L(text: body),
            L(text: "Stabilität", size: 20, bold: true), L(text: "Ein System ist stabil, wenn alle Pole in der linken Halbebene liegen."),
            L(text: "Die Stabilität lässt sich mit dem Hurwitz-Kriterium prüfen."),
        ])
        let analyzed = try DocumentAnalyzer().analyzeDetailed(fileAt: url, relativePath: "Zusammenfassung.docx", fileType: .docx).document
        #expect(analyzed.topics.map(\.title).contains("Stabilität"))
    }

    @Test func visionOCRReadsImageAndFindsExamDate() throws {
        let dir = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "pruefungsplan.png")
        let year = TestDocuments.nextYear
        try TestDocuments.writePNG(to: url, lines: [
            "Prüfungsplan",
            "Mathematik 2    10.02.\(year)    08:00    HS 1",
            "Regelungstechnik    15.02.\(year)    10:00    HS 3",
        ])
        let extracted = try ImageTextExtractor().extract(from: url)
        #expect(extracted.usedOCR)
        #expect(extracted.pages[0].plainText.contains("Regelungstechnik"))
        let candidates = try ExamDateExtractor().extract(fromFileAt: url, moduleName: "Regelungstechnik")
        let best = try #require(candidates.first)
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour], from: best.examDate.date)
        #expect(parts.day == 15 && parts.month == 2 && parts.year == year && parts.hour == 10)
        #expect(best.examDate.source == .extractedFromImage)
    }
}

@Suite("Analyse: Modul-Sortierung & inkrementelle Analyse")
struct ModuleAnalysisTests {
    private func doc(_ path: String, title: String = "Dokument", keywords: [String] = [], pages: Int = 10) -> IndexedDocument {
        IndexedDocument(relativePath: path, fileType: .pdf, fingerprint: FileFingerprint(size: 1, modifiedAt: .distantPast),
                        pageCount: pages, title: title, usedOCR: false, keywords: keywords, topics: [], analyzedAt: .distantPast)
    }

    @Test func structuredGroupsAreChronological() {
        let docs = [doc("VL10_Zustandsraum.pdf"), doc("VL2 - Sensoren.pdf"), doc("VL1/Folien.pdf", title: "Einführung in die Regelungstechnik"),
                    doc("VL1/Übung.pdf", pages: 2), doc("Formelsammlung.pdf")]
        let groups = ModuleGrouper.groups(for: docs, mode: .structured)
        #expect(groups.map(\.number) == [1, 2, 10, nil])
        #expect(groups[0].title == "Einführung in die Regelungstechnik")
        #expect(groups[0].documentIDs.count == 2)
        #expect(groups[1].title == "Sensoren")
        #expect(groups[2].title == "Zustandsraum")
        #expect(groups[3].title == ModuleGrouper.otherFilesTitle)
    }

    @Test func unstructuredGroupsClusterByContent() {
        let docs = [
            doc("Altklausuren/2023.pdf"), doc("Altklausuren/2024.pdf"),
            doc("bode.pdf", title: "Bode", keywords: ["Bode-Diagramm", "Frequenzgang", "Amplitude", "Phase"]),
            doc("nyquist.pdf", title: "Nyquist", keywords: ["Nyquist-Kriterium", "Frequenzgang", "Phase", "Stabilität"]),
            doc("sensor.pdf", title: "Sensorik", keywords: ["Sensor", "Messung", "Kalibrierung"]),
            doc("messung.pdf", title: "Messtechnik", keywords: ["Messung", "Sensor", "Messfehler"]),
        ]
        let groups = ModuleGrouper.groups(for: docs, mode: .unstructured)
        #expect(groups.first?.title == "Altklausuren")
        let ids = Dictionary(uniqueKeysWithValues: docs.map { ($0.relativePath, $0.id) })
        #expect(groups.contains { Set($0.documentIDs) == [ids["bode.pdf"]!, ids["nyquist.pdf"]!] })
        #expect(groups.contains { Set($0.documentIDs) == [ids["sensor.pdf"]!, ids["messung.pdf"]!] })
    }

    @Test func groupIDsSurviveRegrouping() {
        let docs = [doc("VL1.pdf"), doc("VL2.pdf")]
        let first = ModuleGrouper.groups(for: docs, mode: .structured)
        let second = ModuleGrouper.groups(for: docs + [doc("VL3.pdf")], mode: .structured, previous: first)
        #expect(second[0].id == first[0].id && second[1].id == first[1].id)
    }

    /// Große PDFs werden abschnittsweise neu geöffnet (Speicher) – das Ergebnis muss gleich bleiben.
    @Test func reopeningLargePDFKeepsEveryPage() throws {
        let dir = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "Skript.pdf")
        try TestDocuments.writePDF(to: file, pages: (1...7).map {
            [TestDocuments.Line(text: "Abschnitt \($0)", size: 24, bold: true),
             TestDocuments.Line(text: "Inhalt der Seite \($0) mit ausreichend viel Text für die Textebene.", size: 12)]
        })
        var chunked = PDFTextExtractor()
        chunked.pagesPerDocumentInstance = 2
        let whole = try PDFTextExtractor().extract(from: file)
        let parts = try chunked.extract(from: file)
        #expect(parts.pages.map(\.index) == Array(0..<7))
        #expect(parts.pages.map(\.plainText) == whole.pages.map(\.plainText))
        #expect(parts.pages.flatMap { $0.lines.map(\.fontSize) } == whole.pages.flatMap { $0.lines.map(\.fontSize) })
    }

    /// Der Index wird als JSON ohne Sekundenbruchteile gespeichert. Nach einem Neustart dürfen
    /// unveränderte Dateien trotzdem nicht erneut analysiert werden.
    @Test(arguments: [0.0, 0.25, 0.75])
    func reloadedIndexIsNotReanalyzed(_ fraction: Double) async throws {
        let module = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: module) }
        let file = module.appending(path: "VL1.pdf")
        try TestDocuments.writePDF(to: file, pages: [[TestDocuments.Line(text: "Regelkreis", size: 26, bold: true)]])
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_760_000_000 + fraction)],
                                              ofItemAtPath: file.path(percentEncoded: false))

        let engine = ModuleAnalysisEngine()
        let moduleID = UUID()
        let first = try await engine.analyze(moduleURL: module, moduleNodeID: moduleID, moduleName: "M", existing: nil)
        let store = JSONFileStore()
        let json = module.appending(path: ".index.json")
        try await store.save(first.index, to: json)
        let reloaded = try #require(await store.load(ModuleIndex.self, from: json))

        let second = try await engine.analyze(moduleURL: module, moduleNodeID: moduleID, moduleName: "M", existing: reloaded)
        #expect(!second.changed)
        #expect(second.analyzedFiles == 0)
    }

    @Test func incrementalModuleAnalysis() async throws {
        let module = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: module) }
        let year = TestDocuments.nextYear
        typealias L = TestDocuments.Line
        try TestDocuments.writePDF(to: module.appending(path: "VL1 Einführung.pdf"), pages: [
            [L(text: "Einführung", size: 32, bold: true)],
            [L(text: "Organisatorisches", size: 26, bold: true),
             L(text: "Klausur: 15.02.\(year), 10:00–11:30 Uhr, Raum A1.02", size: 16),
             L(text: "Anmeldung zur Klausur bis 01.12.\(year - 1) im Portal.", size: 16)],
            [L(text: "Regelkreis", size: 26, bold: true),
             L(text: "Ein Regelkreis ist ein geschlossener Wirkungsablauf mit Rückführung.", size: 16),
             L(text: "Die Regelabweichung ist die Differenz aus Sollwert und Istwert.", size: 16)],
        ], landscape: true)
        let vl2 = module.appending(path: "VL2 Sensoren.pdf")
        try TestDocuments.writePDF(to: vl2, pages: [
            [L(text: "Sensoren", size: 32, bold: true)],
            [L(text: "Messprinzipien", size: 26, bold: true),
             L(text: "Ein Sensor ist ein Bauteil, das physikalische Größen erfasst.", size: 16),
             L(text: "Resistive Sensoren ändern ihren Widerstand mit der Messgröße.", size: 16)],
        ], landscape: true)

        let engine = ModuleAnalysisEngine()
        let moduleID = UUID()
        let first = try await engine.analyze(moduleURL: module, moduleNodeID: moduleID, moduleName: "Regelungstechnik", existing: nil)
        #expect(first.changed)
        #expect(first.analyzedFiles == 2)
        #expect(first.index.mode == .structured)
        #expect(first.index.groups.map(\.number) == [1, 2])
        let exam = try #require(first.index.examDate)
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour], from: exam.date)
        #expect(parts.year == year && parts.month == 2 && parts.day == 15 && parts.hour == 10)
        #expect(exam.durationMinutes == 90)
        #expect(exam.location == "Raum A1.02")

        // Zweiter Lauf ohne Änderungen: nichts zu tun.
        let second = try await engine.analyze(moduleURL: module, moduleNodeID: moduleID, moduleName: "Regelungstechnik", existing: first.index)
        #expect(!second.changed)

        // Geänderte Datei → nur diese neu, ID bleibt stabil; neue Datei kommt dazu.
        try TestDocuments.writePDF(to: vl2, pages: [
            [L(text: "Sensoren", size: 32, bold: true)],
            [L(text: "Kalibrierung", size: 26, bold: true),
             L(text: "Die Kalibrierung vergleicht Messwerte mit einem Referenznormal.", size: 16),
             L(text: "Kalibrierte Sensoren liefern genauere Messergebnisse im Betrieb.", size: 16)],
        ], landscape: true)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: vl2.path(percentEncoded: false))
        try TestDocuments.writePDF(to: module.appending(path: "VL3 Aktoren.pdf"), pages: [
            [L(text: "Aktoren", size: 32, bold: true)],
            [L(text: "Motoren", size: 26, bold: true), L(text: "Ein Elektromotor ist ein typischer Aktor im Regelkreis.", size: 16)],
        ], landscape: true)
        let third = try await engine.analyze(moduleURL: module, moduleNodeID: moduleID, moduleName: "Regelungstechnik", existing: second.index)
        #expect(third.changed)
        #expect(third.analyzedFiles == 2)
        let oldVL2 = try #require(first.index.document(withRelativePath: "VL2 Sensoren.pdf"))
        let newVL2 = try #require(third.index.document(withRelativePath: "VL2 Sensoren.pdf"))
        #expect(oldVL2.id == newVL2.id)
        #expect(newVL2.topics.map(\.title) == ["Kalibrierung"])
        #expect(third.index.groups.map(\.number) == [1, 2, 3])
        #expect(third.index.groups[0].id == first.index.groups[0].id)
        #expect(third.index.examDate == first.index.examDate)

        // Datei gelöscht → fällt aus dem Index.
        try FileManager.default.removeItem(at: module.appending(path: "VL3 Aktoren.pdf"))
        let fourth = try await engine.analyze(moduleURL: module, moduleNodeID: moduleID, moduleName: "Regelungstechnik", existing: third.index)
        #expect(fourth.changed && fourth.index.documents.count == 2)
    }

    @Test func userDefinedModeIsKept() async throws {
        let module = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: module) }
        for name in ["VL1.pdf", "VL2.pdf"] {
            try TestDocuments.writePDF(to: module.appending(path: name), pages: [[TestDocuments.Line(text: "Inhalt der Vorlesung zur Regelung von Systemen.", size: 14)]])
        }
        var index = ModuleIndex(moduleNodeID: UUID(), mode: .unstructured)
        index.modeIsUserDefined = true
        let result = try await ModuleAnalysisEngine().analyze(moduleURL: module, moduleNodeID: index.moduleNodeID,
                                                              moduleName: "Test", existing: index)
        #expect(result.index.mode == .unstructured)
    }
}

@Suite("Alle Dateien analysieren")
@MainActor
struct AnalyzeEverythingTests {
    private func waitUntilIdle(_ model: AppModel) async throws {
        for _ in 0..<600 where model.analysis.isWorking { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!model.analysis.isWorking)
    }

    /// Bereits analysierte, unveränderte Dateien werden nicht erneut gelesen; neue und geänderte schon.
    @Test func skipsUnchangedFiles() async throws {
        let base = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appending(path: "Uni")
        let moduleURL = root.appending(path: "Inhalt/1. Semester/Regelungstechnik")
        try FileManager.default.createDirectory(at: moduleURL, withIntermediateDirectories: true)
        func write(_ name: String, _ title: String) throws {
            try TestDocuments.writePDF(to: moduleURL.appending(path: name),
                                       pages: [[TestDocuments.Line(text: title, size: 26, bold: true)]])
        }
        try write("VL1.pdf", "Regelkreis")
        try write("VL2.pdf", "Sensoren")

        let model = AppModel(paths: AppSupportPaths(base: base.appending(path: "Support")))
        await model.load()
        let docs = try #require(model.graph.systemNode(.documents)).id
        await model.link(docs, to: root, autoScan: true)
        model.analysis.enqueueAllModules()
        try await waitUntilIdle(model)
        let module = try #require(model.graph.allNodes.first { $0.kind == .module })
        func documents() async -> [String: IndexedDocument] {
            let list = await model.analysis.loadIndex(for: module.id)?.documents ?? []
            return Dictionary(uniqueKeysWithValues: list.map { ($0.relativePath, $0) })
        }
        let first = await documents()
        #expect(first.keys.sorted() == ["VL1.pdf", "VL2.pdf"])

        try await Task.sleep(for: .milliseconds(1100))
        try write("VL2.pdf", "Sensoren und Aktoren in der Praxis")
        try write("VL3.pdf", "Stabilität")
        model.analysis.analyzeEverything()
        try await waitUntilIdle(model)

        let second = await documents()
        #expect(second.keys.sorted() == ["VL1.pdf", "VL2.pdf", "VL3.pdf"])
        #expect(second["VL1.pdf"]?.analyzedAt == first["VL1.pdf"]?.analyzedAt)
        #expect(second["VL2.pdf"]?.analyzedAt != first["VL2.pdf"]?.analyzedAt)
    }
}
