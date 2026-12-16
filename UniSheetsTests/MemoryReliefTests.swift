import Foundation
import Testing
@testable import UniSheets

/// Spiegelt `windows/tests/memory-relief.test.ts`: beide Plattformen entscheiden und beenden gleich.
@MainActor
final class FakeMemorySystem: MemoryReliefSystem {
    var physicalBytes: Int64 = 24 * FakeMemorySystem.gib
    var available: Int64 = 6 * FakeMemorySystem.gib
    var idle: Double = 3_600
    var apps: [RunningApp] = []
    /// Apps, die auf die Bitte zum Beenden nicht reagieren (ungespeicherte Änderungen).
    var stubborn: Set<String> = []
    var quitRequests: [String] = []
    var launched: [String] = []
    static let gib: Int64 = 1_073_741_824

    func availableBytes() -> Int64 { available }
    func idleSeconds() -> Double { idle }
    func runningApps() -> [RunningApp] { apps }
    func isRunning(_ id: String) -> Bool { apps.contains { $0.id == id } }
    func requestQuit(_ id: String) -> Bool {
        quitRequests.append(id)
        guard !stubborn.contains(id), let app = apps.first(where: { $0.id == id }) else { return true }
        apps.removeAll { $0.id == id }
        available += app.memoryBytes
        return true
    }
    func launch(path: String) async -> Bool { launched.append(path); return true }
}

@MainActor
final class FakeModels: MemoryReliefModels {
    var sizes: [String: Int64] = [:]
    var loadedModels: [String: Int64] = [:]
    var unloaded: [String] = []
    weak var system: FakeMemorySystem?
    func sizeBytes(of model: String) async -> Int64? { sizes[model] }
    func loaded() async -> [String: Int64] { loadedModels }
    func unload(_ model: String) async {
        unloaded.append(model)
        if let bytes = loadedModels.removeValue(forKey: model) { system?.available += bytes }
    }
}

@Suite("Speicher für den Nachtlauf freimachen")
@MainActor
struct MemoryReliefTests {
    static let gib = FakeMemorySystem.gib

    private func app(_ id: String, _ gb: Double, path: String? = nil) -> RunningApp {
        RunningApp(id: id, name: id, memoryBytes: Int64(gb * Double(Self.gib)), launchPath: path ?? "/Applications/\(id).app")
    }

    private func makeStore() -> MemoryReliefStore {
        let dir = FileManager.default.temporaryDirectory.appending(path: "relief-\(UUID().uuidString)", directoryHint: .isDirectory)
        return MemoryReliefStore(paths: AppSupportPaths(base: dir))
    }

    private func settings(allowed: [String] = [], enabled: Bool = true, unload: Bool = false, restart: Bool = true) -> LocalAISettings {
        var s = LocalAISettings()
        s.provider = .ollama
        s.model = "qwen3.5:4b"
        s.nightModel = "qwen3.5:9b"
        s.schedule.enabled = true
        s.schedule.freeMemory.enabled = enabled
        s.schedule.freeMemory.allowed = allowed.map { AllowedApp(id: $0, name: $0) }
        s.schedule.freeMemory.unloadOtherModels = unload
        s.schedule.freeMemory.restartAfter = restart
        return s
    }

    private func runner(_ system: FakeMemorySystem, _ models: FakeModels, store: MemoryReliefStore? = nil, now: @escaping @Sendable () -> Date = { Date() }) -> MemoryReliefRunner {
        models.system = system
        return MemoryReliefRunner(system: system, models: models, store: store ?? makeStore(), pause: { _ in }, clock: now)
    }

    // MARK: Einstellungen

    @Test func defaultsAreOffAndTolerant() throws {
        #expect(AISchedule().freeMemory.enabled == false)
        #expect(AISchedule().freeMemory.allowed.isEmpty)
        let old = try JSONDecoder().decode(AISchedule.self, from: Data(#"{"enabled":true}"#.utf8))
        #expect(old.freeMemory == MemoryReliefSettings())
        let json = #"{"freeMemory":{"enabled":true,"allowed":[{"id":"a","name":"A"},{"id":"a","name":"Doppelt"},{"id":"","name":"leer"}],"restartAfter":false}}"#
        let s = try JSONDecoder().decode(AISchedule.self, from: Data(json.utf8))
        #expect(s.freeMemory.enabled && !s.freeMemory.restartAfter && !s.freeMemory.unloadOtherModels)
        #expect(s.freeMemory.allowed == [AllowedApp(id: "a", name: "A")])
        let broken = try JSONDecoder().decode(AISchedule.self, from: Data(#"{"freeMemory":{"enabled":"ja"}}"#.utf8))
        #expect(broken.freeMemory.enabled == false)
    }

    // MARK: Schutz und Bedarf

    @Test func systemAndLocalAIAppsAreNeverOffered() {
        let all = [
            app("com.apple.finder", 0.4), app("com.apple.dock", 0.2), app("de.unisheets.app", 1), app("com.electron.ollama", 0.5),
            RunningApp(id: "x.ollama.helper", name: "Ollama", memoryBytes: 1, launchPath: nil),
            RunningApp(id: "ai.elementlabs.lmstudio", name: "LM Studio", memoryBytes: 2, launchPath: nil),
            RunningApp(id: "com.apple.something", name: "Dienst", memoryBytes: 1, launchPath: "/System/Library/CoreServices/Dienst.app"),
            app("com.google.Chrome", 3), app("com.apple.Safari", 1), app("md.obsidian", 0.5),
        ]
        let offered = MemoryRelief.offerable(all).map(\.id)
        #expect(offered == ["com.google.Chrome", "com.apple.Safari", "md.obsidian"])
        // Auch eine ausdrücklich erlaubte geschützte Kennung wird nie ein Kandidat.
        var r = MemoryReliefSettings()
        r.allowed = [AllowedApp(id: "com.apple.finder", name: "Finder"), AllowedApp(id: "com.google.Chrome", name: "Chrome")]
        #expect(MemoryRelief.candidates(running: all, settings: r).map(\.id) == ["com.google.Chrome"])
    }

    @Test func neededMemoryAndDecision() {
        let need = MemoryRelief.neededBytes(modelBytes: 6 * Self.gib)
        let needGiB: Double = Double(need) / Double(Self.gib)
        let expectedGiB: Double = 6 * 1.15 + 2.5
        #expect(abs(needGiB - expectedGiB) < 0.01)
        let big = app("a", 5), small = app("b", 2), huge = app("c", 8)
        #expect(MemoryRelief.decide(needed: 10 * Self.gib, available: 12 * Self.gib, unloadable: 0, physical: 24 * FakeMemorySystem.gib, candidates: [big]) == .enough)
        // Passt auch bei leerem Rechner nicht: gar nichts beenden.
        #expect(MemoryRelief.decide(needed: 22 * Self.gib, available: 2 * Self.gib, unloadable: 0, physical: 24 * FakeMemorySystem.gib, candidates: [huge]) == .tooBig)
        // Selbst alles Erlaubte reicht nicht: gar nichts beenden.
        if case .insufficient = MemoryRelief.decide(needed: 12 * Self.gib, available: 3 * Self.gib, unloadable: 0, physical: 24 * FakeMemorySystem.gib, candidates: [big, small]) {} else { Issue.record("insufficient erwartet") }
        // Die kleinste App, die allein reicht, kommt zuerst; die anderen folgen als Reserve.
        let d = MemoryRelief.decide(needed: 10 * Self.gib, available: 4 * Self.gib, unloadable: 0, physical: 24 * FakeMemorySystem.gib, candidates: [huge, big, small])
        #expect(d == .free(order: [huge, big, small]))
        let d2 = MemoryRelief.decide(needed: 10 * Self.gib, available: 6 * Self.gib, unloadable: 0, physical: 24 * FakeMemorySystem.gib, candidates: [huge, big, small])
        #expect(d2 == .free(order: [big, huge, small]))
        // Entladene Modelle zählen mit.
        #expect(MemoryRelief.decide(needed: 10 * Self.gib, available: 4 * Self.gib, unloadable: 7 * Self.gib, physical: 24 * FakeMemorySystem.gib, candidates: []) == .free(order: []))
    }

    // MARK: Ablauf

    @Test func offByDefaultTouchesNothing() async {
        let system = FakeMemorySystem(), models = FakeModels()
        system.apps = [app("big", 8)]
        models.sizes["qwen3.5:9b"] = 6 * Self.gib
        let r = runner(system, models)
        let out = await r.prepare(settings: settings(allowed: ["big"], enabled: false))
        #expect(out == .proceed && system.quitRequests.isEmpty && models.unloaded.isEmpty)
    }

    @Test func enoughFreeMemoryMeansNoIntervention() async {
        let system = FakeMemorySystem(), models = FakeModels()
        system.available = 16 * Self.gib
        system.apps = [app("big", 8)]
        models.sizes["qwen3.5:9b"] = 6 * Self.gib
        let r = runner(system, models)
        let out = await r.prepare(settings: settings(allowed: ["big"]))
        #expect(out == .proceed)
        #expect(system.quitRequests.isEmpty && r.closed.isEmpty)
        #expect(r.recentLog.last?.contains("Speicher reicht") == true)
    }

    @Test func quitsOnlyAllowedAppsUntilItFitsAndRestoresThem() async {
        let system = FakeMemorySystem(), models = FakeModels()
        system.available = 4 * Self.gib
        system.apps = [app("big", 8), app("middle", 5), app("notAllowed", 9), app("small", 1)]
        models.sizes["qwen3.5:9b"] = 6 * Self.gib   // nötig ≈ 9,4 GiB
        let store = makeStore()
        let r = runner(system, models, store: store)
        let s = settings(allowed: ["big", "middle", "small"])
        let out = await r.prepare(settings: s)
        #expect(out == .proceed)
        #expect(system.quitRequests == ["big"])             // nötig ≈ 9,4 GiB, es fehlen 5,4: die kleinste App, die allein reicht
        #expect(r.closed.map(\.id) == ["big"])
        // Zustand ist gespeichert (übersteht einen Neustart der App).
        #expect(store.loadClosed().map(\.id) == ["big"])
        await r.restore(settings: s, reason: "Test")
        #expect(system.launched == ["/Applications/big.app"])
        #expect(r.closed.isEmpty && store.loadClosed().isEmpty)
    }

    @Test func appsAskingAboutUnsavedChangesAreSkippedNotForced() async {
        let system = FakeMemorySystem(), models = FakeModels()
        system.available = 4 * Self.gib
        system.apps = [app("editor", 6), app("browser", 9)]   // der Editor ist die kleinste ausreichende App und kommt zuerst
        system.stubborn = ["editor"]
        models.sizes["qwen3.5:9b"] = 6 * Self.gib
        let r = runner(system, models)
        _ = await r.prepare(settings: settings(allowed: ["editor", "browser"]))
        #expect(system.isRunning("editor"))                 // nie erzwungen
        #expect(r.closed.map(\.id) == ["browser"])
        #expect(r.recentLog.contains { $0.contains("ungespeicherte") })
    }

    @Test func hopelessCasesLeaveEverythingAlone() async {
        let system = FakeMemorySystem(), models = FakeModels()
        system.available = 2 * Self.gib
        system.apps = [app("tiny", 1)]
        models.sizes["qwen3.5:9b"] = 6 * Self.gib
        let r = runner(system, models)
        _ = await r.prepare(settings: settings(allowed: ["tiny"]))
        #expect(system.quitRequests.isEmpty)
        models.sizes["qwen3.5:9b"] = 20 * Self.gib           // größer als 90 % des Speichers
        _ = await r.prepare(settings: settings(allowed: ["tiny"]))
        #expect(system.quitRequests.isEmpty)
        models.sizes["qwen3.5:9b"] = nil                     // Größe unbekannt
        _ = await r.prepare(settings: settings(allowed: ["tiny"]))
        #expect(system.quitRequests.isEmpty)
    }

    @Test func waitsForQuietThenGivesUp() async {
        let system = FakeMemorySystem(), models = FakeModels()
        system.available = 4 * Self.gib
        system.idle = 30
        system.apps = [app("big", 8)]
        models.sizes["qwen3.5:9b"] = 6 * Self.gib
        final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 1_000_000) }
        let clock = Clock()
        let r = runner(system, models, now: { clock.now })
        let s = settings(allowed: ["big"])
        #expect(await r.prepare(settings: s) == .waitForIdle)
        clock.now.addTimeInterval(10 * 60)
        #expect(await r.prepare(settings: s) == .waitForIdle)
        #expect(system.quitRequests.isEmpty)
        clock.now.addTimeInterval(21 * 60)
        #expect(await r.prepare(settings: s) == .proceed)   // nach 30 Minuten ohne Ruhe: ohne Eingriff
        #expect(system.quitRequests.isEmpty)
        // Wird es ruhig, greift es ein.
        system.idle = 7_200
        _ = await r.prepare(settings: s)
        #expect(system.quitRequests == ["big"])
    }

    @Test func unloadsOtherModelsOnlyOnRequest() async {
        let system = FakeMemorySystem(), models = FakeModels()
        system.available = 6 * Self.gib
        system.apps = [app("big", 8)]
        models.sizes["qwen3.5:9b"] = 6 * Self.gib
        models.loadedModels = ["qwen3.5:4b": 4 * Self.gib, "meins:latest": 2 * Self.gib]
        let r = runner(system, models)
        _ = await r.prepare(settings: settings(allowed: [], unload: true))
        #expect(Set(models.unloaded) == ["qwen3.5:4b", "meins:latest"])
        #expect(system.quitRequests.isEmpty)                 // 12 GiB reichen, keine App nötig
        // Ohne die Option bleibt alles geladen.
        let system2 = FakeMemorySystem(), models2 = FakeModels()
        system2.available = 6 * Self.gib
        models2.sizes["qwen3.5:9b"] = 6 * Self.gib
        models2.loadedModels = ["qwen3.5:4b": 4 * Self.gib]
        _ = await runner(system2, models2).prepare(settings: settings(allowed: [], unload: false))
        #expect(models2.unloaded.isEmpty)
    }

    @Test func nightModelAlreadyLoadedNeedsNothing() async {
        let system = FakeMemorySystem(), models = FakeModels()
        system.available = 1 * Self.gib
        system.apps = [app("big", 8)]
        models.sizes["qwen3.5:9b"] = 6 * Self.gib
        models.loadedModels = ["qwen3.5:9b": 7 * Self.gib]
        _ = await runner(system, models).prepare(settings: settings(allowed: ["big"]))
        #expect(system.quitRequests.isEmpty)
    }

    @Test func restartCanBeDisabledAndRunningAppsAreNotLaunchedTwice() async {
        let system = FakeMemorySystem(), models = FakeModels()
        system.available = 4 * Self.gib
        system.apps = [app("big", 9)]
        models.sizes["qwen3.5:9b"] = 6 * Self.gib
        let r = runner(system, models)
        _ = await r.prepare(settings: settings(allowed: ["big"], restart: false))
        #expect(r.closed.map(\.id) == ["big"])
        await r.restore(settings: settings(allowed: ["big"], restart: false), reason: "Test")
        #expect(system.launched.isEmpty && r.closed.isEmpty)
        // Läuft die App schon wieder (vom Nutzer geöffnet), wird sie nicht doppelt gestartet.
        let r2 = runner(system, models)
        system.apps = [app("big", 9)]
        system.available = 4 * Self.gib
        _ = await r2.prepare(settings: settings(allowed: ["big"]))
        #expect(r2.closed.map(\.id) == ["big"])
        system.apps = [app("big", 9)]
        await r2.restore(settings: settings(allowed: ["big"]), reason: "Test")
        #expect(system.launched.isEmpty)
    }

    @Test func logIsWrittenAndTrimmed() {
        let store = makeStore()
        for i in 0..<450 { store.append("Zeile \(i)") }
        let lines = store.tail(1_000)
        #expect(lines.count == MemoryReliefStore.maxLogLines)
        #expect(lines.last == "Zeile 449")
    }
}
