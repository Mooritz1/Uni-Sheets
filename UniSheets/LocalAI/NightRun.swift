import AppKit
import IOKit.ps

/// Begleitet den Nachtlauf: Ollama starten, Nachtmodell prüfen, Protokoll, Signale für den Wächter (`NightWake`) und
/// die App beenden, falls sie nur dafür gestartet wurde. Gesteuert von `AIScheduler`.
@MainActor
final class NightRun {
    static let isLaunch = CommandLine.arguments.contains(NightWake.launchArgument)

    let log: NightRunLog
    private let signalDir: URL
    /// Für den Nachtlauf gestartet: danach beenden. Öffnet der Nutzer die App inzwischen selbst, bleibt sie offen.
    var quitWhenDone = NightRun.isLaunch

    init(paths: AppSupportPaths, signalDir: URL = URL(fileURLWithPath: NightWake.signalDir)) {
        log = NightRunLog(paths: paths)
        self.signalDir = signalDir
    }

    private func signal(_ name: String) {
        // Ohne eingerichtetes Wecken gibt es den Ordner nicht, dann passiert nichts.
        _ = FileManager.default.createFile(atPath: signalDir.appending(path: name).path, contents: nil)
    }

    func windowBegan() {
        signal("started")
        log.append("\(NightRunLog.beginMarker) (\(quitWhenDone ? "Uni-Sheets dafür gestartet" : "Uni-Sheets lief schon")), Netzbetrieb: \(Self.onACPower ? "ja" : "nein")")
    }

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
            if await client.status().reachable { return true }
        }
        return false
    }

    func finished(reason: String, refined: Int, failed: Int, error: String?) {
        if let error { log.append("Angehalten: \(error)") }
        log.append("Ende: \(reason). \(refined) Datei(en) ausgewertet, \(failed) fehlgeschlagen.")
        signal("done")
        quitIfOnlyForNightRun()
    }

    /// Für den Nachtlauf gestartet, aber der Zeitraum ist schon vorbei (Mac schlief durch).
    func missed() {
        log.append("Nachtlauf verpasst: Der Mac ist erst nach dem Zeitraum aufgewacht, oder der Durchlauf ist ausgeschaltet.")
        quitIfOnlyForNightRun()
    }

    private func quitIfOnlyForNightRun() {
        guard quitWhenDone else { return }
        // Über die Ereignisschleife wie ⌘Q: Direkt aus einem Task heraus wartet `terminate` auf das Speichern, das
        // derselbe Task blockiert, und die App hängt.
        NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
    }

    static var onACPower: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return true }
        return type as String == kIOPSACPowerValue
    }
}
