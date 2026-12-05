import AppKit
import Foundation
import Observation

/// Gibt das akustische Signal aus. Protokoll, damit Tests stumm laufen.
@MainActor
protocol TimerSoundPlaying {
    func play(soundNamed name: String)
}

@MainActor
struct SystemSoundPlayer: TimerSoundPlaying {
    func play(soundNamed name: String) {
        if let sound = NSSound(named: NSSound.Name(name)) {
            sound.stop()
            sound.play()
        } else {
            NSSound.beep()
        }
    }
}

/// Lern-/Pausen-Timer. Die Restzeit wird aus einem Ziel-Zeitpunkt berechnet,
/// dadurch driftet der Timer nicht – auch nicht, wenn die App im Hintergrund ist.
@MainActor
@Observable
final class LearningTimer {
    enum Phase: String, Sendable, Equatable {
        case focus, shortPause, longPause

        var label: String {
            switch self {
            case .focus: "Lernen"
            case .shortPause: "Pause"
            case .longPause: "Lange Pause"
            }
        }
        var isPause: Bool { self != .focus }
    }

    enum Status: Sendable, Equatable { case idle, running, paused }

    /// Ein abgelaufenes Intervall, für das ein Signal ausgegeben wurde.
    struct SignalEvent: Equatable, Sendable {
        var finishedPhase: Phase
        var nextPhase: Phase
        var showsVisual: Bool
        var sequence: Int
    }

    private(set) var phase: Phase = .focus
    private(set) var status: Status = .idle
    private(set) var remaining: TimeInterval
    private(set) var completedFocusSessions = 0
    /// Ändert sich bei jedem Phasenende – die UI reagiert darauf (z. B. sanftes Aufleuchten der Timer-Pill).
    private(set) var lastSignal: SignalEvent?

    private(set) var settings: TimerSettings
    @ObservationIgnored private var endDate: Date?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var signalSequence = 0
    private let now: () -> Date
    private let soundPlayer: any TimerSoundPlaying

    init(settings: TimerSettings,
         soundPlayer: any TimerSoundPlaying = SystemSoundPlayer(),
         now: @escaping () -> Date = Date.init) {
        self.settings = settings
        self.soundPlayer = soundPlayer
        self.now = now
        self.remaining = Self.duration(of: .focus, in: settings)
    }

    // MARK: Abgeleitete Werte

    var currentPhaseDuration: TimeInterval { Self.duration(of: phase, in: settings) }

    /// Fortschritt 0…1 der aktuellen Phase.
    var progress: Double {
        let total = currentPhaseDuration
        guard total > 0 else { return 0 }
        return min(1, max(0, 1 - remaining / total))
    }

    /// „24:59“ bzw. „1:05:00“ ab einer Stunde.
    var formattedRemaining: String {
        let seconds = Int(remaining.rounded(.up))
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    static func duration(of phase: Phase, in settings: TimerSettings) -> TimeInterval {
        let minutes = switch phase {
        case .focus: settings.focusMinutes
        case .shortPause: settings.pauseMinutes
        case .longPause: settings.longPauseMinutes
        }
        return TimeInterval(max(1, minutes) * 60)
    }

    // MARK: Steuerung

    func start() {
        switch status {
        case .running: return
        case .paused: resume()
        case .idle:
            remaining = currentPhaseDuration
            run()
        }
    }

    func pause() {
        guard status == .running else { return }
        refreshRemaining()
        endDate = nil
        status = .paused
        stopTicking()
    }

    func resume() {
        guard status == .paused else { return }
        run()
    }

    func toggle() {
        status == .running ? pause() : start()
    }

    /// Springt zur nächsten Phase, ohne Signal und ohne die Lerneinheit zu zählen.
    func skip() {
        let wasRunning = status == .running
        advance(countingFocus: false)
        if wasRunning { run() } else { status = .idle; stopTicking() }
    }

    /// Setzt auf eine frische Lernphase zurück.
    func reset() {
        stopTicking()
        endDate = nil
        phase = .focus
        status = .idle
        completedFocusSessions = 0
        remaining = currentPhaseDuration
    }

    /// Übernimmt neue Einstellungen. Ein laufender Timer behält seine Restzeit,
    /// ein ruhender Timer übernimmt die neue Dauer sofort.
    func apply(_ newSettings: TimerSettings) {
        guard newSettings != settings else { return }
        settings = newSettings
        if status == .idle { remaining = currentPhaseDuration }
    }

    /// Wird vom Tick-Loop aufgerufen; öffentlich für Tests mit injizierter Uhr.
    func tick() {
        guard status == .running else { return }
        refreshRemaining()
        if remaining <= 0 { finishPhase() }
    }

    // MARK: Intern

    private func run() {
        endDate = now().addingTimeInterval(remaining)
        status = .running
        startTicking()
    }

    private func refreshRemaining() {
        guard let endDate else { return }
        remaining = max(0, endDate.timeIntervalSince(now()))
    }

    private func finishPhase() {
        let finished = phase
        advance(countingFocus: true)
        signalSequence += 1
        lastSignal = SignalEvent(finishedPhase: finished, nextPhase: phase,
                                 showsVisual: settings.signal.showsVisual, sequence: signalSequence)
        if settings.signal.playsSound { soundPlayer.play(soundNamed: settings.soundName) }
        if settings.autoStartNextPhase {
            run()
        } else {
            status = .idle
            endDate = nil
            stopTicking()
        }
    }

    private func advance(countingFocus: Bool) {
        switch phase {
        case .focus:
            if countingFocus { completedFocusSessions += 1 }
            let every = settings.longPauseEvery
            let sessions = max(completedFocusSessions, 1)
            phase = (every > 0 && countingFocus && sessions % every == 0) ? .longPause : .shortPause
        case .shortPause, .longPause:
            phase = .focus
        }
        remaining = currentPhaseDuration
    }

    private func startTicking() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                self.tick()
            }
        }
    }

    private func stopTicking() {
        tickTask?.cancel()
        tickTask = nil
    }
}
