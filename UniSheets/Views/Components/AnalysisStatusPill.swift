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
