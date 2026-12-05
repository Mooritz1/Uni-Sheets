import Foundation
import Testing
@testable import UniSheets

@MainActor
final class SilentPlayer: TimerSoundPlaying {
    var played: [String] = []
    func play(soundNamed name: String) { played.append(name) }
}

@MainActor
final class FakeClock {
    var now = Date(timeIntervalSince1970: 1_000_000)
    func advance(_ seconds: TimeInterval) { now += seconds }
}

@MainActor
@Suite("LearningTimer")
struct LearningTimerTests {
    private func makeTimer(_ settings: TimerSettings = TimerSettings(focusMinutes: 25, pauseMinutes: 5))
        -> (LearningTimer, FakeClock, SilentPlayer) {
        let clock = FakeClock(), player = SilentPlayer()
        let timer = LearningTimer(settings: settings, soundPlayer: player, now: { clock.now })
        return (timer, clock, player)
    }

    @Test func countsDownAndPauses() {
        let (timer, clock, _) = makeTimer()
        timer.start()
        clock.advance(60)
        timer.tick()
        #expect(timer.formattedRemaining == "24:00")
        timer.pause()
        clock.advance(600)
        timer.tick()
        #expect(timer.formattedRemaining == "24:00")
        timer.resume()
        clock.advance(30)
        timer.tick()
        #expect(timer.formattedRemaining == "23:30")
    }

    @Test func phaseEndSignalsAndAdvances() {
        var settings = TimerSettings(focusMinutes: 25, pauseMinutes: 5)
        settings.signal = .audiovisual
        let (timer, clock, player) = makeTimer(settings)
        timer.start()
        clock.advance(25 * 60)
        timer.tick()
        #expect(timer.phase == .shortPause)
        #expect(timer.completedFocusSessions == 1)
        #expect(player.played == ["Glass"])
        #expect(timer.lastSignal?.finishedPhase == .focus)
        #expect(timer.lastSignal?.showsVisual == true)
        #expect(timer.status == .running)
        timer.reset()
    }

    @Test func visualOnlyIsSilentAndManualAdvanceWaits() {
        var settings = TimerSettings(focusMinutes: 1, pauseMinutes: 1)
        settings.signal = .visual
        settings.autoStartNextPhase = false
        let (timer, clock, player) = makeTimer(settings)
        timer.start()
        clock.advance(61)
        timer.tick()
        #expect(player.played.isEmpty)
        #expect(timer.status == .idle)
        #expect(timer.phase == .shortPause)
    }

    @Test func longPauseAfterConfiguredSessions() {
        var settings = TimerSettings(focusMinutes: 1, pauseMinutes: 1)
        settings.longPauseEvery = 2
        settings.longPauseMinutes = 20
        let (timer, clock, _) = makeTimer(settings)
        timer.start()
        for _ in 0..<3 { clock.advance(61); timer.tick() } // Fokus → Pause → Fokus → lange Pause
        #expect(timer.phase == .longPause)
        timer.reset()
    }

    @Test func skipDoesNotCountFocus() {
        let (timer, _, player) = makeTimer()
        timer.skip()
        #expect(timer.phase == .shortPause)
        #expect(timer.completedFocusSessions == 0)
        #expect(player.played.isEmpty)
    }
}

@Suite("AppSettings")
struct AppSettingsTests {
    @Test func decodesOlderFilesWithDefaults() throws {
        let json = #"{"appearance":"dark","glowIntensity":0.2}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.appearance == .dark)
        #expect(settings.glowIntensity == 0.2)
        #expect(settings.timer == TimerSettings())
        #expect(settings.startScreen == .canvas)
    }
}
