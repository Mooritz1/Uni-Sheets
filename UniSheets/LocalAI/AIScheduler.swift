import Foundation
import IOKit.pwr_mgt

/// Startet und beendet den geplanten KI-Durchlauf (siehe `AISchedule`) und hält den Mac währenddessen wach.
/// Prüft alle 30 Sekunden; ist die App beim Beginn des Zeitraums geschlossen, startet der Durchlauf beim nächsten Öffnen.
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
    /// Aufeinanderfolgende Prüfungen, bei denen nichts mehr auszuwerten war (Apps zurückholen, sobald alles fertig ist).
    private var idleTicks = 0

    init(model: AppModel) {
        self.model = model
        relief = MemoryReliefRunner(system: MacMemorySystem(),
                                    models: OllamaMemoryModels(settings: { [weak model] in model?.settings.localAI ?? LocalAISettings() }),
                                    store: MemoryReliefStore(paths: model.paths))
    }

    func start() {
        guard timer == nil else { return }
        // Wurde die App im Nachtlauf beendet, sind eventuell Apps noch zu: außerhalb des Zeitraums zurückholen.
        if let model, !relief.closed.isEmpty, !model.settings.localAI.schedule.isActive(at: Date()) {
            Task { await relief.restoreLeftovers(settings: model.settings.localAI) }
        }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func tick(now: Date = Date()) {
        guard let model else { return }
        let schedule = model.settings.localAI.schedule
        let analysis = model.analysis
        let windowStart = schedule.windowStart(containing: now)
        if let windowStart, activeWindow != windowStart {
            activeWindow = windowStart
            runStarted = false
            idleTicks = 0
            analysis.scheduledRunUntil = schedule.windowEnd(containing: now)
            redoThisRun = schedule.redoAllNext
            if schedule.redoAllNext { model.settings.localAI.schedule.redoAllNext = false }
        } else if windowStart == nil, activeWindow != nil {
            activeWindow = nil
            runStarted = false
            analysis.scheduledRunUntil = nil
            analysis.manualRunOutsideWindow = false
            if schedule.enabled && schedule.onlyInWindow { analysis.stopRefinement() }
            Task { await relief.restore(settings: model.settings.localAI, reason: "Zeitraum beendet") }
        }
        if windowStart != nil, !runStarted { startRun(settings: model.settings.localAI) }
        // Alles ausgewertet: beendete Apps schon vor dem Ende des Zeitraums zurückholen.
        if windowStart != nil, runStarted, !relief.closed.isEmpty {
            idleTicks = analysis.aiProgress.running ? 0 : idleTicks + 1
            if idleTicks >= 2 {
                idleTicks = 0
                Task { await relief.restore(settings: model.settings.localAI, reason: "Alles ausgewertet") }
            }
        }
        setAwake(windowStart != nil && schedule.keepAwake && analysis.aiProgress.running)
    }

    /// Beginn des Durchlaufs: erst (falls gewünscht) Speicher freimachen, dann auswerten.
    private func startRun(settings: LocalAISettings) {
        guard let model, !preparing else { return }
        guard settings.schedule.freeMemory.enabled else { begin(); return }
        preparing = true
        Task {
            let outcome = await relief.prepare(settings: model.settings.localAI)
            preparing = false
            guard activeWindow != nil, !runStarted else { return }
            if outcome == .proceed { begin() }
        }
    }

    private func begin() {
        guard let model else { return }
        runStarted = true
        if redoThisRun {
            redoThisRun = false
            Task { await model.analysis.redoRefinement(nil) }
        } else {
            model.analysis.scheduleAllRefinements()
        }
    }

    /// Verhindert den Ruhezustand bei Untätigkeit (Bildschirm darf aus). Zugeklappt ohne externen Bildschirm schläft ein MacBook trotzdem.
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
