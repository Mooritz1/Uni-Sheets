import SwiftUI

/// Kleine Anzeige oben rechts, solange die Analyse läuft: Fortschritt und Speicherbedarf der App.
/// Gleiche Information wie die Pille „Analyse läuft · … · Speicher …“ unter Windows (`App.tsx`).
struct AnalysisStatusPill: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let progress = model.analysis.overallProgress
        if progress.pendingModules > 0 {
            TimelineView(.periodic(from: .now, by: 2)) { _ in
                let bytes = AnalysisCoordinator.memoryFootprint()
                let high = bytes >= AnalysisCoordinator.memoryWarning
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(Self.text(progress: progress, bytes: bytes))
                        .font(.caption)
                        .foregroundStyle(high ? Color.orange : Color.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.quaternary))
                .help("Die Analyse belegt Arbeitsspeicher, solange sie läuft. Nach dem Ende gibt ein Neustart der App den Speicher frei.")
            }
        } else if let file = model.analysis.refiningFile {
            // Die ausführliche KI-Auswertung läuft erst nach der schnellen Analyse.
            let ai = model.analysis.aiProgress
            Button { model.openSettings(tab: SettingsTab.ai.rawValue) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles").font(.caption)
                    Text(ai.total > 0 ? "KI wertet aus · \(min(ai.done + 1, ai.total))/\(ai.total) · \(file)" : "KI wertet aus · \(file)")
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 320, alignment: .leading)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.quaternary))
            }
            .buttonStyle(.plain)
            .help("Die lokale KI verbessert Zusammenfassungen, Stichpunkte und Begriffe im Hintergrund. Klicken für Einstellungen.")
        }
    }

    static func text(progress: (completed: Int, total: Int, pendingModules: Int), bytes: UInt64) -> String {
        var parts = ["Analyse läuft"]
        parts.append(progress.total > 0 ? "\(progress.completed)/\(progress.total) Dateien · \(progress.pendingModules) Modul(e) offen" : "\(progress.pendingModules) Modul(e) offen")
        if bytes > 0 {
            let gb = Double(bytes) / 1_073_741_824
            parts.append("Speicher " + (gb >= 1 ? String(format: "%.1f GB", gb).replacingOccurrences(of: ".", with: ",") : "\(bytes / 1_048_576) MB"))
        }
        return parts.joined(separator: " · ")
    }
}
