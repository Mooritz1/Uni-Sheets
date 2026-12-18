import CryptoKit
import Foundation
import Testing
@testable import UniSheets

/// Inhalts-Hash, Wiedererkennung umbenannter Dateien und Schutz fertiger KI-Auswertungen.
/// Gegenstück: `windows/tests/incremental-ai.test.ts`.
@Suite("Inkrementelle Analyse über den Inhalts-Hash")
struct IncrementalAITests {
    private typealias L = TestDocuments.Line

    private static func writeLecture(_ url: URL, topic: String = "Regelkreis") throws {
        try TestDocuments.writePDF(to: url, pages: [
            [L(text: topic, size: 26, bold: true),
             L(text: "Ein \(topic) ist ein geschlossener Wirkungsablauf mit Rückführung.", size: 14),
             L(text: "Die Regelabweichung ist die Differenz aus Sollwert und Istwert.", size: 14)],
        ])
    }

    /// Wie das Importskript: KI-Felder eines externen Modells mit voller Tiefe.
    private static func imported(_ doc: IndexedDocument) -> IndexedDocument {
        var d = doc
        d.notes?.aiOverview = "Sehr gute Fassung."
        d.notes?.aiModel = "Claude (einmalige Tiefenanalyse)"
        d.notes?.aiDepth = "deep"
        d.notes?.aiRefinedAt = Date(timeIntervalSince1970: 1_790_000_000)
        d.notes?.aiSourceHash = d.contentHash
        d.notes?.aiFormulas = [FormulaEntry(expression: "e = w - y", label: "Regelabweichung", symbols: ["w: Sollwert"], pageIndex: 0)]
        if d.notes?.digests.isEmpty == false { d.notes?.digests[0].aiSummary = "Kurzfassung der KI." }
        if !d.topics.isEmpty { d.topics[0].aiExplanation = "Erklärung der KI." }
        return d
    }

    private static func touch(_ url: URL, _ offset: TimeInterval = 120) throws {
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(offset)], ofItemAtPath: url.path(percentEncoded: false))
    }

    @Test func hashIsLowercaseHexOfAllBytes() throws {
        let dir = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "a.bin")
        try Data("abc".utf8).write(to: file)
        #expect(ContentHash.sha256(of: file) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        // Größer als ein Lesestück.
        let large = Data(repeating: 97, count: 3_000_000)
        try large.write(to: file)
        #expect(ContentHash.sha256(of: file) == SHA256.hash(data: large).map { String(format: "%02x", $0) }.joined())
        #expect(ContentHash.sha256(of: dir.appending(path: "fehlt")) == nil)
    }

    @Test func sameContentIsNotReadAgainAndKeepsAI() async throws {
        let module = try TestDocuments.moduleDirectory()
        defer { TestDocuments.removeModuleDirectory(module) }
        let file = module.appending(path: "VL1 Regelkreis.pdf")
        try Self.writeLecture(file)
        let engine = ModuleAnalysisEngine(), id = UUID()
        var index = try await engine.analyze(moduleURL: module, moduleNodeID: id, moduleName: "RT", existing: nil).index
        #expect(index.documents[0].contentHash == ContentHash.sha256(of: file))
        index.documents = index.documents.map(Self.imported)

        // iCloud schreibt die Datei neu: anderes Datum, gleicher Inhalt.
        try Self.touch(file)
        let touched = try await engine.analyze(moduleURL: module, moduleNodeID: id, moduleName: "RT", existing: index)
        #expect(touched.changed && touched.analyzedFiles == 0)
        #expect(touched.index.documents[0].notes == index.documents[0].notes)
        #expect(touched.index.documents[0].fingerprint != index.documents[0].fingerprint)
        #expect(touched.chatMoves.map(\.to) == ["VL1 Regelkreis.pdf"])

        // Umbenannt und verschoben: ID, Notizen und KI-Felder bleiben, Titel und Nummer folgen dem Namen.
        let sub = module.appending(path: "Alt")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: file, to: sub.appending(path: "VL7 Rückkopplung.pdf"))
        let moved = try await engine.analyze(moduleURL: module, moduleNodeID: id, moduleName: "RT", existing: touched.index)
        let doc = try #require(moved.index.documents.first)
        #expect(moved.analyzedFiles == 0 && moved.index.documents.count == 1)
        #expect(doc.id == index.documents[0].id && doc.notes == index.documents[0].notes)
        #expect(doc.relativePath == "Alt/VL7 Rückkopplung.pdf")
        #expect(doc.sequenceNumber == 7 && doc.displayTitle == "Rückkopplung")

        // Anderer Inhalt: neu gelesen, KI-Fassung verfällt.
        try Self.writeLecture(sub.appending(path: "VL7 Rückkopplung.pdf"), topic: "Sensor")
        try Self.touch(sub.appending(path: "VL7 Rückkopplung.pdf"), 300)
        let edited = try await engine.analyze(moduleURL: module, moduleNodeID: id, moduleName: "RT", existing: moved.index)
        #expect(edited.analyzedFiles == 1)
        #expect(edited.index.documents[0].notes?.aiRefinedAt == nil && edited.index.documents[0].id == doc.id)
    }

    /// Alte Datei umbenannt, unter ihrem Namen liegt jetzt eine andere: keine doppelten IDs.
    @Test func replacedPathKeepsIDsUnique() async throws {
        let module = try TestDocuments.moduleDirectory()
        defer { TestDocuments.removeModuleDirectory(module) }
        let file = module.appending(path: "VL1.pdf")
        try Self.writeLecture(file)
        let engine = ModuleAnalysisEngine(), id = UUID()
        let first = try await engine.analyze(moduleURL: module, moduleNodeID: id, moduleName: "RT", existing: nil).index
        try FileManager.default.moveItem(at: file, to: module.appending(path: "VL1 alt.pdf"))
        try Self.writeLecture(file, topic: "Sensor")
        try Self.touch(file)
        let second = try await engine.analyze(moduleURL: module, moduleNodeID: id, moduleName: "RT", existing: first)
        #expect(second.analyzedFiles == 1)
        #expect(second.index.document(withRelativePath: "VL1 alt.pdf")?.id == first.documents[0].id)
        #expect(Set(second.index.documents.map(\.id)).count == 2)
    }

    @Test func completeReanalysisKeepsAIOfSameContent() async throws {
        let module = try TestDocuments.moduleDirectory()
        defer { TestDocuments.removeModuleDirectory(module) }
        try Self.writeLecture(module.appending(path: "VL1 Regelkreis.pdf"))
        let engine = ModuleAnalysisEngine(), id = UUID()
        var index = try await engine.analyze(moduleURL: module, moduleNodeID: id, moduleName: "RT", existing: nil).index
        index.documents = index.documents.map(Self.imported)
        let again = try await engine.analyze(moduleURL: module, moduleNodeID: id, moduleName: "RT", existing: index, force: true)
        let doc = again.index.documents[0]
        #expect(again.analyzedFiles == 1 && doc.id == index.documents[0].id)
        #expect(doc.topics[0].id != index.documents[0].topics[0].id) // wirklich neu gelesen
        #expect(doc.topics[0].aiExplanation == "Erklärung der KI.")
        #expect(doc.notes?.digests.first?.aiSummary == "Kurzfassung der KI.")
        #expect(doc.notes?.aiOverview == "Sehr gute Fassung." && doc.notes?.aiFormulas?.count == 1)
        #expect(LocalAIRefinement.isFinal(doc))
    }

    /// Indizes vor dieser Version: laden weiter, der Hash wird einmal nachgerechnet, KI-Felder bleiben.
    @Test func oldIndexGetsHashOnce() async throws {
        let module = try TestDocuments.moduleDirectory()
        defer { TestDocuments.removeModuleDirectory(module) }
        try Self.writeLecture(module.appending(path: "VL1.pdf"))
        let engine = ModuleAnalysisEngine(), id = UUID()
        var index = try await engine.analyze(moduleURL: module, moduleNodeID: id, moduleName: "RT", existing: nil).index
        index.documents = index.documents.map(Self.imported)
        index.documents[0].contentHash = nil
        index.documents[0].notes?.aiSourceHash = nil
        let data = try JSONEncoder().encode(index)
        #expect(!String(decoding: data, as: UTF8.self).contains("contentHash"))
        let old = try JSONDecoder().decode(ModuleIndex.self, from: data)
        #expect(LocalAIRefinement.isFinal(old.documents[0]))

        let first = try await engine.analyze(moduleURL: module, moduleNodeID: id, moduleName: "RT", existing: old)
        #expect(first.changed && first.analyzedFiles == 0)
        #expect(first.index.documents[0].contentHash?.count == 64)
        #expect(first.index.documents[0].notes?.aiSourceHash == first.index.documents[0].contentHash)
        #expect(first.index.documents[0].notes?.aiOverview == "Sehr gute Fassung.")
        #expect(try await !engine.analyze(moduleURL: module, moduleNodeID: id, moduleName: "RT", existing: first.index).changed)
    }

    /// Fertige Tiefenanalysen (auch von außen importiert) überschreibt kein lokales Modell, solange der Inhalt gleich ist.
    @Test func finalDocumentsAreSkippedByEveryRun() {
        var doc = IndexedDocument(relativePath: "VL1.pdf", fileType: .pdf, fingerprint: FileFingerprint(size: 1, modifiedAt: .now), pageCount: 3,
                                  title: "T", usedOCR: false, keywords: [], topics: [], analyzedAt: .now)
        doc.contentHash = "aa"
        doc.notes = .empty
        doc = Self.imported(doc)
        let plan = AnalysisCoordinator.NightPlan(model: "qwen3.5:9b", deep: true, cards: true, upgrade: true)
        #expect(doc.notes?.aiCards == nil)
        #expect(!AnalysisCoordinator.needsNightWork(doc, plan))
        #expect(!AnalysisCoordinator.needsUpgrade(doc, to: plan.model))
        #expect(!LocalAIRefinement.needsRefinement(doc, replacingApple: true))

        var standard = doc
        standard.notes?.aiDepth = nil
        #expect(AnalysisCoordinator.needsNightWork(standard, plan))

        // KI-Fassung beruht auf anderem Inhalt: neu auswerten.
        var stale = doc
        stale.contentHash = "bb"
        #expect(!LocalAIRefinement.isFinal(stale) && LocalAIRefinement.needsRefinement(stale))

        // Nur der ausdrückliche Befehl „Neu auswerten“ verwirft sie.
        let cleared = LocalAIRefinement.clear(doc)
        #expect(LocalAIRefinement.needsRefinement(cleared))
        #expect(cleared.notes?.aiSourceHash == nil && cleared.notes?.aiFormulas == nil)
    }

    @Test func aiFormulasComeFirstWithoutDuplicates() {
        let ai = [FormulaEntry(expression: "U = R · I", label: "Ohmsches Gesetz", symbols: [], pageIndex: 1)]
        let base = [FormulaEntry(expression: "U=R*I", symbols: [], pageIndex: 0), FormulaEntry(expression: "P = U · I", symbols: [], pageIndex: 0)]
        #expect(DocumentNotes.mergedFormulas(ai: ai, base: base).map(\.expression) == ["U = R · I", "P = U · I"])
        #expect(DocumentNotes.mergedFormulas(ai: nil, base: base) == base)
    }

    @Test func chatContextMovesAlong() {
        let old = FileFingerprint(size: 5, modifiedAt: Date(timeIntervalSince1970: 1_000)), new = FileFingerprint(size: 5, modifiedAt: Date(timeIntervalSince1970: 9_000))
        var context = ModuleChatContext(documents: ["a.pdf": DocumentChatContext(fingerprint: old, pages: [(0, "Ein Text über Regelkreise.")])])
        context.merge([:], keeping: ["b.pdf"], moves: [ChatContextMove(from: "a.pdf", to: "b.pdf", fingerprint: new)])
        #expect(context.documents.keys.sorted() == ["b.pdf"])
        #expect(context.documents["b.pdf"]?.matches(new) == true)
    }

    @Test func userDataFollowsRenamedFiles() {
        let moduleID = UUID()
        var a = ModuleAnnotations(moduleNodeID: moduleID)
        a = a.updating("a.pdf") { $0.hiddenTopics = ["x"] }.updating("c.pdf") { $0.hiddenTopics = ["y"] }
        a = a.updatingLayout { $0.docTitles = ["a.pdf": "Mein Titel"]; $0.docOrder = ["s": ["c.pdf", "a.pdf"]]; $0.hiddenDocuments = ["a.pdf"] }
        let moved = a.renamingPaths(["a.pdf": "neu/b.pdf"])
        #expect(moved.documents.keys.sorted() == ["c.pdf", "neu/b.pdf"])
        #expect(moved.layout?.docTitles == ["neu/b.pdf": "Mein Titel"])
        #expect(moved.layout?.docOrder == ["s": ["c.pdf", "neu/b.pdf"]] && moved.layout?.hiddenDocuments == ["neu/b.pdf"])

        var p = StudyProgress(moduleNodeID: moduleID)
        p.topics = ["a.pdf#regelkreis": .understood, "c.pdf#x": .review]
        p.doneTasks = ["a.pdf#aufgabe-1"]
        let progress = p.renamingPaths(["a.pdf": "neu/b.pdf"])
        #expect(progress.topics == ["neu/b.pdf#regelkreis": .understood, "c.pdf#x": .review])
        #expect(progress.doneTasks == ["neu/b.pdf#aufgabe-1"])

        var store = FlashStore()
        let deck = store.createDeck(title: "RT", moduleID: moduleID.uuidString, now: 0)
        store.addNote(NoteInput(deckID: deck.id, type: .basic, front: "Frage?", back: "Antwort",
                                source: FlashSource(moduleID: moduleID.uuidString, documentPath: "a.pdf", title: "A", pageIndex: 0)), now: 0)
        store.renamePaths(["a.pdf": "neu/b.pdf"], moduleID: moduleID.uuidString.lowercased())
        #expect(store.cards.first?.source?.documentPath == "neu/b.pdf")
    }
}

/// Ganzer Weg über die App: umbenennen, „Modul neu analysieren“.
@Suite("Inhalts-Hash in der App")
@MainActor
struct IncrementalAIAppTests {
    @Test func renameAndReanalyzeKeepEverything() async throws {
        let base = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appending(path: "Uni")
        let moduleURL = root.appending(path: "Inhalt/1. Semester/Regelungstechnik")
        try FileManager.default.createDirectory(at: moduleURL, withIntermediateDirectories: true)
        try TestDocuments.writePDF(to: moduleURL.appending(path: "VL1.pdf"), pages: [[TestDocuments.Line(text: "Regelkreis", size: 26, bold: true)]])
        let model = AppModel(paths: AppSupportPaths(base: base.appending(path: "Support")))
        await model.load()
        func settle() async throws {
            for _ in 0..<600 where model.analysis.isWorking { try await Task.sleep(for: .milliseconds(50)) }
            #expect(!model.analysis.isWorking)
        }
        await model.link(try #require(model.graph.systemNode(.documents)).id, to: root, autoScan: true)
        model.analysis.enqueueAllModules()
        try await settle()
        let id = try #require(model.graph.allNodes.first { $0.kind == .module }).id
        _ = try await model.analysis.mutateIndex(id) { index in
            index.documents[0].notes?.aiOverview = "Fassung"
            index.documents[0].notes?.aiDepth = "deep"
            index.documents[0].notes?.aiRefinedAt = .now
            let hash = index.documents[0].contentHash
            index.documents[0].notes?.aiSourceHash = hash
        }
        model.annotations.change(id, path: "VL1.pdf") { $0.hiddenTopics = ["x"] }
        model.study.toggleTask(documentPath: "VL1.pdf", number: "1", in: id)

        try FileManager.default.moveItem(at: moduleURL.appending(path: "VL1.pdf"), to: moduleURL.appending(path: "VL2.pdf"))
        model.analysis.enqueue(id)
        try await settle()
        #expect(model.analysis.index(for: id)?.documents.map(\.relativePath) == ["VL2.pdf"])
        #expect(model.annotations.annotations(for: id).documents.keys.sorted() == ["VL2.pdf"])
        #expect(model.study.progress(for: id).doneTasks == ["VL2.pdf#aufgabe-1"])

        let before = try #require(model.analysis.index(for: id)?.documents.first)
        model.analysis.reanalyzeCompletely(id)
        try await settle()
        let after = try #require(model.analysis.index(for: id)?.documents.first)
        #expect(after.analyzedAt > before.analyzedAt && after.id == before.id)
        #expect(after.notes?.aiOverview == "Fassung" && LocalAIRefinement.isFinal(after))
        await model.annotations.flush()
        await model.study.flush()
    }
}
