import AppKit
import SwiftUI

/// Einstellungen › Lokale KI › „Letzter Nachtlauf“: Protokoll des geplanten Durchlaufs, dazu Aufräumen des früheren Weckens.
/// Spiegel: `windows/src/renderer/components/settings/LastNightRun.tsx`.
struct NightRunSection: View {
    @Environment(AppModel.self) private var model
    @State private var lastRun: [String] = []

    var body: some View {
        Section("Letzter Nachtlauf") {
            if model.legacyWakeInstalled {
                LabeledContent {
                    Button("Entfernen …") { model.removeLegacyWake() }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Nächtliches Wecken ist noch eingerichtet", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        Text("Ein Systemdienst einer früheren Version weckt den Mac nachts. Uni-Sheets nutzt ihn nicht mehr. macOS fragt nach deinem Passwort.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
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
        .task {
            while !Task.isCancelled {
                lastRun = NightRunLog(paths: model.paths).lastRun()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }
}
