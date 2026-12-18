import AppKit

/// Richtet das Nachtlauf-Wecken ein bzw. entfernt es (nur nach Klick des Nutzers). Texte und Regeln: `NightWake`.
/// Pfade und Ausführung sind ersetzbar, damit Tests nichts am System ändern.
@MainActor
struct NightWakeInstaller {
    var scriptFile = URL(fileURLWithPath: NightWake.scriptPath)
    var armedFile = URL(fileURLWithPath: NightWake.armedFile)
    var agentFile = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/LaunchAgents/\(NightWake.agentLabel).plist")
    var appPath = Bundle.main.bundlePath
    var uid = getuid()
    var runAdmin: @MainActor (String) throws -> Void = NightWakeInstaller.runAsAdmin
    var launchctl: @MainActor ([String]) -> Void = NightWakeInstaller.runLaunchctl

    struct Failure: LocalizedError {
        var errorDescription: String?
        var cancelled = false
    }

    private var installedScript: String? { try? String(contentsOf: scriptFile, encoding: .utf8) }
    private var agent: Data? { try? Data(contentsOf: agentFile) }

    var isInstalled: Bool { FileManager.default.fileExists(atPath: scriptFile.path) || FileManager.default.fileExists(atPath: agentFile.path) }

    func status(for schedule: AISchedule) -> NightWake.Status {
        NightWake.status(installedScript: installedScript, agent: agent, expected: NightWake.config(for: schedule, app: appPath), appPath: appPath)
    }

    /// Nächstes geplantes Wecken laut Wächter („MM/TT/JJ hh:mm:ss“).
    var nextWake: Date? {
        guard let text = try? String(contentsOf: armedFile, encoding: .utf8) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MM/dd/yy HH:mm:ss"
        return f.date(from: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Einrichten oder aktualisieren. Die Admin-Abfrage kommt nur, wenn die Systemteile fehlen oder abweichen.
    func install(_ schedule: AISchedule) throws {
        let config = NightWake.config(for: schedule, app: appPath)
        if !NightWake.onlyAgentOutdated(installedScript: installedScript, expected: config) {
            guard let command = NightWake.installCommand(config: config, uid: uid) else { throw Failure(errorDescription: "Ungültige Uhrzeit.") }
            try runAdmin(command)
        }
        try FileManager.default.createDirectory(at: agentFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try NightWake.agentPlist(appPath: appPath, startMinutes: config.start).write(to: agentFile, options: .atomic)
        launchctl(["bootout", "gui/\(uid)/\(NightWake.agentLabel)"])
        launchctl(["bootstrap", "gui/\(uid)", agentFile.path])
    }

    /// Alles entfernen (Wächter, geplantes Wecken, LaunchAgent).
    func uninstall() throws {
        if FileManager.default.fileExists(atPath: scriptFile.path) { try runAdmin(NightWake.uninstallCommand) }
        launchctl(["bootout", "gui/\(uid)/\(NightWake.agentLabel)"])
        try? FileManager.default.removeItem(at: agentFile)
    }

    /// Zeigt die Passwort-Abfrage von macOS; Uni-Sheets sieht das Passwort nie.
    static func runAsAdmin(_ command: String) throws {
        var info: NSDictionary?
        guard let script = NSAppleScript(source: NightWake.appleScript(shell: command)) else { throw Failure(errorDescription: "Befehl ließ sich nicht erstellen.") }
        script.executeAndReturnError(&info)
        guard let info else { return }
        let cancelled = info[NSAppleScript.errorNumber] as? Int == -128
        throw Failure(errorDescription: cancelled ? "Abgebrochen, nichts geändert." : (info[NSAppleScript.errorMessage] as? String ?? "Unbekannter Fehler"), cancelled: cancelled)
    }

    static func runLaunchctl(_ arguments: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        if (try? p.run()) != nil { p.waitUntilExit() }
    }
}
