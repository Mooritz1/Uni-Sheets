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

    init(model: AppModel) { self.model = model }

    func start() {
        guard timer == nil else { return }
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
            analysis.scheduledRunUntil = schedule.windowEnd(containing: now)
            if schedule.redoAllNext {
                model.settings.localAI.schedule.redoAllNext = false
                Task { await analysis.redoRefinement(nil) }
            } else {
                analysis.scheduleAllRefinements()
            }
        } else if windowStart == nil, activeWindow != nil {
            activeWindow = nil
            analysis.scheduledRunUntil = nil
            analysis.manualRunOutsideWindow = false
            if schedule.enabled && schedule.onlyInWindow { analysis.stopRefinement() }
        }
        setAwake(windowStart != nil && schedule.keepAwake && analysis.aiProgress.running)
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
