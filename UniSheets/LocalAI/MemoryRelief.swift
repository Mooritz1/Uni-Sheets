import Foundation

/// Optional: Während des geplanten Nachtlaufs Speicherfresser beenden, damit das große Nachtmodell in den Arbeitsspeicher passt,
/// und danach wieder in den Normalzustand zurückkehren (Spiegel: `windows/src/core/localai/memory-relief.ts`).
///
/// Sicherheitsregeln (verbindlich, auch in `MemoryReliefRunner`):
/// - Standardmäßig **aus**; beendet wird nur, was der Nutzer ausdrücklich in der Liste erlaubt hat.
/// - Nie Systemprogramme, nie Uni-Sheets selbst, nie Ollama/LM Studio.
/// - Nur sauber beenden (wie ⌘Q), nie erzwingen. Fragt eine App wegen ungespeicherter Änderungen nach, bleibt sie offen.
/// - Nur eingreifen, wenn der freie Speicher nicht reicht **und** das Beenden der erlaubten Apps ihn auch reichen lässt.
struct MemoryReliefSettings: Codable, Equatable, Sendable {
    /// Hauptschalter. Standard: aus.
    var enabled = false
    /// Apps, die beendet werden dürfen (Kennung: Bundle-ID auf dem Mac, Prozessname auf Windows).
    var allowed: [AllowedApp] = []
    /// Andere in Ollama geladene Modelle (nicht das Nachtmodell) vorher entladen.
    var unloadOtherModels = false
    /// Beendete Apps am Ende (Zeitraum vorbei oder alles ausgewertet) wieder starten.
    var restartAfter = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MemoryReliefSettings()
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? d.enabled
        unloadOtherModels = (try? c.decodeIfPresent(Bool.self, forKey: .unloadOtherModels)) ?? d.unloadOtherModels
        restartAfter = (try? c.decodeIfPresent(Bool.self, forKey: .restartAfter)) ?? d.restartAfter
        var seen = Set<String>()
        allowed = ((try? c.decodeIfPresent([AllowedApp].self, forKey: .allowed)) ?? []).filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
    }

    func allows(_ id: String) -> Bool { allowed.contains { $0.id == id } }
}

/// Eine vom Nutzer zum Beenden freigegebene App.
struct AllowedApp: Codable, Equatable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
}

/// Eine laufende App mit ihrem (ungefähren) Speicherverbrauch.
struct RunningApp: Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var memoryBytes: Int64
    /// Pfad zum Starten nach dem Nachtlauf (`.app`); nil = nicht neu startbar.
    var launchPath: String?
}

/// Eine vom Nachtlauf beendete App (wird gespeichert, damit sie auch nach einem Absturz oder Neustart wieder gestartet werden kann).
struct ClosedApp: Codable, Equatable, Sendable {
    var id: String
    var name: String
    var launchPath: String?
    var closedAt: Date
}

enum MemoryRelief {
    /// Laufzeit-Aufschlag auf die Modellgröße (Aktivierungen, Puffer).
    static let overheadFactor = 1.15
    /// Fester Zuschlag für Kontext (KV-Cache), Seitenbilder und etwas Luft für macOS: 2,5 GiB.
    static let extraBytes: Int64 = 2_684_354_560
    /// So viel vom Arbeitsspeicher kann ein Modell höchstens belegen (auf Apple-Chips begrenzt macOS die GPU-Nutzung).
    static let maxShareOfPhysical = 0.9
    /// So lange muss der Nutzer nichts bedient haben, bevor etwas beendet wird.
    static let idleSecondsRequired: Double = 600
    /// So lange wartet der Nachtlauf auf Ruhe, danach läuft er ohne Eingriff.
    static let maxWaitForIdle: TimeInterval = 30 * 60
    /// So lange bekommt eine App Zeit zum Beenden, bevor sie als „fragt nach“ übersprungen wird.
    static let quitTimeout: TimeInterval = 25

    /// Geschätzter freier Speicher, den das Nachtmodell braucht (Größe der Modelldatei × Aufschlag + Zuschlag).
    static func neededBytes(modelBytes: Int64) -> Int64 {
        Int64(Double(modelBytes) * overheadFactor) + extraBytes
    }

    // MARK: Geschützte Programme

    /// Kennungen, die nie beendet werden (Systemoberfläche, Uni-Sheets, lokale KI-Server).
    static let protectedIDs: Set<String> = [
        "com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver", "com.apple.controlcenter",
        "com.apple.notificationcenterui", "com.apple.spotlight", "com.apple.windowmanager", "com.apple.coreservices.uiagent",
        "com.apple.systempreferences", "com.apple.accessibility.universalaccessd", "de.unisheets.app",
        "com.electron.ollama", "ai.elementlabs.lmstudio",
    ]
    /// Namensbestandteile geschützter Programme (kleingeschrieben): lokale KI-Server und Uni-Sheets in allen Schreibweisen.
    static let protectedNameParts = ["ollama", "lm studio", "lmstudio", "uni-sheets", "unisheets", "llama"]
    /// Systemordner: Programme von dort werden nie angeboten.
    static let protectedPathPrefixes = ["/System/Library/", "/System/Applications/Utilities/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/"]

    static func isProtected(id: String, name: String, path: String?) -> Bool {
        let lowerID = id.lowercased(), lowerName = name.lowercased()
        if protectedIDs.contains(where: { $0.lowercased() == lowerID }) { return true }
        if protectedNameParts.contains(where: { lowerName.contains($0) || lowerID.contains($0) }) { return true }
        if let path, protectedPathPrefixes.contains(where: { path.hasPrefix($0) }) { return true }
        return false
    }

    /// Apps, die in der Liste angeboten werden: nicht geschützt, nach Speicher absteigend.
    static func offerable(_ apps: [RunningApp]) -> [RunningApp] {
        apps.filter { !isProtected(id: $0.id, name: $0.name, path: $0.launchPath) }
            .sorted { $0.memoryBytes != $1.memoryBytes ? $0.memoryBytes > $1.memoryBytes : $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    /// Laufende Apps, die der Nutzer freigegeben hat (und die nicht geschützt sind), nach Speicher absteigend.
    static func candidates(running: [RunningApp], settings: MemoryReliefSettings) -> [RunningApp] {
        offerable(running).filter { settings.allows($0.id) }
    }

    // MARK: Entscheidung

    enum Decision: Equatable, Sendable {
        /// Es ist genug frei, nichts zu tun.
        case enough
        /// Das Modell passt auch bei leerem Rechner nicht (größer als `maxShareOfPhysical`).
        case tooBig
        /// Selbst mit allen erlaubten Apps und entladenen Modellen reicht der Speicher nicht: gar nichts beenden.
        case insufficient(reachable: Int64)
        /// So viel fehlt; die Apps in dieser Reihenfolge beenden, bis es reicht.
        case free(order: [RunningApp])
    }

    /// - Parameters:
    ///   - needed: geschätzter Bedarf (`neededBytes`)
    ///   - available: aktuell verfügbarer Speicher (frei + leicht freizugebender)
    ///   - unloadable: Speicher anderer geladener Modelle, der durch Entladen frei wird (0 ohne die Option)
    ///   - physical: gesamter Arbeitsspeicher
    static func decide(needed: Int64, available: Int64, unloadable: Int64, physical: Int64, candidates: [RunningApp]) -> Decision {
        if available >= needed { return .enough }
        if Double(needed) > Double(physical) * maxShareOfPhysical { return .tooBig }
        let afterUnload = available + unloadable
        if afterUnload >= needed { return .free(order: []) }
        let pool = candidates.reduce(Int64(0)) { $0 + $1.memoryBytes }
        if afterUnload + pool < needed { return .insufficient(reachable: afterUnload + pool) }
        let deficit = needed - afterUnload
        let desc = candidates.sorted { $0.memoryBytes > $1.memoryBytes }
        // Möglichst wenige Apps: die kleinste, die allein reicht; sonst von der größten an.
        var order: [RunningApp] = []
        if let single = desc.last(where: { $0.memoryBytes >= deficit }) { order.append(single) }
        order += desc.filter { app in !order.contains { $0.id == app.id } }
        return .free(order: order)
    }

    // MARK: Text

    static func gb(_ bytes: Int64) -> String {
        let value = Double(bytes) / 1_073_741_824
        return String(format: value >= 10 ? "%.0f GB" : "%.1f GB", value).replacingOccurrences(of: ".", with: ",")
    }

    static func timestamp(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "dd.MM. HH:mm:ss"
        return f.string(from: date)
    }
}
