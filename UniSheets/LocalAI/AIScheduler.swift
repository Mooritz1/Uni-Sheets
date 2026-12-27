import Foundation
import IOKit.pwr_mgt

/// Startet und beendet den geplanten KI-Durchlauf (siehe `AISchedule`) und hält den Mac währenddessen wach.
/// Prüft alle 30 Sekunden und bei jeder Änderung der Stromquelle. Ohne offenes Fenster oder Netzteil wartet der Durchlauf
/// und startet, sobald beides passt und der Zeitraum noch läuft (siehe `AIPower`).
@MainActor
final class AIScheduler {
    private weak var model: AppModel?
    private var timer: Timer?
    /// Beginn des gerade laufenden Zeitraums (verhindert doppelten Start).
    private var activeWindow: Date?
    private var assertion: IOPMAssertionID = 0
    private var holdsAssertion = false
    /// Speicher freimachen vor und Apps zurückholen nach dem Nachtlauf (nur mit eingeschalteter Option aktiv).
    let relief: MemoryReliefRunner
    /// Der Durchlauf des laufenden Zeitraums wurde gestartet (nach dem Speicher-Freimachen).
    private var runStarted = false
    private var preparing = false
    /// Seit wann nichts mehr auszuwerten ist (nach `idleSeconds` ist der Durchlauf fertig).
    private var idleSince: Date?
    static let idleSeconds: TimeInterval = 25
    /// Grund, aus dem der laufende Nachtlauf gerade wartet.
    private var waitingFor: AIPower.Block?
    /// Prüfung des Nachtmodells (lädt es in den Speicher), abbrechbar.
    private var probe: Task<String?, Never>?
    /// Protokoll und Modellprüfung des Nachtlaufs.
    let nightRun: NightRun
    private var finished = false
    /// Neue Anläufe nach einem Fehler, der den Lauf angehalten hat (Ollama abgestürzt, Speicher inzwischen knapp).
    private var retries = 0
    static let maxRetries = 2

    init(model: AppModel) {
        self.model = model
        nightRun = NightRun(paths: model.paths)
        relief = MemoryReliefRunner(system: MacMemorySystem(),
                                    models: OllamaMemoryModels(settings: { [weak model] in model?.settings.localAI ?? LocalAISettings() }),
                                    store: MemoryReliefStore(paths: model.paths))
    }

    func start() {
        guard timer == nil, let model else { return }
        // Wurde die App im Nachtlauf beendet, sind eventuell Apps noch zu: außerhalb des Zeitraums zurückholen.
        if !relief.closed.isEmpty, !model.settings.localAI.schedule.isActive(at: Date()) {
            Task { await relief.restoreLeftovers(settings: model.settings.localAI) }
        }
        tick()
        // Prüft auch Netzteil und Akku, falls macOS eine Änderung nicht gemeldet hat; `tick` folgt über `AIPowerGuard.onChange`.
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak model] _ in
            Task { @MainActor in model?.aiPower.refresh() }
        }
    }

    /// Läuft gerade ein Zeitraum, in dem der Nachtlauf selbst auswertet (oder auf das Netzteil wartet)?
    var isInWindow: Bool { activeWindow != nil && !finished }

    func tick(now: Date = Date()) {
        // Der Test-Host ist eine laufende App: Dort nie einen Nachtlauf beginnen.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        advance(now: now)
    }

    /// Ein Zeitschritt des Planers (von Tests direkt aufgerufen).
    func advance(now: Date) {
        guard let model else { return }
        let schedule = model.settings.localAI.schedule
        let analysis = model.analysis
        let windowStart = schedule.windowStart(containing: now)
        if let windowStart, activeWindow != windowStart {
            activeWindow = windowStart
            runStarted = false
            idleSince = nil
            finished = false
            retries = 0
            waitingFor = nil
            analysis.nightModelOverride = nil
            analysis.runStats = (0, 0)
            nightRun.log.append("\(NightRunLog.beginMarker), Netzbetrieb: \(model.aiPower.state.onAC == true ? "ja" : "nein")")
        } else if windowStart == nil, activeWindow != nil {
            activeWindow = nil
            runStarted = false
            analysis.scheduledRunUntil = nil
            analysis.nightModelOverride = nil
            analysis.manualRunOutsideWindow = false
            if schedule.enabled && schedule.onlyInWindow { analysis.stopRefinement() }
            finish("Zeitraum beendet")
        }
        if windowStart != nil, !finished { updatePower(until: schedule.windowEnd(containing: now)) }
        if windowStart != nil, !runStarted, !finished, waitingFor == nil { startRun(settings: model.settings.localAI) }
        // Nichts mehr zu tun: Durchlauf schon vor dem Ende des Zeitraums abschließen (Apps zurückholen, Mac darf schlafen).
        if windowStart != nil, runStarted, !finished {
            if analysis.isBusy { idleSince = nil } else if idleSince == nil { idleSince = now }
            if let since = idleSince, now.timeIntervalSince(since) >= Self.idleSeconds {
                idleSince = nil
                if let error = analysis.aiLastError, retries < Self.maxRetries {
                    retries += 1
                    runStarted = false
                    nightRun.log.append("Angehalten: \(error) Neuer Versuch (\(retries) von \(Self.maxRetries)).")
                } else {
                    finish(analysis.aiLastError == nil ? "Alles ausgewertet" : "Nach Fehler beendet")
                }
            }
        }
        // Nur am Netzteil wach halten, nie mit Akku-Override.
        setAwake(windowStart != nil && schedule.keepAwake && analysis.aiProgress.running && model.aiPower.block() == nil)
    }

    /// Nachtlauf nur am Netzteil und bei offenem Fenster (ein Override gilt hier nie): sonst warten, danach weitermachen.
    private func updatePower(until end: Date?) {
        guard let model else { return }
        let block = model.aiPower.block()
        if block != waitingFor {
            nightRun.log.append(block.map { "Pausiert: \(AIPower.reason($0, percent: model.aiPower.state.percent))" }
                ?? "Netzteil angeschlossen und Fenster offen, es geht weiter.")
            waitingFor = block
        }
        model.analysis.scheduledRunUntil = block == nil ? end : nil
        guard block != nil else { return }
        probe?.cancel()
        runStarted = false
        idleSince = nil
        // Zum Speicher-Freimachen beendete Apps nicht bis zum Morgen geschlossen lassen.
        if !preparing, !relief.closed.isEmpty { Task { await relief.restore(settings: model.settings.localAI, reason: "Nachtlauf pausiert") } }
    }

    /// Durchlauf einmal je Zeitraum abschließen.
    private func finish(_ reason: String) {
        guard let model, !finished else { return }
        finished = true
        let stats = model.analysis.runStats, error = model.analysis.aiLastError
        Task {
            await relief.restore(settings: model.settings.localAI, reason: reason)
            nightRun.finished(reason: reason, refined: stats.refined, failed: stats.failed, error: error)
        }
    }

    /// Beginn des Durchlaufs: erst (falls gewünscht) Speicher freimachen, dann prüfen, ob das Nachtmodell lädt, dann auswerten.
    private func startRun(settings: LocalAISettings) {
        guard let model, !preparing else { return }
        preparing = true
        Task {
            defer { preparing = false }
            if settings.schedule.freeMemory.enabled {
                guard await relief.prepare(settings: model.settings.localAI) == .proceed, activeWindow != nil else { return }
            }
            // Beim Freimachen und beim Laden des Modells vergeht Zeit: Hängt der Mac noch am Netzteil?
            guard model.aiPower.block() == nil else { return }
            let ai = model.settings.localAI
            let task = Task { await nightRun.prepareModel(ai) }
            probe = task
            let chosen = await task.value
            probe = nil
            guard activeWindow != nil, !runStarted, !finished else { return }
            if task.isCancelled || model.aiPower.block() != nil {
                if ai.provider.usesServer { await LocalAIClient(settings: ai).unload(chosen ?? ai.model(for: .night)) }
                return
            }
            guard let chosen else {
                finish("Kein Modell verfügbar")
                return
            }
            model.analysis.nightModelOverride = chosen.isEmpty || LocalAISetup.sameModel(chosen, ai.model(for: .night)) ? nil : chosen
            begin()
        }
    }

    private func begin() {
        guard let model else { return }
        runStarted = true
        idleSince = nil
        if model.settings.localAI.schedule.redoAllNext {
            // Den Wunsch erst verbrauchen, wenn der Lauf wirklich beginnt (nicht, solange er auf das Netzteil wartet).
            model.settings.localAI.schedule.redoAllNext = false
            Task { await model.analysis.redoRefinement(nil) }
        } else {
            model.analysis.scheduleAllRefinements()
        }
    }

    /// Verhindert den Ruhezustand bei Untätigkeit (Bildschirm darf aus). Zugeklappt ohne externen Bildschirm schläft ein MacBook
    /// trotzdem.
    private func setAwake(_ on: Bool) {
        if on, !holdsAssertion {
            holdsAssertion = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                                         IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                         "Uni-Sheets: geplanter KI-Durchlauf" as CFString, &assertion) == kIOReturnSuccess
        } else if !on, holdsAssertion {
            IOPMAssertionRelease(assertion)
            holdsAssertion = false
        }
    }
}
