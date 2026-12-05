import SwiftUI

/// „Timer Optionen“: Lern-/Pausenzeit, Signalart und Steuerung.
struct TimerOptionsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let timer = model.timer
        VStack(spacing: Theme.Spacing.xl) {
            VStack(spacing: Theme.Spacing.s) {
                Text(timer.phase.label)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(timer.formattedRemaining)
                    .font(.system(size: 72, weight: .light).monospacedDigit())
                    .contentTransition(.numericText(countsDown: true))
                    .ambientGlow()
                HStack(spacing: Theme.Spacing.m) {
                    controlButton(timer.status == .running ? "pause.fill" : "play.fill",
                                  help: timer.status == .running ? "Pausieren" : "Starten") { timer.toggle() }
                    controlButton("forward.end.fill", help: "Phase überspringen") { timer.skip() }
                    controlButton("arrow.counterclockwise", help: "Zurücksetzen") { timer.reset() }
                }
                Text("Abgeschlossene Lerneinheiten: \(timer.completedFocusSessions)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            Form {
                Section("Zeiten") {
                    Stepper("Lernzeit: \(model.settings.timer.focusMinutes) min",
                            value: $model.settings.timer.focusMinutes, in: 1...240, step: 5)
                    Stepper("Pause: \(model.settings.timer.pauseMinutes) min",
                            value: $model.settings.timer.pauseMinutes, in: 1...60)
                    Stepper(model.settings.timer.longPauseEvery == 0
                            ? "Lange Pause: aus"
                            : "Lange Pause nach \(model.settings.timer.longPauseEvery) Einheiten",
                            value: $model.settings.timer.longPauseEvery, in: 0...8)
                    if model.settings.timer.longPauseEvery > 0 {
                        Stepper("Lange Pause: \(model.settings.timer.longPauseMinutes) min",
                                value: $model.settings.timer.longPauseMinutes, in: 5...90, step: 5)
                    }
                    Toggle("Nächste Phase automatisch starten", isOn: $model.settings.timer.autoStartNextPhase)
                }
                Section("Signal") {
                    Picker("Signal", selection: $model.settings.timer.signal) {
                        ForEach(TimerSignal.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if model.settings.timer.signal.playsSound {
                        Picker("Ton", selection: $model.settings.timer.soundName) {
                            ForEach(TimerSettings.availableSounds, id: \.self) { Text($0).tag($0) }
                        }
                        Button("Ton anhören") { SystemSoundPlayer().play(soundNamed: model.settings.timer.soundName) }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(maxWidth: 520)
            .glassCard()
        }
        .padding(.top, 80)
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func controlButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 46, height: 46)
                .glassSurface(Circle(), interactive: true)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
