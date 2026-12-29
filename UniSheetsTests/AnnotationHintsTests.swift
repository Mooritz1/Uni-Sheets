import Foundation
import Testing
@testable import UniSheets

/// Markierungen und Kommentare in der lokalen KI. Gegenstück: `windows/tests/annotation-hints.test.ts`.
@Suite("Markierungen und Kommentare für die KI")
struct AnnotationHintsTests {
    static let at = "2026-01-01T00:00:00Z"

    static var marked: DocAnnotations {
        var a = DocAnnotations()
        a.marks = [AnnotationMark(id: "1", pageIndex: 1, kind: .highlight, color: .yellow, text: "Die Regelabweichung\n ist w − y", createdAt: at),
                   AnnotationMark(id: "2", pageIndex: 1, kind: .pen, color: .red, createdAt: at)]
        a.comments = [AnnotationComment(id: "3", pageIndex: 1, x: 0, y: 0, text: "Warum negativ?", createdAt: at)]
        a.bookmarks = [AnnotationBookmark(id: "4", pageIndex: 4, title: "Klausurrelevant", note: "Herleitung üben", createdAt: at)]
        a.customTopics = [CustomTopic(id: "5", title: "Eigener Abschnitt", pageIndex: 2)]
        a.topicTitles = ["0|Einführung": "Grundlagen"]
        return a
    }

    static let batch = AIBatch(sections: [AISection(title: "A", firstPage: 0, lastPage: 2, text: "Text A"),
                                          AISection(title: "B", firstPage: 3, lastPage: 3, text: "Text B")], imagePages: [])

    @Test func hintsAreCompactWithStableKeys() {
        let h = AnnotationHints.self
        #expect(h.shortHash("") == "811c9dc5")
        #expect(h.shortHash("comment|Für ä") == "0601f972")
        #expect(h.text(h.hints(Self.marked), limit: 5_000).components(separatedBy: "\n") == [
            "- Thema umbenannt (S. 1): „Einführung“ heißt jetzt „Grundlagen“",
            "- Kommentar des Nutzers (S. 2): Warum negativ?",
            "- Markiert (S. 2): „Die Regelabweichung ist w − y“",
            "- Mit Stift markiert (S. 2)",
            "- Eigenes Thema (S. 3): Eigener Abschnitt",
            "- Lesezeichen (S. 5): Klausurrelevant – Herleitung üben",
        ])
        #expect(h.keys(Self.marked) == ["1:\(h.shortHash("comment|Warum negativ?"))", "1:\(h.shortHash("highlight|Die Regelabweichung ist w − y"))",
                                        "4:\(h.shortHash("bookmark|Klausurrelevant – Herleitung üben"))"].sorted())
        #expect(h.text(h.hints(Self.marked), limit: 50) == "- Kommentar des Nutzers (S. 2): Warum negativ?")
        #expect(h.text(h.hints(Self.marked), near: 4, limit: 60).contains("Lesezeichen"))
    }

    @Test func hintsReachAllPrompts() {
        let b = AnnotationHints.attach(Self.marked, to: [Self.batch])[0]
        #expect(b.sections[0].hints.contains("Warum negativ?") && b.sections[1].hints.isEmpty)
        let notes = LocalAIPrompts.notesPrompt(documentTitle: "D", kind: .lecture, batch: b, part: 1, parts: 1)
        #expect(notes.contains("Text A\nHinweise des Nutzers:\n- Thema umbenannt") && notes.contains(AnnotationHints.rule))
        #expect(LocalAIPrompts.cardsPrompt(moduleTitle: "M", documentTitle: "D", batch: b, count: 4, focus: nil, existingFronts: []).contains("Warum negativ?"))
        #expect(!LocalAIPrompts.notesPrompt(documentTitle: "D", kind: .lecture, batch: Self.batch, part: 1, parts: 1).contains("Hinweise des Nutzers"))
        let hint = "- Markiert (S. 1): „y“"
        #expect(LocalAIPrompts.explanationPrompt(topicTitle: "T", keyPoints: [], sourceText: "x", hints: hint).contains(hint))
        #expect(LocalAIPrompts.imagePrompt(fileTitle: "T", ocrText: "", hints: hint).contains(AnnotationHints.rule))
        #expect(ChatPrompt.user(question: "?", sources: [], history: [], moduleOutline: "", annotations: hint).contains("in der geöffneten Datei"))
    }
}

/// Nachgestellter Ollama-Server: zeichnet Prompts auf, antwortet passend zur Aufgabe.
final class StubAIServer: URLProtocol, @unchecked Sendable {
    static let host = "ki-test.invalid"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var recorded: [String] = []
    static var prompts: [String] { lock.withLock { recorded } }
    static func reset() { lock.withLock { recorded = [] } }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var answer: [String: Any] = ["capabilities": ["completion"]]
        if request.url?.path() == "/api/chat", let body = Self.body(of: request),
           let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
           let prompt = (json["messages"] as? [[String: Any]])?.last?["content"] as? String {
            Self.lock.withLock { Self.recorded.append(prompt) }
            let content = prompt.contains("hochwertige Lernkarten")
                ? #"{"cards":[{"type":"basic","front":"Was besagt die Maschenregel?","back":"Die Summe aller Spannungen in einer Masche ist null.","tags":[],"page":2}]}"#
                : #"{"sections":[{"n":1,"summary":"","keyPoints":["Maschenregel: Die Summe aller Spannungen ist null."]}],"terms":[],"overview":"Das Dokument behandelt das ohmsche Gesetz und die Maschenregel.","examFocus":[]}"#
            answer = ["message": ["content": content], "done": true]
        }
        let data = (try? JSONSerialization.data(withJSONObject: answer)) ?? Data()
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func body(of request: URLRequest) -> Data? {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 16_384)
        while case let n = stream.read(&buffer, maxLength: buffer.count), n > 0 { data.append(buffer, count: n) }
        return data
    }
}

/// Echte App-Logik mit echtem PDF, nur der Server ist nachgestellt.
@Suite("Nachtlauf und Markierungen in der App", .serialized)
@MainActor
struct AnnotationSupplementAppTests {
    @Test func finishedFilesAreOnlySupplemented() async throws {
        URLProtocol.registerClass(StubAIServer.self)
        defer { URLProtocol.unregisterClass(StubAIServer.self) }
        StubAIServer.reset()
        let base = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appending(path: "Uni"), moduleURL = root.appending(path: "Inhalt/1. Semester/Elektrotechnik")
        try FileManager.default.createDirectory(at: moduleURL, withIntermediateDirectories: true)
        typealias L = TestDocuments.Line
        try TestDocuments.writePDF(to: moduleURL.appending(path: "VL1.pdf"), pages: [
            [L(text: "1 Ohmsches Gesetz", size: 24, bold: true), L(text: "Die Spannung U an einem Widerstand R ist proportional zum Strom I.")],
            [L(text: "2 Kirchhoffsche Regeln", size: 24, bold: true), L(text: "Maschenregel: Die Summe aller Spannungen in einer Masche ist null.")],
        ])
        let model = AppModel(paths: AppSupportPaths(base: base.appending(path: "Support")))
        await model.load()
        model.simulateMainsPower()
        func settle() async throws {
            for _ in 0..<600 where model.analysis.isWorking || model.analysis.aiProgress.running { try await Task.sleep(for: .milliseconds(50)) }
        }
        await model.link(try #require(model.graph.systemNode(.documents)).id, to: root, autoScan: true)
        model.analysis.enqueueAllModules()
        try await settle()
        let id = try #require(model.graph.allNodes.first { $0.kind == .module }).id
        _ = try await model.analysis.mutateIndex(id) { index in
            let hash = index.documents[0].contentHash
            index.documents[0].notes?.aiOverview = "Sehr gute Fassung."
            index.documents[0].notes?.aiKeyPoints = [KeyPoint(text: "Vorhandener Punkt", kind: .keyPoint, pageIndex: 1, score: 1)]
            index.documents[0].notes?.aiModel = "Claude (einmalige Tiefenanalyse)"
            index.documents[0].notes?.aiDepth = "deep"
            index.documents[0].notes?.aiRefinedAt = Date(timeIntervalSince1970: 1_790_000_000)
            index.documents[0].notes?.aiSourceHash = hash
            index.documents[0].notes?.aiCards = [.init(type: .basic, front: "Vorhandene Frage?", back: "x", tags: [], pageIndex: 1)]
        }
        let before = try #require(model.analysis.index(for: id)?.documents.first)

        // Nachtlauf mit einem anderen Modell: fertige Datei, keine Markierungen → keine einzige Anfrage.
        var settings = model.settings
        settings.localAI.provider = .ollama
        settings.localAI.baseURL = "http://\(StubAIServer.host):11434"
        settings.localAI.model = "klein"
        settings.localAI.nightModel = "gross"
        settings.localAI.schedule.improveKnowledge = false
        model.settings = settings
        model.analysis.scheduledRunUntil = Date().addingTimeInterval(3_600)
        func run() async throws {
            model.analysis.scheduleAllRefinements()
            try await Task.sleep(for: .milliseconds(300))
            try await settle()
        }
        try await run()
        #expect(StubAIServer.prompts.isEmpty)
        #expect(model.analysis.index(for: id)?.documents.first == before)

        // Neuer Kommentar: nur die betroffene Seite wird ergänzt, die Fassung bleibt.
        model.annotations.change(id, path: "VL1.pdf") {
            $0.comments = [AnnotationComment(id: "c", pageIndex: 1, x: 0, y: 0, text: "Was heißt das?", createdAt: AnnotationHintsTests.at)]
        }
        try await run()
        let prompts = StubAIServer.prompts
        #expect(prompts.count == 2)
        #expect(prompts.first?.contains("Sie ist schon ausgewertet") == true && prompts.first?.contains("Was heißt das?") == true)
        #expect(prompts.first?.contains("Maschenregel") == true && prompts.first?.contains("proportional zum Strom") == false)
        let notes = try #require(model.analysis.index(for: id)?.documents.first?.notes)
        #expect(notes.aiOverview == "Sehr gute Fassung." && notes.aiModel == "Claude (einmalige Tiefenanalyse)" && notes.aiDepth == "deep")
        #expect(notes.aiRefinedAt == before.notes?.aiRefinedAt)
        #expect(notes.aiKeyPoints?.map(\.text) == ["Vorhandener Punkt", "Maschenregel: Die Summe aller Spannungen ist null."])
        #expect(notes.aiCards?.map(\.front) == ["Vorhandene Frage?", "Was besagt die Maschenregel?"])

        try await run()
        #expect(StubAIServer.prompts.count == 2)
        await model.annotations.flush()
    }
}
