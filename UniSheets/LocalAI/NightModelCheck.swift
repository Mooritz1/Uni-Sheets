import Foundation

/// Vorabprüfung zu Beginn jedes Nachtlaufs: Lädt das Nachtmodell überhaupt? Sonst das nächstkleinere geeignete Modell,
/// zuletzt das Tagesmodell. Gilt nur für diesen Lauf. Spiegel: `windows/src/core/localai/night-model.ts`.
enum NightModelCheck {
    struct Result: Equatable, Sendable {
        /// Modell für diesen Lauf (nil = keins lädt, der Lauf beginnt nicht).
        var model: String?
        /// Zeilen fürs Protokoll.
        var notes: [String]
    }

    /// Ersatz in dieser Reihenfolge: installierte, laut `ModelAssessment` gut geeignete Modelle, kleiner als das Nachtmodell,
    /// größte zuerst; zuletzt das Tagesmodell. Cloud-Modelle von Ollama nie: Unterlagen verlassen den Rechner nicht.
    static func fallbacks(night: String, day: String, installed: [InstalledModel], infos: [String: ModelInfo], ramGB: Int) -> [String] {
        let nightSize = installed.first { LocalAISetup.sameModel($0.name, night) }?.sizeBytes ?? .max
        var out = installed
            .filter { m in
                guard !m.name.lowercased().hasSuffix("cloud"), !LocalAISetup.sameModel(m.name, night), let size = m.sizeBytes, size < nightSize else { return false }
                let info = infos[m.name]
                return ModelAssessment.verdict(ModelAssessment.notes(m, info: info, ramGB: ramGB), info: info) == .suitable
            }
            .sorted { ($0.sizeBytes ?? 0, $1.name) > ($1.sizeBytes ?? 0, $0.name) }
            .map(\.name)
        if !day.isEmpty, !LocalAISetup.sameModel(day, night) {
            out.removeAll { LocalAISetup.sameModel($0, day) }
            out.append(day)
        }
        return out
    }

    /// `probe` lädt das Modell mit einer kurzen Anfrage (nil = klappt).
    @MainActor
    static func run(night: String, day: String, installed: [InstalledModel], infos: [String: ModelInfo], ramGB: Int,
                    probe: (String) async -> LocalAIError?) async -> Result {
        var reason = ""
        for (i, name) in ([night] + fallbacks(night: night, day: day, installed: installed, infos: infos, ramGB: ramGB)).enumerated() {
            let error = await probe(name)
            if let error, error.kind == .unreachable || error.kind == .cancelled { return Result(model: nil, notes: [error.message]) }
            if let error {
                if i == 0 {
                    reason = if !installed.isEmpty, !installed.contains(where: { LocalAISetup.sameModel($0.name, night) }) { "ist nicht installiert" }
                        else if error.outOfMemory { "passt nicht in den Speicher" }
                        else { "lässt sich nicht laden (\(error.message))" }
                }
                continue
            }
            if i == 0 { return Result(model: name, notes: []) }
            return Result(model: name, notes: ["„\(night)“ \(reason), stattdessen „\(name)“ verwendet.",
                                               "Empfehlung: in den Einstellungen unter „Lokale KI“ das Nachtmodell auf „\(name)“ umstellen."])
        }
        return Result(model: nil, notes: ["„\(night)“ \(reason), und kein kleineres Modell lässt sich laden. Nichts ausgewertet.",
                                          "Empfehlung: in den Einstellungen unter „Lokale KI“ ein kleineres Nachtmodell wählen oder Programme schließen."])
    }
}
