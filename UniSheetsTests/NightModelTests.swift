import Foundation
import Synchronization
import Testing
@testable import UniSheets

/// Ladefehler und Ersatzmodell. Spiegelt `windows/tests/night-model.test.ts`.
@MainActor
struct NightModelTests {
    nonisolated static let original = "model requires 18.4 GiB but only 17.3 GiB are available (after 512.0 MiB overhead)"

    @Test func loadErrorsStopTheRun() {
        let e = LocalAIError.server(status: 500, text: Self.original)
        #expect(e.kind == .model && e.outOfMemory)
        #expect(e.message.contains("nötig 18,4 GiB, frei 17,3 GiB"))
        for text in ["model requires more system memory (18.4 GiB) than is available (17.3 GiB)", "insufficient memory"] {
            #expect(LocalAIError.server(status: 500, text: text).outOfMemory)
        }
        for text in ["llama: failed to load model", "Load failed", "unable to load model: /x/blob"] {
            let e = LocalAIError.server(status: 500, text: text)
            #expect(e.kind == .model && !e.outOfMemory)
        }
        #expect(LocalAIError.server(status: 500, text: "unexpected EOF").kind == .server)
        #expect(LocalAIError.server(status: 404, text: "model not found").kind == .model)
    }

    private let gb: Int64 = 1_000_000_000
    private var installed: [InstalledModel] {
        [InstalledModel(name: "qwen3.5:4b", sizeBytes: 3 * gb, parameterSize: "4B"), InstalledModel(name: "qwen3.5:27b", sizeBytes: 17 * gb, parameterSize: "27B"),
         InstalledModel(name: "qwen3.5:9b", sizeBytes: 6 * gb, parameterSize: "9B"), InstalledModel(name: "gpt-oss:120b-cloud", sizeBytes: 384, parameterSize: "120B"),
         InstalledModel(name: "nomic-embed-text", sizeBytes: 5 * gb, parameterSize: "7B"), InstalledModel(name: "text:8b", sizeBytes: 5 * gb, parameterSize: "8B")]
    }
    private var infos: [String: ModelInfo] {
        var out = Dictionary(uniqueKeysWithValues: installed.map { ($0.name, ModelInfo(readable: true, capabilities: ["completion", "vision"])) })
        out["nomic-embed-text"] = ModelInfo(readable: true, capabilities: ["embedding"])
        out["text:8b"] = ModelInfo(readable: true, capabilities: ["completion"])
        return out
    }

    private func check(night: String = "qwen3.5:27b", failing: [String: LocalAIError]) async -> (NightModelCheck.Result, [String]) {
        var probed: [String] = []
        let r = await NightModelCheck.run(night: night, day: "qwen3.5:4b", installed: installed, infos: infos, ramGB: 24) { probed.append($0); return failing[$0] }
        return (r, probed)
    }

    @Test func fallsBackToNextSmallerSuitableModel() async {
        let oom = LocalAIError.server(status: 500, text: Self.original)
        var (r, probed) = await check(failing: [:])
        #expect(r == .init(model: "qwen3.5:27b", notes: []) && probed == ["qwen3.5:27b"])
        (r, probed) = await check(failing: ["qwen3.5:27b": oom])
        #expect(r.model == "qwen3.5:9b" && probed == ["qwen3.5:27b", "qwen3.5:9b"])
        #expect(r.notes[0] == "„qwen3.5:27b“ passt nicht in den Speicher, stattdessen „qwen3.5:9b“ verwendet." && r.notes[1].hasPrefix("Empfehlung"))
        // Cloud-, Einbettungs- und reine Textmodelle kommen nie infrage; zuletzt das Tagesmodell.
        (r, probed) = await check(failing: ["qwen3.5:27b": oom, "qwen3.5:9b": oom])
        #expect(r.model == "qwen3.5:4b" && probed == ["qwen3.5:27b", "qwen3.5:9b", "qwen3.5:4b"])
        (r, _) = await check(failing: ["qwen3.5:27b": oom, "qwen3.5:9b": oom, "qwen3.5:4b": oom])
        #expect(r.model == nil && r.notes[0].contains("Nichts ausgewertet"))
        (r, _) = await check(night: "weg:30b", failing: ["weg:30b": LocalAIError(message: "", kind: .model)])
        #expect(r.notes[0].contains("ist nicht installiert"))
        (r, probed) = await check(failing: ["qwen3.5:27b": LocalAIError(message: "aus", kind: .unreachable)])
        #expect(r.model == nil && probed.count == 1)
    }

    private static func refinedDocument() -> IndexedDocument {
        var d = IndexedDocument(relativePath: "VL1.pdf", fileType: .pdf, fingerprint: FileFingerprint(size: 1, modifiedAt: .distantPast),
                                pageCount: 10, title: "VL1", usedOCR: false, keywords: [], topics: [], analyzedAt: .distantPast)
        d.notes = .empty
        d.notes?.aiRefinedAt = .now
        return d
    }

    @Test func substituteNeverDowngradesBetterResults() {
        var doc = Self.refinedDocument()
        let plan = { (only: String?) in AnalysisCoordinator.NightPlan(model: "qwen3.5:9b", deep: false, cards: false, upgrade: true, upgradeOnlyFrom: only) }
        doc.notes?.aiModel = "qwen3.5:27b"
        #expect(AnalysisCoordinator.needsNightWork(doc, plan(nil)))
        #expect(!AnalysisCoordinator.needsNightWork(doc, plan("qwen3.5:4b")))
        doc.notes?.aiModel = "qwen3.5:4b"
        #expect(AnalysisCoordinator.needsNightWork(doc, plan("qwen3.5:4b")))
        var ai = LocalAISettings()
        ai.model = "qwen3.5:4b"
        ai.nightModel = "qwen3.5:27b"
        #expect(ai.nightRun(override: "qwen3.5:9b").model == "qwen3.5:9b" && ai.nightRun(override: nil).model == "qwen3.5:27b")
    }

    /// Ganzer Weg über HTTP: Modell zu groß → Meldung, Lauf hält nach der ersten Datei an, keine Datei gilt als fehlgeschlagen;
    /// danach findet die Vorabprüfung das kleinere Modell und der Lauf wertet damit aus.
    @Test func runStopsOnLoadErrorAndContinuesWithSubstitute() async throws {
        URLProtocol.registerClass(FakeOllama.self)
        defer { URLProtocol.unregisterClass(FakeOllama.self) }
        let base = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appending(path: "Uni"), moduleURL = root.appending(path: "Inhalt/1. Semester/Regelungstechnik")
        try FileManager.default.createDirectory(at: moduleURL, withIntermediateDirectories: true)
        for name in ["VL1", "VL2"] {
            try TestDocuments.writePDF(to: moduleURL.appending(path: "\(name).pdf"), pages: [[
                TestDocuments.Line(text: "Regelkreis \(name)", size: 26, bold: true),
                TestDocuments.Line(text: "Der Regelkreis vergleicht Sollwert und Istwert und bildet die Regelabweichung."),
            ]])
        }
        let model = AppModel(paths: AppSupportPaths(base: base.appending(path: "Support")))
        await model.load()
        model.simulateMainsPower()
        let docs = try #require(model.graph.systemNode(.documents)).id
        await model.link(docs, to: root, autoScan: true)
        model.analysis.enqueueAllModules()
        func until(_ what: String, _ condition: () async -> Bool) async throws {
            for _ in 0..<600 {
                if await condition() { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            Issue.record("Zeitlimit: \(what)")
        }
        try await until("Analyse") { !model.graph.allNodes.filter { $0.kind == .module }.isEmpty && !model.analysis.isBusy }
        let module = try #require(model.graph.allNodes.first { $0.kind == .module })
        func usedModels() async -> [String?] { await model.analysis.loadIndex(for: module.id)?.documents.map { $0.notes?.aiModel } ?? [] }

        var ai = model.settings.localAI
        ai.provider = .ollama
        ai.baseURL = FakeOllama.url
        ai.model = "klein:4b"
        ai.nightModel = "gross:27b"
        ai.schedule.enabled = true
        ai.schedule.prepareCards = false
        ai.schedule.improveKnowledge = false
        ai.schedule.improveDayFiles = true
        // Tagsüber: Das Einschalten wertet beide Dateien mit dem Tagesmodell aus.
        model.settings.localAI = ai
        model.analysis.scheduleAllRefinements()
        try await until("Tagesmodell") { await usedModels() == ["klein:4b", "klein:4b"] && !model.analysis.isBusy }
        model.analysis.runStats = (0, 0)
        FakeOllama.chats.withLock { $0 = [] }
        model.analysis.scheduledRunUntil = .now.addingTimeInterval(3_600)
        model.analysis.scheduleAllRefinements()
        try await until("Lauf angehalten") { model.analysis.aiLastError != nil && !model.analysis.isBusy }
        #expect(FakeOllama.chats.withLock { $0 } == ["gross:27b"])
        #expect(model.analysis.runStats == (0, 0))
        #expect(model.analysis.aiLastError?.contains("passt nicht in den freien Arbeitsspeicher") == true)

        let run = NightRun(paths: model.paths)
        run.log.append(NightRunLog.beginMarker)
        // Feste 32 GB: Das Ergebnis darf nicht vom Arbeitsspeicher des Testrechners abhängen (CI-Rechner haben 7 bis 14 GB).
        let chosen = await run.prepareModel(ai, ramGB: 32)
        #expect(chosen == "mittel:9b")
        model.analysis.nightModelOverride = chosen
        model.analysis.scheduleAllRefinements()
        try await until("Ersatzmodell") { await usedModels() == ["mittel:9b", "mittel:9b"] && !model.analysis.isBusy }
        #expect(model.analysis.runStats == (2, 0))
        #expect(model.settings.localAI.nightModel == "gross:27b")
        run.finished(reason: "Alles ausgewertet", refined: 2, failed: 0, error: nil)
        let lines = run.log.lastRun()
        #expect(lines.contains { $0.contains("„gross:27b“ passt nicht in den Speicher, stattdessen „mittel:9b“ verwendet") })
        #expect(lines.last?.contains("2 Datei(en) ausgewertet, 0 fehlgeschlagen") == true)
    }
}

/// Ollama-Attrappe für `URLSession.shared` (eigener Port, spricht nie mit dem echten Ollama).
final class FakeOllama: URLProtocol, @unchecked Sendable {
    static let url = "http://127.0.0.1:59321"
    static let chats = Mutex<[String]>([])

    override class func canInit(with request: URLRequest) -> Bool { request.url?.port == 59_321 }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while case let n = stream.read(&buffer, maxLength: buffer.count), n > 0 { body.append(contentsOf: buffer[..<n]) }
            stream.close()
        }
        let name = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["model"] as? String ?? ""
        var status = 200, json: [String: Any] = [:]
        switch request.url?.path {
        case "/api/version": json = ["version": "1"]
        case "/api/tags": json = ["models": [("gross:27b", 17), ("mittel:9b", 6), ("klein:4b", 3)].map { ["name": $0.0, "size": $0.1 * 1_000_000_000] }]
        case "/api/show": json = ["capabilities": ["completion", "vision"]]
        case "/api/chat":
            Self.chats.withLock { $0.append(name) }
            if name == "gross:27b" {
                status = 500
                json = ["error": NightModelTests.original]
            } else {
                json = ["message": ["content": #"{"sections":[],"summaries":[],"overview":"Der Regelkreis vergleicht Sollwert und Istwert und regelt die Abweichung aus.","examFocus":[]}"#]]
            }
        default: break
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: (try? JSONSerialization.data(withJSONObject: json)) ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }
}
