import AppKit
import SwiftUI

/// Einstellungen › Lokale KI › „Speicher für den Nachtlauf“: Programme mit hohem Speicherverbrauch dürfen während des
/// geplanten Durchlaufs beendet werden, damit das große Nachtmodell in den Arbeitsspeicher passt. Standardmäßig aus.
/// Spiegel: `windows/src/renderer/components/settings/MemoryReliefSection.tsx`, Logik in `LocalAI/MemoryRelief.swift`.
struct MemoryReliefSection: View {
    @Environment(AppModel.self) private var model
    @State private var offered: [RunningApp] = []
    @State private var confirmEnable = false

    private var relief: MemoryReliefSettings { model.settings.localAI.schedule.freeMemory }
    private var nightModel: String { model.settings.localAI.model(for: .night) }

    private func set(_ change: (inout MemoryReliefSettings) -> Void) {
        var copy = model.settings.localAI.schedule.freeMemory
        change(&copy)
        model.settings.localAI.schedule.freeMemory = copy
    }

    private var enabledBinding: Binding<Bool> {
        Binding(get: { relief.enabled }, set: { on in
            if on { confirmEnable = true } else { set { $0.enabled = false } }
        })
    }

    private func allowBinding(_ app: AllowedApp) -> Binding<Bool> {
        Binding(get: { relief.allows(app.id) }, set: { on in
            set { r in
                r.allowed.removeAll { $0.id == app.id }
                if on { r.allowed.append(app) }
            }
        })
    }

    /// Angebotene Apps plus bereits freigegebene, die gerade nicht laufen.
    private var rows: [(app: AllowedApp, memory: Int64?)] {
        var out: [(AllowedApp, Int64?)] = offered.map { (AllowedApp(id: $0.id, name: $0.name), $0.memoryBytes) }
        for allowed in relief.allowed where !offered.contains(where: { $0.id == allowed.id }) { out.append((allowed, nil)) }
        return out
    }

    private func refresh() {
        offered = MemoryRelief.offerable(MacMemorySystem().runningApps())
    }

    var body: some View {
        Section {
            Toggle(isOn: enabledBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Speicher für das Nachtmodell freimachen")
                    Text("Reicht der freie Arbeitsspeicher nicht für das Nachtmodell, beendet Uni-Sheets zu Beginn des Durchlaufs die Programme, die du unten erlaubst, und holt sie danach zurück. Aus, solange du es nicht einschaltest.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if relief.enabled {
                Text("Diese Programme dürfen beendet werden").font(.subheadline.weight(.semibold))
                if rows.isEmpty {
                    Text("Keine geeigneten Programme gefunden.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(rows, id: \.app.id) { row in
                    Toggle(isOn: allowBinding(row.app)) {
                        HStack {
                            Text(row.app.name)
                            Spacer()
                            Text(row.memory.map { MemoryRelief.gb($0) } ?? "läuft gerade nicht")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                HStack {
                    Button("Liste aktualisieren") { refresh() }
                    Text("Systemprogramme, Uni-Sheets, Ollama und LM Studio erscheinen nie in der Liste.").font(.caption).foregroundStyle(.secondary)
                }
                Toggle(isOn: Binding(get: { relief.unloadOtherModels }, set: { v in set { $0.unloadOtherModels = v } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Andere Ollama-Modelle vorher entladen")
                        Text("Gibt den Speicher von Modellen frei, die gerade geladen sind (nicht das Nachtmodell). Sie laden sich bei Bedarf von selbst neu.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: Binding(get: { relief.restartAfter }, set: { v in set { $0.restartAfter = v } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Beendete Programme danach wieder starten")
                        Text("Am Ende des Zeitraums oder sobald alles ausgewertet ist. Die Programme öffnen sich im Hintergrund, ohne dich zu stören.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let runner = model.memoryRelief {
                    if !runner.closed.isEmpty {
                        Label("Gerade beendet: \(runner.closed.map(\.name).joined(separator: ", "))", systemImage: "moon.zzz")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    DisclosureGroup("Protokoll") {
                        if runner.recentLog.isEmpty {
                            Text("Noch nichts passiert.").font(.caption).foregroundStyle(.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(Array(runner.recentLog.enumerated()), id: \.offset) { _, line in
                                    Text(line).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                }
                            }
                        }
                        Button("Protokolldatei im Finder zeigen") {
                            NSWorkspace.shared.activateFileViewerSelecting([MemoryReliefStore(paths: model.paths).logFile])
                        }
                    }
                }
            }
        } header: {
            Text("Speicher für den Nachtlauf")
        } footer: {
            if relief.enabled {
                Text("So geht Uni-Sheets vor: Es prüft zu Beginn, ob für „\(nightModel.isEmpty ? "das Nachtmodell" : nightModel)“ genug Speicher frei ist (Modellgröße plus Reserve), und greift nur ein, wenn das nicht reicht und das Beenden der erlaubten Programme auch wirklich genug freimacht. Es beendet nur sauber, wie mit ⌘Q, und nur, wenn du seit zehn Minuten nichts bedient hast. Hat ein Programm ungespeicherte Änderungen und fragt nach, bleibt es offen und wird übersprungen. Die Speicherangaben sind Schätzungen. Alles steht im Protokoll.")
            }
        }
        .task {
            refresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled else { break }
                refresh()
            }
        }
        .confirmationDialog("Speicherverbraucher im Nachtlauf beenden?", isPresented: $confirmEnable, titleVisibility: .visible) {
            Button("Einschalten") { set { $0.enabled = true } }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Uni-Sheets darf dann während des geplanten Durchlaufs Programme beenden, die du in der Liste erlaubst. Standardmäßig ist keins erlaubt. Es beendet nur sauber (wie ⌘Q), nie mit Gewalt.")
        }
    }
}
