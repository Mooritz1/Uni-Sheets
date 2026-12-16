import Foundation

/// Systemzugriff des Speicher-Freimachens (auf dem Mac: `MacMemorySystem`), in Tests ersetzbar.
@MainActor
protocol MemoryReliefSystem: AnyObject {
    var physicalBytes: Int64 { get }
    /// Verfügbarer Speicher: frei + zurückgegeben werden kann (inaktiv, spekulativ, löschbar).
    func availableBytes() -> Int64
    /// Sekunden seit der letzten Eingabe (Maus, Tastatur).
    func idleSeconds() -> Double
    func runningApps() -> [RunningApp]
    func isRunning(_ id: String) -> Bool
    /// Bittet die App höflich, sich zu beenden (wie ⌘Q). Erzwingt nie etwas. Liefert, ob die Bitte angenommen wurde.
    func requestQuit(_ id: String) -> Bool
    func launch(path: String) async -> Bool
}

/// Ollama-Seite: Größe des Nachtmodells, geladene Modelle, Entladen.
@MainActor
protocol MemoryReliefModels: AnyObject {
    /// Größe der Modelldatei in Bytes, nil = unbekannt.
    func sizeBytes(of model: String) async -> Int64?
    /// Geladene Modelle (Name → belegter Speicher).
    func loaded() async -> [String: Int64]
    func unload(_ model: String) async
}

/// Speicher des Zustands und des Protokolls (`<Datenordner>/MemoryRelief/state.json`, `Logs/Nachtlauf-Speicher.log`).
struct MemoryReliefStore: Sendable {
    let stateFile: URL
    let logFile: URL
    static let maxLogLines = 400

    init(paths: AppSupportPaths) {
        stateFile = paths.base.appending(path: "MemoryRelief/state.json")
        logFile = paths.base.appending(path: "Logs/Nachtlauf-Speicher.log")
    }

    func loadClosed() -> [ClosedApp] {
        guard let data = try? Data(contentsOf: stateFile) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(State.self, from: data))?.closed ?? []
    }

    func saveClosed(_ closed: [ClosedApp]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(State(closed: closed)) else { return }
        try? FileManager.default.createDirectory(at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: stateFile, options: .atomic)
    }

    func append(_ line: String) {
        try? FileManager.default.createDirectory(at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        var lines = tail(Self.maxLogLines - 1)
        lines.append(line)
        try? (lines.joined(separator: "\n") + "\n").write(to: logFile, atomically: true, encoding: .utf8)
    }

    func tail(_ count: Int) -> [String] {
        guard let text = try? String(contentsOf: logFile, encoding: .utf8) else { return [] }
        return Array(text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init).suffix(count))
    }

    private struct State: Codable { var closed: [ClosedApp] }
}

/// Führt das Speicher-Freimachen für den Nachtlauf aus und stellt danach den Normalzustand wieder her.
/// Alle Schritte stehen im Protokoll (`MemoryReliefStore.append`).
@MainActor
@Observable
final class MemoryReliefRunner {
    enum Outcome: Equatable, Sendable {
        /// Der Nachtlauf kann starten (egal ob etwas beendet wurde).
        case proceed
        /// Der Nutzer ist gerade aktiv; später erneut versuchen.
        case waitForIdle
    }

    @ObservationIgnored private let system: MemoryReliefSystem
    @ObservationIgnored private let models: MemoryReliefModels
    @ObservationIgnored private let store: MemoryReliefStore
    @ObservationIgnored private let pause: @Sendable (TimeInterval) async -> Void
    @ObservationIgnored private let clock: @Sendable () -> Date
    /// Seit wann auf Ruhe gewartet wird (für `maxWaitForIdle`).
    @ObservationIgnored private var waitingSince: Date?
    /// Apps, die dieser Durchlauf beendet hat und die noch nicht wieder gestartet wurden.
    private(set) var closed: [ClosedApp]
    /// Letzte Protokollzeilen für die Einstellungen.
    private(set) var recentLog: [String]

    init(system: MemoryReliefSystem, models: MemoryReliefModels, store: MemoryReliefStore,
         pause: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) },
         clock: @escaping @Sendable () -> Date = { Date() }) {
        self.system = system
        self.models = models
        self.store = store
        self.pause = pause
        self.clock = clock
        closed = store.loadClosed()
        recentLog = store.tail(12)
    }

    private func log(_ message: String) {
        let line = "\(MemoryRelief.timestamp(clock())) \(message)"
        store.append(line)
        recentLog = store.tail(12)
    }

    /// Vor dem Nachtlauf: prüft den Speicher und beendet bei Bedarf erlaubte Apps. Ruft man erneut auf, nachdem `.waitForIdle` kam, prüft es erneut.
    func prepare(settings: LocalAISettings) async -> Outcome {
        let relief = settings.schedule.freeMemory
        guard relief.enabled else { return .proceed }
        guard settings.provider == .ollama else {
            log("Speicher freimachen übersprungen: gilt nur mit Ollama.")
            return .proceed
        }
        let night = settings.model(for: .night)
        guard !night.isEmpty else { log("Speicher freimachen übersprungen: kein Nachtmodell gewählt."); return .proceed }
        guard let size = await models.sizeBytes(of: night), size > 0 else {
            log("Speicher freimachen übersprungen: Größe von „\(night)“ unbekannt, nichts beendet.")
            return .proceed
        }
        let loaded = await models.loaded()
        if loaded.keys.contains(where: { Self.sameModel($0, night) }) {
            log("„\(night)“ ist schon geladen, nichts zu tun.")
            return .proceed
        }
        let needed = MemoryRelief.neededBytes(modelBytes: size)
        let available = system.availableBytes()
        let others = loaded.filter { !Self.sameModel($0.key, night) }
        let unloadable = relief.unloadOtherModels ? others.values.reduce(Int64(0), +) : 0
        let candidates = MemoryRelief.candidates(running: system.runningApps(), settings: relief)
        let decision = MemoryRelief.decide(needed: needed, available: available, unloadable: unloadable, physical: system.physicalBytes, candidates: candidates)
        switch decision {
        case .enough:
            log("Speicher reicht: \(MemoryRelief.gb(available)) verfügbar, für „\(night)“ nötig etwa \(MemoryRelief.gb(needed)). Nichts beendet.")
            return .proceed
        case .tooBig:
            log("„\(night)“ braucht etwa \(MemoryRelief.gb(needed)) und passt auf diesem Mac auch bei leerem Speicher nicht (\(MemoryRelief.gb(system.physicalBytes)) gesamt). Nichts beendet; ein kleineres Nachtmodell wählen.")
            return .proceed
        case .insufficient(let reachable):
            log("Selbst mit allen erlaubten Apps wären nur etwa \(MemoryRelief.gb(reachable)) frei, nötig \(MemoryRelief.gb(needed)). Nichts beendet.")
            return .proceed
        case .free(let order):
            // Eingriff nur, wenn der Nutzer nichts bedient.
            if system.idleSeconds() < MemoryRelief.idleSecondsRequired {
                let since = waitingSince ?? clock()
                if waitingSince == nil { waitingSince = since; log("Speicher knapp (\(MemoryRelief.gb(available)) verfügbar, nötig \(MemoryRelief.gb(needed))), aber du bist aktiv. Warte auf Ruhe.") }
                if clock().timeIntervalSince(since) < MemoryRelief.maxWaitForIdle { return .waitForIdle }
                waitingSince = nil
                log("Nach \(Int(MemoryRelief.maxWaitForIdle / 60)) Minuten immer noch aktiv: nichts beendet, der Nachtlauf startet trotzdem.")
                return .proceed
            }
            waitingSince = nil
            log("Speicher knapp: \(MemoryRelief.gb(available)) verfügbar, für „\(night)“ nötig etwa \(MemoryRelief.gb(needed)).")
            await free(needed: needed, order: order, others: others, relief: relief)
            return .proceed
        }
    }

    private func free(needed: Int64, order: [RunningApp], others: [String: Int64], relief: MemoryReliefSettings) async {
        if relief.unloadOtherModels, !others.isEmpty {
            for (name, bytes) in others.sorted(by: { $0.key < $1.key }) {
                await models.unload(name)
                log("Ollama-Modell „\(name)“ entladen (etwa \(MemoryRelief.gb(bytes))).")
            }
            await pause(3)
        }
        var available = system.availableBytes()
        if available >= needed {
            log("Nach dem Entladen reicht der Speicher (\(MemoryRelief.gb(available)) verfügbar). Keine App beendet.")
            return
        }
        for app in order {
            guard system.isRunning(app.id) else { continue }
            guard system.requestQuit(app.id) else {
                log("„\(app.name)“ hat die Bitte zum Beenden nicht angenommen, übersprungen.")
                continue
            }
            log("„\(app.name)“ (etwa \(MemoryRelief.gb(app.memoryBytes))) gebeten, sich zu beenden.")
            var waited: TimeInterval = 0
            while system.isRunning(app.id), waited < MemoryRelief.quitTimeout {
                await pause(1)
                waited += 1
            }
            if system.isRunning(app.id) {
                log("„\(app.name)“ ist noch offen und fragt vermutlich wegen ungespeicherter Änderungen nach. Übersprungen, nichts erzwungen.")
                continue
            }
            closed.append(ClosedApp(id: app.id, name: app.name, launchPath: app.launchPath, closedAt: clock()))
            store.saveClosed(closed)
            log("„\(app.name)“ sauber beendet.")
            await pause(2)
            available = system.availableBytes()
            if available >= needed { break }
        }
        let verdict = available >= needed ? "reicht jetzt" : "reicht trotzdem nicht ganz"
        log("Verfügbar jetzt \(MemoryRelief.gb(available)), nötig \(MemoryRelief.gb(needed)): Speicher \(verdict). Der Nachtlauf startet.")
    }

    /// Nach dem Nachtlauf: beendete Apps wieder starten (falls erlaubt) und den Zustand zurücksetzen.
    func restore(settings: LocalAISettings, reason: String) async {
        waitingSince = nil
        guard !closed.isEmpty else { return }
        let relief = settings.schedule.freeMemory
        let pending = closed
        closed = []
        store.saveClosed([])
        guard relief.restartAfter else {
            log("\(reason): \(pending.count) beendete App(s) bleiben zu (Neustart ist aus): \(pending.map(\.name).joined(separator: ", ")).")
            return
        }
        log("\(reason): starte \(pending.count) beendete App(s) wieder.")
        for app in pending {
            if system.isRunning(app.id) { log("„\(app.name)“ läuft schon wieder, nichts zu tun."); continue }
            guard let path = app.launchPath else { log("„\(app.name)“ kann nicht automatisch gestartet werden (kein Pfad)."); continue }
            let ok = await system.launch(path: path)
            log(ok ? "„\(app.name)“ gestartet." : "„\(app.name)“ ließ sich nicht starten.")
        }
    }

    /// Nach einem Neustart der App: beendete Apps zurückholen, wenn kein Zeitraum mehr läuft.
    func restoreLeftovers(settings: LocalAISettings) async {
        await restore(settings: settings, reason: "Nach Neustart von Uni-Sheets")
    }

    /// Ollama nennt Modelle mit und ohne „:latest“.
    static func sameModel(_ a: String, _ b: String) -> Bool {
        func norm(_ s: String) -> String { let t = s.lowercased(); return t.hasSuffix(":latest") ? String(t.dropLast(7)) : t }
        return norm(a) == norm(b)
    }
}
