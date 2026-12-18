import Foundation
import IOKit.pwr_mgt

/// Startet und beendet den geplanten KI-Durchlauf (siehe `AISchedule`) und hält den Mac währenddessen wach.
/// Prüft alle 30 Sekunden; ist die App beim Beginn des Zeitraums geschlossen, startet der Durchlauf beim nächsten Öffnen
/// (oder pünktlich, wenn das Wecken eingerichtet ist, siehe `NightWake`).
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
    /// Im laufenden Zeitraum einmalig „alles neu auswerten“.
    private var redoThisRun = false
    private var preparing = false
    /// Aufeinanderfolgende Prüfungen, bei denen nichts mehr auszuwerten war (dann ist der Durchlauf fertig).
    private var idleTicks = 0
    /// Protokoll, Modellprüfung und Signale des Nachtlaufs.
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
        guard timer == nil else { return }
        // Maßgeblich ist, was auf dem Mac eingerichtet ist (z. B. nach zurückgesetzten Einstellungen).
        if let model, NightWakeInstaller().isInstalled, !model.settings.localAI.schedule.wake.enabled { model.settings.localAI.schedule.wake.enabled = true }
        // Wurde die App im Nachtlauf beendet, sind eventuell Apps noch zu: außerhalb des Zeitraums zurückholen.
        if let model, !relief.closed.isEmpty, !model.settings.localAI.schedule.isActive(at: Date()) {
            Task { await relief.restoreLeftovers(settings: model.settings.localAI) }
        }
        if NightRun.isLaunch, model?.settings.localAI.schedule.isActive(at: Date()) != true { nightRun.missed() }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func tick(now: Date = Date()) {
        guard let model else { return }
        // Der Test-Host ist eine laufende App: Dort nie einen Nachtlauf beginnen.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        let schedule = model.settings.localAI.schedule
        let analysis = model.analysis
        let windowStart = schedule.windowStart(containing: now)
        if let windowStart, activeWindow != windowStart {
            activeWindow = windowStart
            runStarted = false
            idleTicks = 0
            finished = false
            retries = 0
            analysis.nightModelOverride = nil
            analysis.runStats = (0, 0)
            analysis.scheduledRunUntil = schedule.windowEnd(containing: now)
            nightRun.windowBegan()
            redoThisRun = schedule.redoAllNext
            if schedule.redoAllNext { model.settings.localAI.schedule.redoAllNext = false }
        } else if windowStart == nil, activeWindow != nil {
            activeWindow = nil
            runStarted = false
            analysis.scheduledRunUntil = nil
            analysis.nightModelOverride = nil
            analysis.manualRunOutsideWindow = false
            if schedule.enabled && schedule.onlyInWindow { analysis.stopRefinement() }
            finish("Zeitraum beendet")
        }
        if windowStart != nil, !runStarted, !finished { startRun(settings: model.settings.localAI) }
        // Nichts mehr zu tun: Durchlauf schon vor dem Ende des Zeitraums abschließen (Apps zurückholen, Mac darf schlafen).
        if windowStart != nil, runStarted, !finished {
            idleTicks = analysis.isBusy ? 0 : idleTicks + 1
            if idleTicks >= 2 {
                idleTicks = 0
                if let error = analysis.aiLastError, retries < Self.maxRetries {
                    retries += 1
                    runStarted = false
                    nightRun.log.append("Angehalten: \(error) Neuer Versuch (\(retries) von \(Self.maxRetries)).")
                } else {
                    finish(analysis.aiLastError == nil ? "Alles ausgewertet" : "Nach Fehler beendet")
                }
            }
        }
        // Mit Wecken nie im Akkubetrieb wach halten: Der Mac könnte zugeklappt in der Tasche stecken.
        setAwake(windowStart != nil && schedule.keepAwake && analysis.aiProgress.running && (!schedule.wake.enabled || NightRun.onACPower))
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
            let ai = model.settings.localAI
            let chosen = await nightRun.prepareModel(ai)
            guard activeWindow != nil, !runStarted, !finished else { return }
            guard let chosen else {
                // Nichts verwerfen, wenn gar kein Modell lädt: „alles neu“ bleibt für den nächsten Durchlauf vorgemerkt.
                if redoThisRun { model.settings.localAI.schedule.redoAllNext = true }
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
        idleTicks = 0
        if redoThisRun {
            redoThisRun = false
            Task { await model.analysis.redoRefinement(nil) }
        } else {
            model.analysis.scheduleAllRefinements()
        }
    }

    /// Verhindert den Ruhezustand bei Untätigkeit (Bildschirm darf aus). Zugeklappt ohne externen Bildschirm schläft ein MacBook
    /// trotzdem, außer das Wecken ist eingerichtet (`NightWake`).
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
