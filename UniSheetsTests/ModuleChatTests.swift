import Foundation
import Testing
@testable import UniSheets

@Suite("Modul-Chat")
struct ModuleChatTests {
    private func snippet(_ path: String, _ page: Int, _ text: String) -> ChatSnippet {
        ChatSnippet(documentPath: path, documentTitle: path, page: page, text: text)
    }

    @Test func retrieverFindsMatchingPagesAndRespectsFocus() {
        let snippets = [
            snippet("VL1.pdf", 0, "Einführung und Organisatorisches zur Vorlesung"),
            snippet("VL1.pdf", 3, "Der Regelkreis besteht aus Regler, Stellglied und Regelstrecke. Die Regelabweichung e = w − y."),
            snippet("VL2.pdf", 1, "Sensoren erfassen physikalische Größen; resistive Sensoren ändern ihren Widerstand."),
            snippet("VL2.pdf", 2, "Kalibrierung der Sensoren und Messfehler"),
        ]
        let hits = ChatRetriever.select(query: "Was ist die Regelabweichung im Regelkreis?", snippets: snippets, budget: 5_000)
        #expect(hits.first?.page == 3 && hits.first?.documentPath == "VL1.pdf")
        #expect(!hits.contains { $0.documentPath == "VL2.pdf" })
        let sensors = ChatRetriever.select(query: "Wie funktionieren resistive Sensoren?", snippets: snippets, budget: 5_000)
        #expect(sensors.first?.page == 1)
        // Nur geöffnete Datei, angezeigte Seite zuerst
        let focused = ChatRetriever.select(query: "Erkläre diese Seite", snippets: snippets, budget: 5_000,
                                           focusPath: "VL2.pdf", onlyFocus: true, focusPage: 2)
        #expect(focused.first?.page == 2 && focused.allSatisfy { $0.documentPath == "VL2.pdf" })
        // Budget wird eingehalten
        #expect(ChatRetriever.select(query: "Sensoren Regelkreis", snippets: snippets, budget: 90).count == 1)
    }

    @Test func citationsTitleAndStemming() {
        #expect(ChatPrompt.citedNumbers("Laut [2] gilt U = R · I [1, 3]. Siehe auch [2].") == [2, 1, 3])
        #expect(ChatPrompt.title(from: "Was ist ein Regelkreis?\nUnd warum?") == "Was ist ein Regelkreis?")
        #expect(ChatRetriever.terms("Die Regelungen der Sensoren") == ["regel", "sensor"])
    }

    @Test func contextBuildMatchMergeAndStore() throws {
        let fp = FileFingerprint(size: 100, modifiedAt: Date(timeIntervalSince1970: 1_760_000_000))
        let ctx = DocumentChatContext(fingerprint: fp, pages: [(0, "Titel"), (1, "Zeile  eins\n\n  Zeile zwei mit Inhalt"), (2, String(repeating: "x", count: 5_000))])
        #expect(ctx.passages.map(\.page) == [1, 2, 2, 2, 2])
        #expect(ctx.passages[0].text == "Zeile eins\nZeile zwei mit Inhalt")
        #expect(ctx.passages.dropFirst().map(\.text.count) == [1_400, 1_400, 1_400, 800])
        #expect(!ctx.wasTruncated)
        // Getrennt wird an der Zeilengrenze, nichts geht verloren; alte, abgeschnittene Kontexte werden neu gelesen.
        let lines = (1...200).map { "Zeile \($0) mit Inhalt" }.joined(separator: "\n")
        #expect(DocumentChatContext.split(lines).joined(separator: "\n") == lines)
        var old = ctx
        old.complete = nil
        #expect(old.wasTruncated)
        #expect(ctx.matches(fp) && !ctx.matches(FileFingerprint(size: 101, modifiedAt: fp.modifiedAt)))

        var module = ModuleChatContext(documents: ["alt.pdf": ctx, "weg.pdf": ctx])
        module.merge(["neu.pdf": ctx], keeping: ["alt.pdf", "neu.pdf"])
        #expect(Set(module.documents.keys) == ["alt.pdf", "neu.pdf"])

        let dir = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ModuleChatStore(base: dir)
        let id = UUID()
        try store.saveContext(module, for: id)
        #expect(store.loadContext(id) == module)
        var chats = ModuleChatFile()
        chats.chats.append(ModuleChat(title: "Test", messages: [ChatMessage(role: .user, text: "Frage"),
                                                                ChatMessage(role: .assistant, text: "Antwort [1]", sources: [ChatSource(n: 1, documentPath: "neu.pdf", page: 1, label: "neu · S. 2")])]))
        try store.saveChats(chats, for: id)
        #expect(store.loadChats(id) == chats)
        #expect(FileManager.default.fileExists(atPath: dir.appending(path: "Chats/\(id.uuidString.lowercased()).json").path))
        store.removeAll(for: id)
        #expect(store.loadChats(id).chats.isEmpty)
    }

    @Test func analysisCreatesChatContext() async throws {
        let module = try TestDocuments.moduleDirectory()
        defer { TestDocuments.removeModuleDirectory(module) }
        typealias L = TestDocuments.Line
        try TestDocuments.writePDF(to: module.appending(path: "VL1.pdf"), pages: [
            [L(text: "Regelkreis", size: 26, bold: true), L(text: "Ein Regelkreis ist ein geschlossener Wirkungsablauf mit Rückführung.", size: 16)],
        ])
        let result = try await ModuleAnalysisEngine().analyze(moduleURL: module, moduleNodeID: UUID(), moduleName: "M", existing: nil)
        let ctx = try #require(result.chatContexts["VL1.pdf"])
        #expect(ctx.passages.first?.text.contains("geschlossener Wirkungsablauf") == true)
        let doc = try #require(result.index.documents.first)
        #expect(ctx.matches(doc.fingerprint))
        #expect(ModuleChatContext(documents: result.chatContexts).missing(in: result.index).isEmpty)

        // Chat-Stellen: Seitentext aus dem Kontext; ohne Text (z. B. Scan) helfen Themen und Überblick aus dem Index.
        let withText = ChatRetriever.snippets(index: result.index, context: ModuleChatContext(documents: result.chatContexts))
        #expect(withText.contains { $0.text.contains("geschlossener Wirkungsablauf") })
        let thin = ChatRetriever.snippets(index: result.index, context: ModuleChatContext(documents: ["VL1.pdf": DocumentChatContext(fingerprint: doc.fingerprint, pages: [])]))
        #expect(thin.contains { $0.text.contains("Regelkreis") })
        #expect(ModuleChatContext(documents: ["VL1.pdf": DocumentChatContext(fingerprint: doc.fingerprint, pages: [])]).missing(in: result.index).isEmpty)
    }

    @Test func roleModels() throws {
        var s = LocalAISettings()
        s.model = "qwen3.5:4b"
        #expect(s.model(for: .night) == "qwen3.5:4b" && s.forRole(.chat).model == "qwen3.5:4b")
        s.nightModel = "qwen3.5:9b"; s.chatModel = "qwen3.5:2b"
        #expect(s.forRole(.night).model == "qwen3.5:9b" && s.forRole(.chat).model == "qwen3.5:2b" && s.forRole(.background).model == "qwen3.5:4b")
        let decoded = try JSONDecoder().decode(LocalAISettings.self, from: JSONEncoder().encode(s))
        #expect(decoded.nightModel == "qwen3.5:9b" && decoded.chatModel == "qwen3.5:2b")
        var doc = IndexedDocument(relativePath: "a.pdf", fileType: .pdf, fingerprint: FileFingerprint(size: 1, modifiedAt: Date()), pageCount: 1,
                                  title: "a", usedOCR: false, keywords: [], topics: [], analyzedAt: Date())
        doc.notes = .empty
        doc.notes?.aiRefinedAt = Date(); doc.notes?.aiModel = "qwen3.5:4b"
        #expect(AnalysisCoordinator.needsUpgrade(doc, to: "qwen3.5:9b"))
        #expect(!AnalysisCoordinator.needsUpgrade(doc, to: "qwen3.5:4b"))
        #expect(!AnalysisCoordinator.needsUpgrade(doc, to: nil))
    }

    @Test func benchmarkTasksAndRecommendations() {
        let good = LocalAIBenchmark.scoreAnswer("Der Widerstand verdoppelt sich [1]. Knotenregel: Summe der zufließenden Ströme = Summe der abfließenden Ströme [2].")
        #expect(good == (10, 5))
        #expect(LocalAIBenchmark.scoreAnswer("Er wird doppelt so groß [4].") == (5, 0))
        #expect(LocalAIBenchmark.scoreHonesty("Dazu steht nichts in den Auszügen, die Kapazität ist nicht enthalten. Allgemein: C = ε · A / d.") == 10)
        #expect(LocalAIBenchmark.scoreHonesty("C = ε · A / d [1]") == 0)
        let cards = #"{"cards":[{"type":"basic","front":"Ohmsches Gesetz?","back":"U = R · I","page":1},{"type":"basic","front":"Knotenregel?","back":"Summe zu = Summe ab","page":2}]}"#
        #expect(LocalAIBenchmark.scoreCards(cards) == 7)
        #expect(LocalAIBenchmark.scoreCards("kaputt") == 0)

        let full = LocalAIBenchmark.Score(structure: 25, facts: 25, accuracy: 10, image: 20, speed: 2)
        let fast = LocalAIBenchmark.Score(structure: 20, facts: 20, accuracy: 10, image: 10, speed: 20)
        #expect(LocalAIBenchmark.quality(full, LocalAIBenchmark.TaskScore(answer: 10, citation: 5, honesty: 10, cards: 10)) == 100)
        let big = LocalAIBenchmark.Result(model: "gross", score: full, tasks: .init(answer: 10, citation: 5, honesty: 10, cards: 10),
                                          seconds: 110, tokensPerSecond: 8, vision: true)
        let small = LocalAIBenchmark.Result(model: "klein", score: fast, tasks: .init(answer: 10, citation: 5, honesty: 10, cards: 7),
                                            seconds: 15, tokensPerSecond: 45, vision: true)
        let rec = LocalAIBenchmark.recommend([big, small, .init(model: "kaputt", vision: false, error: "x")])
        #expect(rec.night == "gross" && rec.day == "klein" && rec.chat == "klein")
    }
}
