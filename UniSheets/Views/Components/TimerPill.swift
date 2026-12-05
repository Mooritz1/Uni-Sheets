import SwiftUI

/// Kompakte Timer-Pill für den Modul-Header: Phase, Restzeit, Play/Pause, Skip.
/// Bei Phasenende leuchtet sie sanft auf (visuelles Signal).
struct TimerPill: View {
    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme
    @State private var flash = false

    var body: some View {
        let timer = model.timer
        HStack(spacing: Theme.Spacing.s) {
            ProgressRing(progress: timer.progress)
                .frame(width: 14, height: 14)
            Text(timer.phase.label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text(timer.formattedRemaining)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .contentTransition(.numericText(countsDown: true))
            Button { timer.toggle() } label: {
                Image(systemName: timer.status == .running ? "pause.fill" : "play.fill")
            }
            .help(timer.status == .running ? "Pausieren" : "Starten")
            Button { timer.skip() } label: {
                Image(systemName: "forward.end.fill")
            }
            .help("Phase überspringen")
        }
        .buttonStyle(.plain)
        .font(.system(size: 11))
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, 7)
        .glassCapsule()
        .overlay(
            Capsule().stroke(theme.accent.opacity(flash ? 0.7 : 0), lineWidth: 1.5)
        )
        .shadow(color: theme.accent.opacity(flash ? 0.35 : 0), radius: flash ? 14 : 0)
        .onChange(of: timer.lastSignal) { _, signal in
            guard let signal, signal.showsVisual else { return }
            pulse()
        }
        .contextMenu {
            Button("Zurücksetzen") { timer.reset() }
            if let timerNode = model.graph.systemNode(.timer) {
                Button("Timer-Optionen …") { model.open(timerNode.id) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Learning Timer, \(timer.phase.label), \(timer.formattedRemaining) verbleibend")
    }

    private func pulse() {
        let animation = theme.reduceMotion ? Animation.linear(duration: 0.01) : Theme.Motion.signal
        Task { @MainActor in
            for _ in 0..<3 {
                withAnimation(animation) { flash = true }
                try? await Task.sleep(for: .milliseconds(650))
                withAnimation(animation) { flash = false }
                try? await Task.sleep(for: .milliseconds(650))
            }
        }
    }
}

struct ProgressRing: View {
    var progress: Double

    var body: some View {
        ZStack {
            Circle().stroke(.primary.opacity(0.12), lineWidth: 2)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}
