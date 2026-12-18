import AppKit
import SwiftUI

/// Einstellungen › Lokale KI › „Nachtlauf absichern“: Mac wecken, zugeklappt wach halten, Uni-Sheets unsichtbar starten;
/// dazu „Letzter Nachtlauf“. Spiegel: `windows/src/renderer/components/settings/NightWakeSection.tsx`, Logik in `LocalAI/NightWake.swift`.
struct NightWakeSection: View {
    @Environment(AppModel.self) private var model
    @State private var confirmEnable = false
    @State private var error: String?
    @State private var status = NightWake.Status.notInstalled
    @State private var nextWake: Date?
    @State private var lastRun: [String] = []
    private let installer = NightWakeInstaller()

    private var schedule: AISchedule { model.settings.localAI.schedule }

    /// Auch bei ausgeschaltetem Durchlauf zeigen, solange Systemteile eingerichtet sind (sonst ließen sie sich nicht entfernen).
    static func isNeeded(_ ai: LocalAISettings) -> Bool {
        (ai.provider != .off && ai.schedule.enabled) || NightWakeInstaller().isInstalled
    }

    private func refresh() {
        status = installer.status(for: schedule)
        nextWake = installer.nextWake
        lastRun = NightRunLog(paths: model.paths).lastRun()
    }

    private func perform(_ action: () throws -> Void) {
        error = nil
        do { try action() } catch { self.error = error.localizedDescription }
        refresh()
    }

    private func install() {
        perform {
            try installer.install(schedule)
            model.settings.localAI.schedule.wake.enabled = true
        }
    }

    private func uninstall() {
        perform {
            try installer.uninstall()
            model.settings.localAI.schedule.wake.enabled = false
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(get: { status != .notInstalled }, set: { on in if on { confirmEnable = true } else { uninstall() } })
    }

    private var leadBinding: Binding<Int> {
        Binding(get: { schedule.wake.leadMinutes }, set: { model.settings.localAI.schedule.wake.leadMinutes = $0; refresh() })
    }

    var body: some View {
        Section {
            Toggle(isOn: enabledBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mac zum Nachtlauf wecken")
                    Text("Weckt den Mac kurz vor Beginn, auch zugeklappt, startet Uni-Sheets unsichtbar und hält den Mac wach, bis alles ausgewertet ist. Nur am Netzteil. Beim Einrichten fragt macOS nach deinem Passwort.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if status != .notInstalled {
                Picker(selection: leadBinding) {
                    Text("Nur wecken").tag(0)
                    Text("Ab 30 Minuten vorher").tag(30)
                    Text("Ab 1 Stunde vorher").tag(60)
                    Text("Ab 3 Stunden vorher").tag(180)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Schon vorher wach bleiben")
                        Text("Am sichersten: Klappst du den Mac in dieser Zeit am Netzteil zu, schläft er gar nicht erst ein und muss nicht geweckt werden.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Status") {
                    HStack {
                        switch status {
                        case _ where !schedule.enabled:
                            Label("Der Durchlauf ist ausgeschaltet, das Wecken ist noch eingerichtet", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                            Button("Entfernen") { uninstall() }
                        case .outdated:
                            Label("Einstellungen geändert", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                            Button("Aktualisieren") { install() }
                        default:
                            Label("Eingerichtet", systemImage: "checkmark.circle").foregroundStyle(.green)
                        }
                    }
                }
                if let nextWake {
                    LabeledContent("Nächstes Wecken") { Text(nextWake.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary) }
                }
                Text("Lass das Netzteil angeschlossen. Im Akkubetrieb bleibt der Mac nie wach, damit er zugeklappt in der Tasche nicht überhitzt.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error { Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
            VStack(alignment: .leading, spacing: 3) {
                Text("Letzter Nachtlauf")
                if lastRun.isEmpty {
                    Text("Noch keiner protokolliert.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(Array(lastRun.suffix(8).enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if !lastRun.isEmpty {
                    Button("Protokolldatei im Finder zeigen") {
                        NSWorkspace.shared.activateFileViewerSelecting([NightRunLog(paths: model.paths).file])
                    }
                }
            }
        } header: {
            Text("Nachtlauf absichern")
        }
        .task {
            while !Task.isCancelled {
                refresh()
                try? await Task.sleep(for: .seconds(10))
            }
        }
        .onChange(of: schedule) { refresh() }
        .confirmationDialog("Mac zum Nachtlauf wecken?", isPresented: $confirmEnable, titleVisibility: .visible) {
            Button("Einrichten …") { install() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Uni-Sheets richtet dafür einen kleinen Systemdienst ein. Er plant das Wecken und schaltet im Zeitraum von \(AISchedule.clock(schedule.startMinutes)) bis \(AISchedule.clock(schedule.endMinutes)) den Ruhezustand ab, nur am Netzteil. Danach schaltet er ihn wieder ein. macOS fragt einmal nach deinem Passwort, und noch einmal, wenn du die Uhrzeit änderst oder das Wecken entfernst.")
        }
    }
}
