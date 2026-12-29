import AppKit

/// Begleitet den Nachtlauf: Ollama starten, Nachtmodell prüfen und Protokoll. Gesteuert von `AIScheduler`.
@MainActor
final class NightRun {
    let log: NightRunLog

    init(paths: AppSupportPaths) { log = NightRunLog(paths: paths) }

    /// Server erreichbar machen und ein Modell finden, das lädt. nil = Lauf nicht möglich.
    /// `ramGB` ist nur für Tests austauschbar (der Prüflauf auf einem kleinen CI-Rechner hätte sonst andere Ergebnisse).
    func prepareModel(_ settings: LocalAISettings, ramGB: Int = CatalogModel.installedRAMGB) async -> String? {
        guard settings.provider.usesServer else { return "" }
        guard settings.isServerConfigured else { log.append("Lokale KI ist nicht fertig eingerichtet."); return nil }
        guard await ensureServer(settings) else { log.append("KI-Server nicht erreichbar. Nichts ausgewertet."); return nil }
        let client = LocalAIClient(settings: settings)
        let installed = await client.status().models
        var infos: [String: ModelInfo] = [:]
        for m in installed { infos[m.name] = await client.modelInfo(m.name) }
        // Wie im Lauf selbst: Das Kontextfenster bestimmt mit, wie viel Speicher das Modell braucht.
        var probing = settings
        if settings.schedule.thorough || settings.schedule.deepAnalysis { probing.preset = .thorough }
        let result = await NightModelCheck.run(night: settings.model(for: .night), day: settings.model, installed: installed, infos: infos,
                                               ramGB: ramGB) { name in
            var s = probing
            s.model = name
            do {
                _ = try await LocalAIClient(settings: s, timeout: 900)
                    .chat(AIChatRequest(system: "Antworte knapp auf Deutsch.", prompt: "Antworte nur mit dem Wort: Bereit", maxTokens: 16))
                return nil
            } catch { return error as? LocalAIError ?? LocalAIError(message: error.localizedDescription, kind: .server) }
        }
        guard !Task.isCancelled else { return nil }
        result.notes.forEach { log.append($0) }
        if let model = result.model, result.notes.isEmpty { log.append("Modell „\(model)“ bereit.") }
        return result.model
    }

    /// Läuft Ollama nicht, wird es unsichtbar gestartet (nur auf diesem Rechner), bis zu 2 Minuten Wartezeit.
    private func ensureServer(_ settings: LocalAISettings) async -> Bool {
        let client = LocalAIClient(settings: settings)
        if await client.status().reachable { return true }
        guard settings.provider == .ollama, LocalAISettings.isLoopback(settings.baseURL) else { return false }
        log.append("Ollama läuft nicht, wird gestartet.")
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.electron.ollama") {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.hides = true
            _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: config)
        } else if let tool = ["/opt/homebrew/bin/ollama", "/usr/local/bin/ollama"].first(where: FileManager.default.isExecutableFile) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = ["serve"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
        } else { return false }
        for _ in 0..<24 {
            try? await Task.sleep(for: .seconds(5))
            if Task.isCancelled { return false }
            if await client.status().reachable { return true }
        }
        return false
    }

    func finished(reason: String, refined: Int, failed: Int, error: String?) {
        if let error { log.append("Angehalten: \(error)") }
        log.append("Ende: \(reason). \(refined) Datei(en) ausgewertet, \(failed) fehlgeschlagen.")
    }
}

/// Nachtlauf-Protokoll `<Datenordner>/Logs/Nachtlauf.log` (kurze Zeilen; die UI zeigt die letzten).
struct NightRunLog: Sendable {
    let file: URL
    static let maxLines = 400

    init(paths: AppSupportPaths) { file = paths.base.appending(path: "Logs/Nachtlauf.log") }
    init(file: URL) { self.file = file }

    func append(_ text: String, now: Date = Date()) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let lines = tail(Self.maxLines - 1) + ["\(f.string(from: now)) \(text)"]
        try? (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    static let beginMarker = "Nachtlauf beginnt"

    /// Zeilen des letzten Nachtlaufs (für „Letzter Nachtlauf“ in den Einstellungen).
    func lastRun() -> [String] {
        let lines = tail(Self.maxLines)
        guard let i = lines.lastIndex(where: { $0.contains(Self.beginMarker) }) else { return lines.suffix(3) }
        return Array(lines[i...])
    }

    func tail(_ count: Int) -> [String] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return Array(text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init).suffix(count))
    }
}
