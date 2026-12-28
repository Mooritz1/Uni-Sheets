import AppKit
import Foundation
import Synchronization
import Testing
@testable import UniSheets

extension AppModel {
    /// Tests hängen nicht am echten Netzteil des Rechners: Fenster offen, Strom wie angegeben.
    func simulatePower(_ state: PowerState, windowOpen: Bool = true) {
        aiPower.read = { state }
        if windowOpen { aiPower.windowOpened(ObjectIdentifier(self)) } else { aiPower.windowClosed(ObjectIdentifier(self)) }
        aiPower.refresh()
    }

    func simulateMainsPower() { simulatePower(PowerState(onAC: true, percent: 80, charging: true)) }
}

/// Spiegelt `windows/tests/power.test.ts`.
@Suite(.serialized)
@MainActor
struct AIPowerTests {
    /// Veränderbarer Stromstand für den Wächter, dazu die gestarteten Läufe (`onBattery`).
    private final class Simulation {
        var power: PowerState
        var started: [Bool] = []
        init(_ power: PowerState) { self.power = power }
    }

    private func p(_ onAC: Bool?, _ percent: Int?, _ charging: Bool = false) -> PowerState { PowerState(onAC: onAC, percent: percent, charging: charging) }

    // MARK: Regeln

    @Test func runsOnlyWithOpenAppOnMains() {
        #expect(AIPower.block(p(true, 80, true), appOpen: true, override: false) == nil)
        #expect(AIPower.block(p(true, nil), appOpen: true, override: false) == nil) // Mac ohne Akku
        #expect(AIPower.block(p(true, 80, true), appOpen: false, override: false) == .appClosed)
        #expect(AIPower.block(p(false, 80), appOpen: true, override: false) == .battery)
        #expect(AIPower.block(p(nil, 80), appOpen: true, override: false) == .battery) // Stromquelle nicht lesbar: nicht starten
    }

    @Test func overrideNeverBelowTwentyPercent() {
        #expect(AIPower.block(p(false, 21), appOpen: true, override: true) == nil)
        #expect(AIPower.block(p(false, 20), appOpen: true, override: true) == .lowBattery)
        #expect(AIPower.block(p(false, 3), appOpen: true, override: true) == .lowBattery)
        #expect(AIPower.block(p(false, nil), appOpen: true, override: true) == .unknownLevel)
        #expect(AIPower.block(p(false, 90), appOpen: false, override: true) == .appClosed)
    }

    @Test func onMainsLimitAppliesOnlyWithoutCharging() {
        #expect(AIPower.block(p(true, 5, true), appOpen: true, override: false) == nil)
        #expect(AIPower.block(p(true, 20), appOpen: true, override: false) == .lowBattery)
        #expect(!AIPower.canOverride(p(true, 20), appOpen: true))
    }

    @Test func textsNameLevelLimitAndSingleRun() {
        #expect(AIPower.overrideWarning(percent: 57).contains("Akku 57 %"))
        #expect(AIPower.overrideWarning(percent: 57).contains("nur für diesen einen Lauf"))
        #expect(AIPower.overrideWarning(percent: nil).contains("20 %"))
        #expect(AIPower.pausedText(.battery, percent: 57).contains("läuft auf Akku (57 %)"))
    }

    // MARK: Wächter

    @Test func overrideEndsWithRunMainsLowBatteryAndClosedWindow() {
        let guardian = AIPowerGuard()
        let sim = Simulation(p(false, 80))
        guardian.read = { sim.power }
        guardian.allowOnBattery(.analysis)
        #expect(guardian.override == nil) // Fenster zu
        guardian.windowOpened(ObjectIdentifier(guardian))
        func allow() { guardian.allowOnBattery(.analysis); #expect(guardian.override == .analysis) }
        allow()
        #expect(guardian.block(for: .analysis) == nil && guardian.block(for: .benchmark) == .battery && guardian.block() == .battery)
        guardian.end(.benchmark)
        #expect(guardian.override == .analysis)
        guardian.end(.analysis)
        #expect(guardian.block(for: .analysis) == .battery)
        allow()
        sim.power = p(true, 80, true); guardian.refresh()
        sim.power = p(false, 80); guardian.refresh()
        #expect(guardian.block(for: .analysis) == .battery) // kurz am Netz: Zustimmung verbraucht
        allow()
        sim.power = p(false, 21); guardian.refresh()
        #expect(guardian.block(for: .analysis) == nil)
        sim.power = p(false, 20); guardian.refresh()
        #expect(guardian.block(for: .analysis) == .lowBattery && guardian.isLocked)
        sim.power = p(false, 30); guardian.refresh()
        #expect(guardian.block(for: .analysis) == .battery)
        allow()
        guardian.windowClosed(ObjectIdentifier(guardian))
        #expect(guardian.override == nil && guardian.block(for: .analysis) == .appClosed)
    }

    @Test func requestAsksOnBatteryAndCancelsTrackedJobs() {
        let guardian = AIPowerGuard()
        let sim = Simulation(p(true, 80, true))
        guardian.read = { sim.power }
        guardian.windowOpened(ObjectIdentifier(guardian))
        let direct = guardian.request { sim.started.append($0) }
        #expect(direct == nil && sim.started == [false])
        let job = Task { _ = try? await Task.sleep(for: .seconds(60)) }
        guardian.track(job, for: .cards)
        #expect(!job.isCancelled)
        sim.power = p(false, 80); guardian.refresh()
        #expect(job.isCancelled)
        let run = guardian.request { sim.started.append($0) }
        #expect(run != nil && sim.started == [false]) // erst nach der Bestätigung
        run?.start()
        #expect(sim.started == [false, true])
        sim.power = p(false, 15)
        let locked = guardian.request { sim.started.append($0) }
        #expect(locked == nil && sim.started == [false, true])
    }

    @Test func trackerReportsOpenAndClosedWindow() {
        let guardian = AIPowerGuard()
        guardian.read = { PowerState(onAC: true, percent: nil) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 50, height: 50), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = WindowPresence.TrackingView()
        view.power = guardian
        window.contentView?.addSubview(view)
        #expect(guardian.windowOpen && guardian.block() == nil)
        window.close()
        #expect(guardian.block() == .appClosed)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        #expect(guardian.windowOpen)
        view.removeFromSuperview()
        #expect(!guardian.windowOpen)
    }

    // MARK: Auswertung und Nachtlauf (über HTTP mit Attrappe)

    private func until(_ what: String, _ condition: () async -> Bool) async throws {
        for _ in 0..<600 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("Zeitlimit: \(what)")
    }

    /// Modell mit zwei fertig analysierten Dateien; die lokale KI ist noch aus.
    private func makeModel(_ base: URL) async throws -> (model: AppModel, module: UUID) {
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
        model.simulatePower(p(false, 80))
        await model.link(try #require(model.graph.systemNode(.documents)).id, to: root, autoScan: true)
        model.analysis.enqueueAllModules()
        try await until("Analyse") { model.graph.allNodes.contains { $0.kind == .module } && !model.analysis.isBusy }
        return (model, try #require(model.graph.allNodes.first { $0.kind == .module }).id)
    }

    private func refined(_ model: AppModel, _ id: UUID) async -> Int {
        await model.analysis.loadIndex(for: id)?.documents.filter { $0.notes?.aiRefinedAt != nil }.count ?? 0
    }

    private func enableAI(_ model: AppModel, _ change: (inout LocalAISettings) -> Void = { _ in }) {
        var ai = model.settings.localAI
        ai.provider = .ollama
        ai.baseURL = SlowOllama.url
        ai.model = "klein:4b"
        ai.schedule.prepareCards = false
        ai.schedule.improveKnowledge = false
        change(&ai)
        model.settings.localAI = ai
    }

    @Test func analysisPausesOnBatteryAndResumesWithoutLoss() async throws {
        URLProtocol.registerClass(SlowOllama.self)
        defer { URLProtocol.unregisterClass(SlowOllama.self) }
        SlowOllama.reset()
        let base = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let (model, id) = try await makeModel(base)

        // Auf Akku: Einschalten, „Jetzt auswerten“ und „Neu auswerten“ ohne Bestätigung lösen keine Anfrage aus.
        enableAI(model)
        await model.analysis.startRefinement()
        await model.analysis.startRefinement(redo: true)
        try await Task.sleep(for: .milliseconds(300))
        #expect(SlowOllama.state.withLock { $0.chats } == 0)

        // Netzteil dran: startet von selbst. Die erste Datei wird fertig, die zweite hängt in der Anfrage.
        SlowOllama.state.withLock { $0.hangAfter = 1 }
        model.simulateMainsPower()
        try await until("zweite Anfrage") { SlowOllama.state.withLock { $0.chats } == 2 }
        #expect(await refined(model, id) == 1)

        // Netzteil weg: Anfrage abgebrochen, Modell entladen, nichts gilt als fehlgeschlagen.
        model.simulatePower(p(false, 79))
        try await until("Pause") { !model.analysis.isBusy && SlowOllama.state.withLock { $0.unloaded.contains("klein:4b") } }
        #expect(!model.analysis.aiProgress.running && model.analysis.aiLastError == nil)
        #expect(await refined(model, id) == 1)

        // Netzteil wieder dran: nur die unterbrochene Datei kommt erneut dran.
        SlowOllama.state.withLock { $0.hangAfter = nil }
        model.simulateMainsPower()
        try await until("fertig") { await refined(model, id) == 2 && !model.analysis.isBusy }
        #expect(SlowOllama.state.withLock { $0.chats } == 3)

        // „Neu auswerten“ auf Akku ohne Bestätigung verwirft nichts, mit Bestätigung läuft es und endet danach.
        model.simulatePower(p(false, 60))
        await model.analysis.startRefinement(redo: true)
        #expect(await refined(model, id) == 2)
        await model.analysis.startRefinement(redo: true, onBattery: true)
        try await until("Override-Lauf") { await refined(model, id) == 2 && !model.analysis.isBusy && model.aiPower.override == nil }
        #expect(SlowOllama.state.withLock { $0.chats } == 5)

        // Override bis 20 %: dann Stopp, und über 20 % geht es nicht von selbst weiter.
        SlowOllama.state.withLock { $0.hangAfter = 5 }
        await model.analysis.startRefinement(redo: true, onBattery: true)
        try await until("hängt") { SlowOllama.state.withLock { $0.chats } == 6 }
        model.simulatePower(p(false, 20))
        try await until("Stopp bei 20 %") { !model.analysis.isBusy }
        #expect(model.aiPower.override == nil && model.aiPower.block(for: .analysis) == .lowBattery)
        model.simulatePower(p(false, 40))
        try await Task.sleep(for: .milliseconds(300))
        #expect(SlowOllama.state.withLock { $0.chats } == 6 && !model.analysis.isBusy)
        await model.flush()
    }

    @Test func nightRunWaitsForMainsAndKeepsRedoWish() async throws {
        URLProtocol.registerClass(SlowOllama.self)
        defer { URLProtocol.unregisterClass(SlowOllama.self) }
        SlowOllama.reset()
        let base = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let (model, id) = try await makeModel(base)
        enableAI(model) {
            $0.schedule.enabled = true
            $0.schedule.onlyInWindow = false
            $0.schedule.startMinutes = 60
            $0.schedule.endMinutes = 420
            $0.schedule.redoAllNext = true
        }
        let scheduler = AIScheduler(model: model), log = NightRunLog(paths: model.paths)
        let night = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 2)))
        scheduler.advance(now: night)
        #expect(model.analysis.scheduledRunUntil == nil && model.settings.localAI.schedule.redoAllNext)
        #expect(log.lastRun().last?.contains("Pausiert: Der Mac läuft auf Akku (80 %).") == true)
        #expect(SlowOllama.state.withLock { $0.chats } == 0)

        model.simulateMainsPower()
        scheduler.advance(now: night.addingTimeInterval(60))
        #expect(model.analysis.scheduledRunUntil != nil)
        try await until("Lauf begonnen") { !model.settings.localAI.schedule.redoAllNext }
        try await until("ausgewertet") { await refined(model, id) == 2 && !model.analysis.isBusy }

        model.simulatePower(p(true, 80, true), windowOpen: false)
        scheduler.advance(now: night.addingTimeInterval(120))
        #expect(model.analysis.scheduledRunUntil == nil)
        #expect(log.lastRun().last?.contains("Das Fenster von Uni-Sheets ist geschlossen.") == true)
        scheduler.advance(now: night.addingTimeInterval(6 * 3_600))
        try await until("Ende") { log.lastRun().contains { $0.contains("Ende: Zeitraum beendet") } }
        await model.flush()
    }
}

/// Sparsamer Nachtlauf über HTTP mit Attrappe. Spiegelt `windows/tests/night-economy.test.ts`; Teile ohne Modell: `NightEconomyTests`.
extension AIPowerTests {
    private static let night = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 2))!

    @Test func nightWithoutOpenFilesLoadsNoModel() async throws {
        URLProtocol.registerClass(SlowOllama.self)
        defer { URLProtocol.unregisterClass(SlowOllama.self) }
        SlowOllama.reset()
        let base = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let (model, id) = try await makeModel(base)
        model.simulateMainsPower()
        enableAI(model) { $0.schedule.enabled = true; $0.nightModel = "gross:27b" }
        try await until("tagsüber ausgewertet") { await refined(model, id) == 2 && !model.analysis.isBusy }
        let chats = SlowOllama.state.withLock { $0.chats }
        #expect(await model.analysis.hasNightWork() == false)

        let scheduler = AIScheduler(model: model), log = NightRunLog(paths: model.paths)
        scheduler.advance(now: Self.night)
        try await until("Ende") { log.lastRun().contains { $0.contains("Ende: Nichts Neues, kein Modell geladen") } }
        #expect(!log.lastRun().contains { $0.contains("bereit") })
        #expect(SlowOllama.state.withLock { $0.chats } == chats)
        let first = try #require(model.analysis.index(for: id)?.documents.first)
        #expect(!FileManager.default.fileExists(atPath: ReplyJournal.file(model.paths, first.id).path))

        // Nur auf ausdrücklichen Wunsch noch einmal gründlicher.
        model.settings.localAI.schedule.improveDayFiles = true
        #expect(await model.analysis.hasNightWork())
        scheduler.stop()
        await model.flush()
    }

    @Test func givesUpAfterThreeFailuresUntilAsked() async throws {
        URLProtocol.registerClass(SlowOllama.self)
        defer { URLProtocol.unregisterClass(SlowOllama.self) }
        SlowOllama.reset()
        SlowOllama.state.withLock { $0.fails = true }
        let base = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let (model, id) = try await makeModel(base)
        model.simulateMainsPower()
        enableAI(model)
        for _ in 0..<5 {
            try await Task.sleep(for: .milliseconds(300))
            try await until("Lauf") { !model.analysis.isBusy }
            model.analysis.scheduleAllRefinements()
        }
        try await Task.sleep(for: .milliseconds(300))
        try await until("Lauf") { !model.analysis.isBusy }
        #expect(SlowOllama.state.withLock { $0.chats } == 6) // zwei Dateien, je drei Versuche
        #expect(await model.analysis.hasNightWork() == false)

        SlowOllama.state.withLock { $0.fails = false }
        await model.analysis.startRefinement()
        try await until("fertig") { await refined(model, id) == 2 && !model.analysis.isBusy }
        #expect(model.analysis.index(for: id)?.documents.allSatisfy { $0.notes?.aiFailures == nil } == true)
        await model.flush()
    }

    @Test func staysAwakeOnlyWhileWorkIsWaiting() async throws {
        URLProtocol.registerClass(SlowOllama.self)
        defer { URLProtocol.unregisterClass(SlowOllama.self) }
        SlowOllama.reset()
        let base = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let (model, _) = try await makeModel(base)
        enableAI(model) { $0.schedule.enabled = true; $0.schedule.onlyInWindow = true; $0.schedule.redoAllNext = true }
        model.simulateMainsPower()
        let lid = LidSleep(paths: model.paths, setDisabled: { _ in true })
        let scheduler = AIScheduler(model: model, lid: lid)
        scheduler.advance(now: Self.night.addingTimeInterval(-11 * 3_600)) // 15 Uhr: noch zu früh
        try await Task.sleep(for: .milliseconds(200))
        #expect(!lid.isHeld)
        let evening = Self.night.addingTimeInterval(-4 * 3_600)
        scheduler.advance(now: evening)
        try await until("wach") { lid.isHeld }
        model.simulatePower(p(false, 80))
        scheduler.advance(now: evening.addingTimeInterval(30))
        #expect(!lid.isHeld)
        model.simulateMainsPower()
        scheduler.advance(now: evening.addingTimeInterval(60))
        #expect(lid.isHeld)
        scheduler.stop()
        #expect(!lid.isHeld)
        scheduler.advance(now: evening.addingTimeInterval(90))
        #expect(!lid.isHeld)
        await model.flush()
    }
}

/// Früheres nächtliches Wecken: wird entfernt, mit Passwort nur, wenn der Systemdienst wirklich noch da ist.
@MainActor
struct NightWakeCleanupTests {
    @Test func removesAgentSilentlyAndGuardOnlyWhenInstalled() throws {
        let dir = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        final class Calls { var admin: [String] = []; var launchctl: [[String]] = [] }
        let calls = Calls(), script = dir.appending(path: "nightwake.sh"), agent = dir.appending(path: "a.plist")
        var cleanup = NightWakeCleanup(systemFiles: [script], agentFile: agent, uid: 501,
                                       runAdmin: { calls.admin.append($0) }, launchctl: { calls.launchctl.append($0) })
        cleanup.removeAgent()
        try cleanup.removeGuard()
        #expect(calls.admin.isEmpty && calls.launchctl.isEmpty && !cleanup.guardInstalled)

        for file in [script, agent] { try Data("x".utf8).write(to: file) }
        cleanup.removeAgent()
        #expect(calls.launchctl == [["bootout", "gui/501/de.unisheets.nightrun"]] && !FileManager.default.fileExists(atPath: agent.path))
        #expect(cleanup.guardInstalled && calls.admin.isEmpty)
        try cleanup.removeGuard()
        #expect(calls.admin == [NightWakeCleanup.uninstallCommand])
        cleanup.runAdmin = { _ in throw NightWakeCleanup.Failure(errorDescription: "Abgebrochen") }
        #expect(throws: NightWakeCleanup.Failure.self) { try cleanup.removeGuard() }
    }

    @Test func uninstallCommandIsValidShellAndAppleScript() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-n", "-c", NightWakeCleanup.uninstallCommand]
        try p.run()
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        var error: NSDictionary?
        #expect(NSAppleScript(source: NightWakeCleanup.appleScript(shell: NightWakeCleanup.uninstallCommand))?.compileAndReturnError(&error) == true, "\(String(describing: error))")
        #expect(NightWakeCleanup.appleScript(shell: #"a "b" \c"#) == #"do shell script "a \"b\" \\c" with administrator privileges"#)
    }

    @Test func logShowsLastRun() throws {
        let dir = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = NightRunLog(file: dir.appending(path: "Logs/Nachtlauf.log"))
        #expect(log.lastRun().isEmpty)
        for text in ["\(NightRunLog.beginMarker) 1", "Ende", "\(NightRunLog.beginMarker) 2", "Modell", "Ende"] { log.append(text) }
        #expect(log.lastRun().count == 3 && log.lastRun()[0].hasSuffix("beginnt 2"))
    }
}

/// Ollama-Attrappe, deren Antworten ab einer bestimmten Anfrage ausbleiben, bis der Aufrufer abbricht.
final class SlowOllama: URLProtocol, @unchecked Sendable {
    struct State {
        var chats = 0
        /// Anfragen nach dieser Anzahl bekommen keine Antwort (nil = alle antworten).
        var hangAfter: Int?
        var unloaded: [String] = []
        /// Jede Auswertung scheitert mit einem Fehler, der nur diese Datei betrifft.
        var fails = false
    }
    static let url = "http://127.0.0.1:59322"
    static let state = Mutex(State())
    static func reset() { state.withLock { $0 = State() } }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.port == 59_322 }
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
        let sent = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        var json: [String: Any] = [:]
        var status = 200
        switch request.url?.path {
        case "/api/version": json = ["version": "1"]
        case "/api/tags": json = ["models": [["name": "klein:4b", "size": 3_000_000_000] as [String: Any]]]
        case "/api/show": json = ["capabilities": ["completion", "vision"]]
        case "/api/generate":
            if let name = sent["model"] as? String { Self.state.withLock { $0.unloaded.append(name) } }
        case "/api/chat":
            json = ["message": ["content": #"{"sections":[],"summaries":[],"overview":"Der Regelkreis vergleicht Sollwert und Istwert und regelt die Abweichung aus.","examFocus":[]}"#]]
            let isProbe = String(decoding: body, as: UTF8.self).contains("Bereit")
            let hangs = Self.state.withLock { s in
                if isProbe { return false }
                s.chats += 1
                return s.hangAfter.map { s.chats > $0 } ?? false
            }
            if hangs { return }
            if !isProbe, Self.state.withLock({ $0.fails }) { status = 500; json = ["error": "unexpected EOF"] }
        default: break
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: (try? JSONSerialization.data(withJSONObject: json)) ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }
}
