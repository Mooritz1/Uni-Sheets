import Foundation
import PDFKit
import Testing
@testable import UniSheets

/// Spiegelt `windows/tests/localai.test.ts`: beide Plattformen planen, lesen und übernehmen KI-Antworten gleich.
@Suite("Lokale KI (Einstellungen, Planung, Auswertung, Karten)")
struct LocalAITests {
    // MARK: Einstellungen

    @Test func settingsDecodeTolerantly() throws {
        let json = #"{"provider":"openai","baseURL":"","model":" qwen3.5:4b ","vision":false,"keepAliveMinutes":999}"#
        let s = try JSONDecoder().decode(LocalAISettings.self, from: Data(json.utf8))
        #expect(s.provider == .openAI)
        #expect(s.baseURL == LocalAISettings.defaultOpenAIURL)
        #expect(s.model == "qwen3.5:4b")
        #expect(s.vision == false)
        #expect(s.notes == true)
        #expect(s.keepAliveMinutes == 60)
        let unknown = try JSONDecoder().decode(LocalAISettings.self, from: Data(#"{"provider":"cloud"}"#.utf8))
        #expect(unknown.provider == .apple)
        #expect(!LocalAISettings().isServerConfigured)
        var ollama = LocalAISettings()
        ollama.provider = .ollama
        ollama.model = "qwen3.5:4b"
        #expect(ollama.isServerConfigured)
    }

    @Test func oldSettingsMigrateToLocalAI() throws {
        let old = #"{"aiNotesEnabled":false,"useLocalAIIfAvailable":true}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(old.utf8))
        #expect(s.localAI.notes == false)
        #expect(s.localAI.explanations == true)
        #expect(s.localAI.provider == .apple)
        #expect(s.showAIContent == true)
    }

    @Test func loopbackAndRecommendation() {
        #expect(LocalAISettings.isLoopback("http://127.0.0.1:11434"))
        #expect(LocalAISettings.isLoopback("http://localhost:1234/v1"))
        #expect(LocalAISettings.isLoopback("http://[::1]:11434"))
        #expect(!LocalAISettings.isLoopback("http://192.168.0.5:11434"))
        #expect(!LocalAISettings.isLoopback("kaputt"))
        #expect(CatalogModel.recommended(forRAMGB: 8).id == "qwen3.5:2b")
        #expect(CatalogModel.recommended(forRAMGB: 16).id == "qwen3.5:4b")
        #expect(CatalogModel.recommended(forRAMGB: 24).id == "qwen3.5:4b")
        #expect(CatalogModel.recommended(forRAMGB: 64).id == "qwen3.5:9b")
        #expect(LocalAIClient.ollamaBase("http://127.0.0.1:11434/v1/") == "http://127.0.0.1:11434")
        #expect(LocalAIClient.openAIBase("http://127.0.0.1:1234") == "http://127.0.0.1:1234/v1")
        #expect(LocalAIClient.openAIBase("http://127.0.0.1:1234/v1") == "http://127.0.0.1:1234/v1")
        #expect(LocalAISetup.sameModel("gemma4", "gemma4:latest"))
        #expect(!LocalAISetup.sameModel("qwen3.5:4b", "qwen3.5:9b"))
    }

    // MARK: Planung

    static let sections = [
        AISection(title: "A", firstPage: 2, lastPage: 5, text: "…", topicID: UUID()),
        AISection(title: "B", firstPage: 6, lastPage: 9, text: "…", topicID: UUID()),
    ]
    static let batch = AIBatch(sections: sections, imagePages: [])

    @Test func autoChoicePrefersRecommendedThenCatalog() {
        #expect(CatalogModel.autoChoice(installed: ["llava:7b", "qwen3.5:4b"], recommended: "qwen3.5:4b") == "qwen3.5:4b")
        #expect(CatalogModel.autoChoice(installed: ["llava:7b", "qwen3.5:2b"], recommended: "qwen3.5:4b") == "qwen3.5:2b")
        #expect(CatalogModel.autoChoice(installed: ["llava:7b"], recommended: "qwen3.5:4b") == "llava:7b")
        #expect(CatalogModel.autoChoice(installed: [], recommended: "qwen3.5:4b") == nil)
    }

    /// Spiegel: „lange Themen: Unterthemen und Teilung an Seitengrenzen“ in `windows/tests/localai.test.ts`.
    @Test func longTopicsAreSplitAndNothingIsLost() async throws {
        var (doc, _) = try await Self.analyzedLecture()
        func topic(_ title: String, _ page: Int, _ subs: [Topic] = []) -> Topic {
            Topic(title: title, level: 0, documentID: doc.id, pageIndex: page, keyPoints: [], subtopics: subs)
        }
        doc.pageCount = 50
        doc.topics = [topic("Alles", 0, [topic("A", 2), topic("B", 20), topic("C", 20)])]
        let specs = LocalAIRefinement.sectionSpecs(doc)
        #expect(specs.map(\.title) == ["Alles", "A", "B"])
        #expect(specs.map(\.lastPage) == [1, 19, 49])
        let texts = (0..<50).map { "S\($0);".padding(toLength: 900, withPad: "x", startingAt: 0) }
        let batches = LocalAIPrompts.planBatches(LocalAIRefinement.fillSections(specs, pageTexts: texts, maxChars: 3_200),
                                                 pages: texts.enumerated().map { AIPageInfo(index: $0.offset, chars: $0.element.count, ocr: false) }, vision: false)
        let all = batches.flatMap(\.sections).map(\.text).joined()
        #expect((0..<50).allSatisfy { all.contains("S\($0);") })
    }

    @Test func batchesFollowBudgetAndPickImagePages() {
        let texts = (0..<10).map { i in i == 3 ? "" : String(repeating: "x", count: i == 7 ? 100 : 2_000) }
        let specs = [
            LocalAIRefinement.SectionSpec(title: "Einleitung", firstPage: 0, lastPage: 1),
            LocalAIRefinement.SectionSpec(title: "Ohm", firstPage: 2, lastPage: 5),
            LocalAIRefinement.SectionSpec(title: "Kirchhoff", firstPage: 6, lastPage: 9),
        ]
        let sections = LocalAIRefinement.fillSections(specs, pageTexts: texts)
        let pages = texts.enumerated().map { AIPageInfo(index: $0.offset, chars: $0.element.count, ocr: $0.offset == 8) }
        let batches = LocalAIPrompts.planBatches(sections, pages: pages, vision: true,
                                                 budget: AIBudget(charsPerCall: 6_500, charsPerSection: 3_200, sectionsPerCall: 6, imagesPerCall: 2))
        #expect(batches.count == 2)
        #expect(batches[0].sections.allSatisfy { $0.text.count <= 3_200 })
        #expect(batches[1].imagePages == [7, 8])
        #expect(LocalAIPrompts.planBatches(sections, pages: pages, vision: false).allSatisfy { $0.imagePages.isEmpty })
    }

    @Test func jsonIsReadWithFencesAndTruncation() {
        let fenced = LocalAIPrompts.extractJSON("Hier:\n```json\n{\"a\":1}\n```") as? [String: Any]
        #expect(fenced?["a"] as? Int == 1)
        let cut = LocalAIPrompts.extractJSON("{\"sections\":[{\"n\":1,\"summary\":\"Hallo Welt\"},{\"n\":2,\"summ") as? [String: Any]
        let list = cut?["sections"] as? [[String: Any]]
        #expect(list?.count == 2)
        #expect(list?.first?["summary"] as? String == "Hallo Welt")
        #expect(LocalAIPrompts.extractJSON("gar nichts") == nil)
    }

    // MARK: Antworten lesen

    @Test func notesAreParsedWithPages() {
        let json = """
            {"sections":[{"n":2,"summary":"**Kirchhoff** sagt, die Summe der Ströme ist null.","keyPoints":["- Knotenregel: Σ I = 0","kurz"]},
            {"n":1,"summary":"Das ohmsche Gesetz verknüpft U, R und I.","keyPoints":["U = R · I"]}],
            "terms":[{"term":"Widerstand:","explanation":"Maß für die Behinderung des Stromflusses.","page":3},{"term":"X","explanation":"zu kurz"},
            {"term":"Knoten","explanation":"Verbindungspunkt mehrerer Leiter.","page":99}]}
            """
        let r = LocalAIPrompts.parseNotes(json, batch: Self.batch)
        #expect(r.summaries == ["Das ohmsche Gesetz verknüpft U, R und I.", "Kirchhoff sagt, die Summe der Ströme ist null."])
        #expect(r.keyPoints.map(\.text) == ["Knotenregel: Σ I = 0", "U = R · I"])
        #expect(r.keyPoints.map(\.pageIndex) == [6, 2])
        #expect(r.terms.map(\.term) == ["Widerstand", "Knoten"])
        #expect(r.terms.map(\.pageIndex) == [2, 2])
        #expect(LocalAIPrompts.parseNotes("kaputt", batch: Self.batch).summaries == [nil, nil])
    }

    @Test func overviewAndImage() {
        let o = LocalAIPrompts.parseOverview(#"{"overview":"Die Vorlesung behandelt Gleichstromnetze und ihre Analyse mit Kirchhoff.","examFocus":["Knotenregel anwenden","x"]}"#)
        #expect(o.overview == "Die Vorlesung behandelt Gleichstromnetze und ihre Analyse mit Kirchhoff.")
        #expect(o.examFocus == ["Knotenregel anwenden"])
        let im = LocalAIPrompts.parseImage(#"{"title":"Tafelbild RC-Glied","overview":"Zeigt die Ladekurve eines Kondensators.","keyPoints":["τ = R · C bestimmt die Zeitkonstante"],"terms":[]}"#)
        #expect(im.title == "Tafelbild RC-Glied")
        #expect(im.keyPoints.count == 1)
    }

    @Test func cardsKeepUsefulOnesWithPages() {
        let json = """
            {"cards":[{"type":"basic","front":"Was besagt das ohmsche Gesetz?","back":"U = R · I","page":4,"tags":["Ohm"]},
            {"type":"cloze","text":"Die {{c1::Knotenregel}} besagt Σ I = 0.","page":50},
            {"type":"cloze","text":"ohne Lücke"},{"type":"basic","front":"Kurz","back":""}]}
            """
        let cards = LocalAIPrompts.parseCards(json, batch: Self.batch)
        #expect(cards.map(\.type) == [.basic, .cloze])
        #expect(cards.map(\.pageIndex) == [3, 2])
        #expect(cards[0].tags == ["Ohm"])
    }

    @Test func promptsContainSectionsPagesAndFormat() {
        var b = Self.batch
        b.imagePages = [3]
        let p = LocalAIPrompts.notesPrompt(documentTitle: "VL1", kind: .lecture, batch: b, part: 1, parts: 2)
        #expect(p.contains("[2] B (Seite 7–10)"))
        #expect(p.contains("Seiten 4"))
        #expect(p.contains("Teil 1 von 2"))
        let c = LocalAIPrompts.cardsPrompt(moduleTitle: "ET", documentTitle: "VL1", batch: Self.batch, count: 8, focus: nil, existingFronts: ["Alt?"])
        #expect(c.contains("- Alt?"))
    }

    // MARK: Übernahme

    static func analyzedLecture() async throws -> (IndexedDocument, URL) {
        let dir = try TestDocuments.temporaryDirectory()
        let url = dir.appending(path: "VL1_Gleichstrom.pdf")
        typealias L = TestDocuments.Line
        try TestDocuments.writePDF(to: url, pages: [
            [L(text: "Vorlesung 1: Gleichstromnetze", size: 26, bold: true), L(text: "Grundlagen der Elektrotechnik")],
            [L(text: "Ohmsches Gesetz", size: 22, bold: true),
             L(text: "Die Spannung U an einem Widerstand R ist proportional zum Strom I."),
             L(text: "Es gilt U = R · I. Der Widerstand wird in Ohm angegeben."),
             L(text: "Ein Widerstand von 100 Ohm bei 2 A ergibt eine Spannung von 200 V.")],
            [L(text: "Kirchhoffsche Regeln", size: 22, bold: true),
             L(text: "Knotenregel: Die Summe aller Ströme in einem Knoten ist null."),
             L(text: "Maschenregel: Die Summe aller Spannungen in einer Masche ist null."),
             L(text: "Mit beiden Regeln lassen sich lineare Netzwerke vollständig berechnen.")],
            [L(text: "Reihen- und Parallelschaltung", size: 22, bold: true),
             L(text: "In Reihe addieren sich Widerstände: R = R1 + R2."),
             L(text: "Parallel addieren sich die Leitwerte: 1/R = 1/R1 + 1/R2."),
             L(text: "Der Gesamtwiderstand einer Parallelschaltung ist kleiner als der kleinste Einzelwiderstand.")],
        ])
        let doc = try await DocumentAnalyzer().analyze(fileAt: url, relativePath: "VL1_Gleichstrom.pdf", fileType: .pdf)
        return (doc, url)
    }

    @Test func refinementIsAppliedAdditivelyAndCanBeCleared() async throws {
        let (doc, _) = try await Self.analyzedLecture()
        #expect(LocalAIRefinement.needsRefinement(doc))
        let specs = LocalAIRefinement.sectionSpecs(doc)
        #expect(!specs.isEmpty)
        let sections = LocalAIRefinement.fillSections(specs, pageTexts: Array(repeating: "t", count: doc.pageCount))
        let summaries: [String?] = sections.indices.map { "KI \($0)" }
        let batchResult = LocalAIPrompts.NotesResult(
            summaries: summaries,
            keyPoints: [("Punkt A", 1), ("punkt a", 2)],
            terms: [("R", "Widerstand in Ohm.", 1)])
        let out = LocalAIRefinement.Output(
            sections: sections,
            results: [batchResult],
            overview: "Neuer Überblick über alles.", examFocus: ["Knotenregel"], model: "qwen3.5:4b")
        let refined = LocalAIRefinement.apply(out, to: doc, now: Date(timeIntervalSince1970: 1_797_328_000))
        let notes = try #require(refined.notes)
        let withTopic = sections.enumerated().filter { $0.element.topicID != nil }
        #expect(notes.digests.contains { $0.aiSummary != nil } == !withTopic.isEmpty)
        #expect(notes.aiKeyPoints?.map(\.text) == ["Punkt A"])
        #expect(notes.aiTerms?.first?.term == "R")
        #expect(notes.aiOverview == "Neuer Überblick über alles.")
        #expect(notes.overview == doc.notes?.overview)
        #expect(notes.aiModel == "qwen3.5:4b")
        #expect(!LocalAIRefinement.needsRefinement(refined))
        #expect(LocalAIRefinement.progress([refined, doc]) == (done: 1, total: 2))
        var apple = refined
        apple.notes?.aiModel = nil
        #expect(!LocalAIRefinement.needsRefinement(apple))
        #expect(LocalAIRefinement.needsRefinement(apple, replacingApple: true))
        #expect(!LocalAIRefinement.needsRefinement(refined, replacingApple: true))
        let cleared = LocalAIRefinement.clear(refined)
        #expect(cleared.notes?.aiOverview == nil)
        #expect(cleared.notes?.digests.allSatisfy { $0.aiSummary == nil } == true)
        #expect(LocalAIRefinement.needsRefinement(cleared))
    }

    @Test func sourceLoaderReadsTextAndRendersPages() async throws {
        let (doc, url) = try await Self.analyzedLecture()
        let src = AISourceLoader.load(url, type: .pdf, sections: LocalAIRefinement.sectionSpecs(doc), vision: true)
        #expect(src.batches.flatMap(\.sections).last?.lastPage == 3)
        #expect(src.batches.flatMap(\.sections).contains { $0.text.contains("Knotenregel") })
        let page = try #require(PDFDocument(url: url)?.page(at: 0))
        let jpeg = try #require(AISourceLoader.pageJPEG(page))
        #expect(jpeg.count > 1_000)
        #expect(jpeg.starts(with: [0xFF, 0xD8]))
    }

    @Test func aiCardsLandInModuleDeckWithoutDuplicates() {
        var store = FlashStore()
        let module = UUID().uuidString
        let deck = store.ensureModuleDeck(moduleID: module, title: "Elektrotechnik", groupTitle: "1. Semester", now: 1)
        #expect(store.ensureModuleDeck(moduleID: module, title: "Elektrotechnik", groupTitle: "1. Semester", now: 2) == deck)
        #expect(store.decks.contains { $0.kind == .group && $0.title == "1. Semester" })
        let card = LocalAIPrompts.AICard(type: .basic, front: "Was besagt das ohmsche Gesetz?", back: "U = R · I", extra: nil, tags: [], pageIndex: 3)
        let generated = [LocalAIEngine.GeneratedCard(card: card, documentPath: "VL1.pdf", documentTitle: "VL1")]
        let first = store.addAICards(generated, deckID: deck, moduleID: module, now: 3)
        #expect(first.added == 1)
        let again = store.addAICards(generated, deckID: deck, moduleID: module, now: 4)
        #expect(again == (added: 0, duplicates: 1))
        let made = store.cards.filter { $0.deckID == deck }
        #expect(made.count == 1)
        #expect(made[0].origin == .ai)
        #expect(made[0].source?.pageIndex == 3)
        #expect(made[0].tags == ["KI"])
    }

    // MARK: Echter Probelauf (nur mit laufendem Ollama)

    /// Läuft nur mit `TEST_RUNNER_UNISHEETS_AI_E2E=1` und installiertem Modell (Standard qwen3.5:4b, sonst `…_AI_MODEL`).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["UNISHEETS_AI_E2E"] == "1"))
    func endToEndWithOllama() async throws {
        var settings = LocalAISettings()
        settings.provider = .ollama
        settings.model = ProcessInfo.processInfo.environment["UNISHEETS_AI_MODEL"] ?? "qwen3.5:4b"
        settings.keepAliveMinutes = 1
        let status = await LocalAIClient(settings: settings).status()
        try #require(status.reachable, "Ollama läuft nicht")
        let (doc, url) = try await Self.analyzedLecture()
        let engine = LocalAIEngine(settings: settings)
        let start = Date()
        let refined = try await engine.refine(doc, fileURL: url)
        let notes = try #require(refined.notes)
        print("KI-Auswertung in \(Int(Date().timeIntervalSince(start))) s")
        print("Überblick: \(notes.aiOverview ?? "–")")
        print("Stichpunkte: \(notes.aiKeyPoints?.map(\.text) ?? [])")
        print("Begriffe: \(notes.aiTerms?.map { "\($0.term): \($0.explanation)" } ?? [])")
        print("Schwerpunkte: \(notes.aiExamFocus ?? [])")
        #expect(notes.aiRefinedAt != nil)
        #expect((notes.aiOverview?.count ?? 0) > 40)
        #expect(!(notes.aiKeyPoints ?? []).isEmpty)

        let cards = try await engine.cards(for: doc, fileURL: url, moduleTitle: "Elektrotechnik", wanted: 5, focus: nil, existingFronts: [])
        print("Karten: \(cards.map { "\($0.card.front) → \($0.card.back)" })")
        #expect(cards.count >= 2)
        await LocalAIClient(settings: settings).unload()
    }

    // MARK: Feinabstimmung, Einschätzung, Vergleich

    @Test func tuningPresetsAndCustomValues() throws {
        var s = LocalAISettings()
        #expect(s.tuning == .preset(.balanced))
        s.preset = .custom
        s.contextTokens = 32_768
        s.imageMaxSide = 1_600
        s.imagesPerCall = 5
        s.thinking = true
        #expect(s.tuning.contextTokens == 32_768 && s.tuning.thinking)
        #expect(s.tuning.budget.charsPerCall > AITuning.preset(.balanced).budget.charsPerCall)
        #expect(AITuning.preset(.fast).budget.charsPerCall < AITuning.preset(.balanced).budget.charsPerCall)
        let json = #"{"provider":"ollama","model":"qwen3.5:4b","preset":"custom","contextTokens":999999,"imagesPerCall":0}"#
        let d = try JSONDecoder().decode(LocalAISettings.self, from: Data(json.utf8))
        #expect(d.preset == .custom && d.contextTokens == 131_072 && d.imagesPerCall == 1)
        #expect(AIPreset.recommended(forRAMGB: 24) == .balanced)
        #expect(AIPreset.recommended(forRAMGB: 8) == .fast)
    }

    @Test func modelAssessment() {
        #expect(ModelAssessment.billions("1.73B") == 1.73)
        #expect(ModelAssessment.billions("800M") == 0.8)
        let qwen = InstalledModel(name: "qwen3.5:4b", sizeBytes: 3_800_000_000, quantization: "nvfp4")
        let good = ModelAssessment.notes(qwen, info: ModelInfo(readable: true, capabilities: ["completion", "vision", "thinking"]), ramGB: 24)
        #expect(ModelAssessment.verdict(good, info: ModelInfo(readable: true, capabilities: ["completion"])) == .suitable)
        let tiny = InstalledModel(name: "hf.co/x/lfm3-2b-vl-abliter8-gguf:BF16", sizeBytes: 3_600_000_000, parameterSize: "1.73B", quantization: "BF16")
        let notes = ModelAssessment.notes(tiny, info: ModelInfo(readable: true, capabilities: ["completion", "vision"]), ramGB: 24)
        let warnCount: Int = notes.filter { $0.level == .warn }.count
        #expect(warnCount == 3)
        #expect(ModelAssessment.verdict(notes, info: ModelInfo(readable: true)) == .limited)
        let broken = ModelAssessment.notes(InstalledModel(name: "bonsai:latest"), info: ModelInfo(readable: false), ramGB: 24)
        #expect(ModelAssessment.verdict(broken, info: ModelInfo(readable: false)) == .unusable)
        let big = ModelAssessment.notes(InstalledModel(name: "x:70b", sizeBytes: 40_000_000_000), info: ModelInfo(readable: true, capabilities: ["completion"]), ramGB: 24)
        #expect(big.contains { $0.text.hasPrefix("Groß") })
        #expect(big.contains { $0.text.hasPrefix("Kein Bildverständnis") })
    }

    @Test func benchmarkScoring() throws {
        #expect(LocalAIBenchmark.slideJPEG().map { $0.count > 10_000 } == true)
        let good = #"""
        {"sections":[{"n":1,"summary":"Das Ohmsche Gesetz verknüpft Spannung, Strom und Widerstand linear miteinander.","keyPoints":["U = R · I","Leistung P = U · I"]},
        {"n":2,"summary":"Die Kirchhoffschen Regeln beschreiben Knoten und Maschen in jedem Netzwerk.","keyPoints":["Knotenregel","Maschenregel","Reihenschaltung addiert Widerstände"]},
        {"n":3,"summary":"Die Wheatstone-Brücke misst unbekannte Widerstände über den Abgleich der Brücke.","keyPoints":["R1/R2 = R3/R4"]}],
        "terms":[{"term":"Masche","explanation":"geschlossener Umlauf","page":2}],
        "overview":"Die Probe behandelt Gleichstromnetze: zuerst das Ohmsche Gesetz, dann die Kirchhoffschen Regeln und schließlich die Wheatstone-Brücke zur genauen Widerstandsmessung im Labor.",
        "examFocus":["Ohmsches Gesetz anwenden","Abgleichbedingung"]}
        """#
        let s = LocalAIBenchmark.score(good, seconds: 20, vision: true)
        #expect(s == LocalAIBenchmark.Score(structure: 25, facts: 25, accuracy: 10, image: 20, speed: 20))
        let blind = LocalAIBenchmark.score(good, seconds: 120, vision: false)
        #expect(blind.image == 0 && blind.speed == 0)
        #expect(LocalAIBenchmark.score("kein json", seconds: 5, vision: true).total == 20)
        let a = LocalAIBenchmark.Result(model: "a", score: s, seconds: 30, vision: true)
        let b = LocalAIBenchmark.Result(model: "b", score: s, seconds: 20, vision: true)
        let c = LocalAIBenchmark.Result(model: "c", vision: false, error: "x")
        #expect(LocalAIBenchmark.best([a, b, c])?.model == "b")
    }

    /// Vergleich aller installierten Modelle (nur mit `TEST_RUNNER_UNISHEETS_AI_BENCH=1`).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["UNISHEETS_AI_BENCH"] == "1"))
    func benchmarkInstalledModels() async throws {
        var settings = LocalAISettings()
        settings.provider = .ollama
        settings.model = ProcessInfo.processInfo.environment["UNISHEETS_AI_MODEL"] ?? "qwen3.5:4b"
        let client = LocalAIClient(settings: settings)
        let status = await client.status()
        try #require(status.reachable, "Ollama läuft nicht")
        if let jpeg = LocalAIBenchmark.slideJPEG() {
            let url = FileManager.default.temporaryDirectory.appending(path: "unisheets-probe.jpg")
            try jpeg.write(to: url)
            print("Probe-Folie: \(url.path)")
        }
        // Optional nur bestimmte Modelle: UNISHEETS_AI_BENCH_MODELS=qwen3.5:4b,gemma4
        let only = ProcessInfo.processInfo.environment["UNISHEETS_AI_BENCH_MODELS"]?.split(separator: ",").map(String.init)
        for m in status.models {
            if let only, !only.contains(where: { LocalAISetup.sameModel($0, m.name) }) { continue }
            let info = await client.modelInfo(m.name)
            let notes = ModelAssessment.notes(m, info: info, ramGB: CatalogModel.installedRAMGB)
            print("Einschätzung \(m.name): \(ModelAssessment.verdict(notes, info: info).label) – \(notes.map(\.text))")
            let r = await LocalAIBenchmark.run(model: m.name, settings: settings, keepLoaded: false)
            let scoreText: String = r.score.map { "\($0.total) (Aufbau \($0.structure), Inhalt \($0.facts), Bild \($0.image), Tempo \($0.speed))" } ?? "–"
            let secondsText: String = r.seconds.map { String(format: "%.1f s", $0) } ?? "–"
            let tokensText: String = r.tokensPerSecond.map { String(format: "%.0f tok/s", $0) } ?? "–"
            let loadText: String = r.loadSeconds.map { String(format: "%.1f s", $0) } ?? "–"
            let tasksText: String = r.tasks.map { "Antwort \($0.answer), Quellen \($0.citation), Ehrlich \($0.honesty), Karten \($0.cards)" } ?? "–"
            let qualityValue: Int = r.score.map { LocalAIBenchmark.quality($0, r.tasks) } ?? 0
            let errorText: String = r.error ?? "ok"
            print("Vergleich \(m.name): \(scoreText) · \(secondsText) · \(tokensText) · Laden \(loadText) · Aufgaben \(tasksText) · Qualität \(qualityValue) · \(errorText)")
            // Modul-Chat mit Stream: dieselbe Frage wie in der Probe.
            var chatSettings = settings
            chatSettings.model = m.name
            let streamed = try? await LocalAIClient(settings: chatSettings).chatStream(AIChatRequest(
                system: ChatPrompt.system(moduleTitle: LocalAIBenchmark.chatModuleTitle),
                prompt: LocalAIBenchmark.chatPrompt(LocalAIBenchmark.answerQuestion), maxTokens: 400)) { _ in }
            print("Chat-Stream \(m.name): \(streamed.map { String($0.text.prefix(300)) } ?? "Fehler")")
        }
    }

    /// Seiten mit Abbildungen, Diagrammen oder Scans gehen als Bild an das Modell, Logos und Hintergründe nicht.
    @Test func figuresInPDFsAreDetected() throws {
        let dir = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "VL.pdf")
        func long(_ t: String) -> [TestDocuments.Line] {
            (1...12).map { TestDocuments.Line(text: "\(t) Zeile \($0): Dieser Text ist lang genug, damit die Seite als Textseite gilt.", size: 12) }
        }
        let pages: [[TestDocuments.Line]] = [
            long("Nur Text"), long("Mit Foto"), long("Mit Diagramm"), long("Mit Logo"), long("Mit Hintergrund"),
        ]
        let figures: [Int: TestDocuments.Figure] = [
            1: TestDocuments.Figure(image: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.4)),
            2: TestDocuments.Figure(paths: 60),
            3: TestDocuments.Figure(image: CGRect(x: 0.9, y: 0.9, width: 0.05, height: 0.05)),
            4: TestDocuments.Figure(image: CGRect(x: 0, y: 0, width: 1, height: 1)),
        ]
        try TestDocuments.writePDF(to: url, pages: pages, figures: figures)
        let g = PDFGraphicsScanner.scan(url: url)
        #expect(g.count == 5)
        #expect(g[0] == PageGraphics(imageArea: 0, paths: 0))
        #expect(abs(g[1].imageArea - 0.2) < 0.01)
        #expect(g[2].paths >= 60)
        #expect(g[3].imageArea == 0 && g[4].imageArea == 0)

        let specs = (0..<5).map { LocalAIRefinement.SectionSpec(title: "T\($0)", firstPage: $0, lastPage: $0, topicID: nil) }
        var tuning = AITuning.preset(.balanced)
        tuning.imagesPerCall = 1
        let src = AISourceLoader.load(url, type: .pdf, sections: specs, vision: true, tuning: tuning)
        // Je Aufruf nur ein Bild erlaubt: die Abbildungen landen in getrennten Aufrufen statt verloren zu gehen.
        #expect(src.batches.flatMap(\.imagePages) == [1, 2])
        #expect(src.batches.allSatisfy { $0.imagePages.count <= 1 })
        #expect(src.images.keys.sorted() == [1, 2])
        #expect(AISourceLoader.load(url, type: .pdf, sections: specs, vision: false, tuning: tuning).batches.flatMap(\.imagePages).isEmpty)
        let batch = try #require(src.batches.first { !$0.imagePages.isEmpty })
        #expect(LocalAIPrompts.notesPrompt(documentTitle: "VL", kind: .lecture, batch: batch, part: 1, parts: 1).contains(LocalAIPrompts.figureNote))
    }

    @Test func figurePagesRankAfterScans() {
        let pages = [AIPageInfo(index: 0, chars: 100, ocr: false),
                     AIPageInfo(index: 1, chars: 900, ocr: false, imageArea: 0.1),
                     AIPageInfo(index: 2, chars: 900, ocr: false, imageArea: 0.6),
                     AIPageInfo(index: 3, chars: 0, ocr: true)]
        let sections = [AISection(title: "A", firstPage: 0, lastPage: 3, text: "x")]
        var budget = AIBudget(); budget.imagesPerCall = 2
        #expect(LocalAIPrompts.planBatches(sections, pages: pages, vision: true, budget: budget)[0].imagePages == [2, 3])
        budget.imagesPerCall = 3
        #expect(LocalAIPrompts.planBatches(sections, pages: pages, vision: true, budget: budget)[0].imagePages == [1, 2, 3])
    }


    @Test func scheduledRunWindow() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        func at(_ day: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))! }
        var s = AISchedule()
        #expect(!s.isActive(at: at(15, 2), calendar: cal))
        s.enabled = true
        #expect(s.isActive(at: at(15, 2), calendar: cal))
        #expect(!s.isActive(at: at(15, 7), calendar: cal))
        #expect(s.windowStart(containing: at(15, 6, 59), calendar: cal) == at(15, 1))
        #expect(s.nextStart(after: at(15, 12), calendar: cal) == at(16, 1))
        #expect(s.statusText(now: at(15, 12), calendar: cal) == "Morgen, 01:00 bis 07:00")
        #expect(s.statusText(now: at(15, 0, 30), calendar: cal) == "Heute, 01:00 bis 07:00")
        s.startMinutes = 22 * 60; s.endMinutes = 6 * 60
        #expect(s.isActive(at: at(15, 23), calendar: cal))
        #expect(s.windowStart(containing: at(16, 3), calendar: cal) == at(15, 22))
        #expect(s.windowEnd(containing: at(16, 3), calendar: cal) == at(16, 6))
        #expect(!s.isActive(at: at(16, 12), calendar: cal))
        #expect(s.allowsRefinement(at: at(16, 12), calendar: cal))
        s.onlyInWindow = true
        #expect(!s.allowsRefinement(at: at(16, 12), calendar: cal))
        #expect(s.allowsRefinement(at: at(16, 23), calendar: cal))
        let data = try JSONEncoder().encode(LocalAISettings())
        #expect(try JSONDecoder().decode(LocalAISettings.self, from: data).schedule == AISchedule())
        let raw = #"{"provider":"ollama","schedule":{"enabled":true,"startMinutes":9999}}"#
        let decoded = try JSONDecoder().decode(LocalAISettings.self, from: Data(raw.utf8))
        #expect(decoded.schedule.enabled && decoded.schedule.startMinutes == 1_439 && decoded.schedule.endMinutes == 420)
    }

}
