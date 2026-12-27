import AppKit
import SwiftUI

/// Entfernt das frühere „Mac zum Nachtlauf wecken“. Es weckte den Mac über einen Systemdienst und startete Uni-Sheets
/// unsichtbar; die lokale KI läuft aber nur noch in der offenen App (siehe `AIPower`).
/// Der LaunchAgent des Nutzers geht ohne Rückfrage, der Systemdienst (root) braucht einmal das Passwort.
/// Spiegel: `removeLegacyWake` in `windows/src/main/night-run.ts`.
@MainActor
struct NightWakeCleanup {
    static let daemonLabel = "de.unisheets.nightwake"
    static let agentLabel = "de.unisheets.nightrun"
    /// Mit diesem Argument startete der alte LaunchAgent die App.
    static let launchArgument = "--nightrun"
    static let supportDir = "/Library/Application Support/UniSheets"
    static let dir = supportDir + "/NightWake"
    static let scriptPath = dir + "/nightwake.sh"
    static let daemonPlistPath = "/Library/LaunchDaemons/\(daemonLabel).plist"

    var systemFiles = [URL(fileURLWithPath: scriptPath), URL(fileURLWithPath: daemonPlistPath)]
    var agentFile = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/LaunchAgents/\(agentLabel).plist")
    var uid = getuid()
    var runAdmin: @MainActor (String) throws -> Void = NightWakeCleanup.runAsAdmin
    var launchctl: @MainActor ([String]) -> Void = NightWakeCleanup.runLaunchctl

    struct Failure: LocalizedError { var errorDescription: String? }

    /// Ist der Systemdienst noch da, der den Mac weckt?
    var guardInstalled: Bool { systemFiles.contains { FileManager.default.fileExists(atPath: $0.path) } }

    /// LaunchAgent abmelden und löschen: Danach startet nichts mehr die App von selbst.
    func removeAgent() {
        guard FileManager.default.fileExists(atPath: agentFile.path) else { return }
        try? FileManager.default.removeItem(at: agentFile)
        launchctl(["bootout", "gui/\(uid)/\(Self.agentLabel)"])
    }

    /// Systemdienst samt geplantem Wecken entfernen (macOS fragt nach dem Passwort).
    func removeGuard() throws {
        if guardInstalled { try runAdmin(Self.uninstallCommand) }
    }

    /// Wächter stoppen, Ruhezustand wieder erlauben und geplantes Wecken löschen (das macht das alte Skript selbst), Dateien weg.
    static let uninstallCommand = [
        "launchctl bootout system/\(daemonLabel) >/dev/null 2>&1",
        "if [ -f '\(scriptPath)' ]; then /bin/bash '\(scriptPath)' uninstall; fi",
        "rm -f '\(daemonPlistPath)'",
        "rm -rf '\(dir)'",
        "rmdir '\(supportDir)' 2>/dev/null",
        "true",
    ].joined(separator: "; ")

    /// `do shell script … with administrator privileges` mit sauber maskiertem Befehl.
    static func appleScript(shell command: String) -> String {
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "do shell script \"\(escaped)\" with administrator privileges"
    }

    /// Zeigt die Passwort-Abfrage von macOS; Uni-Sheets sieht das Passwort nie.
    static func runAsAdmin(_ command: String) throws {
        var info: NSDictionary?
        guard let script = NSAppleScript(source: appleScript(shell: command)) else { throw Failure(errorDescription: "Befehl ließ sich nicht erstellen.") }
        script.executeAndReturnError(&info)
        guard let info else { return }
        let cancelled = info[NSAppleScript.errorNumber] as? Int == -128
        throw Failure(errorDescription: cancelled ? "Abgebrochen, nichts geändert." : (info[NSAppleScript.errorMessage] as? String ?? "Unbekannter Fehler"))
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

/// Fragt beim Start einmal, ob der alte Systemdienst weg soll (danach steht der Knopf in den Einstellungen).
struct LegacyWakePrompt: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var show = false

    func body(content: Content) -> some View {
        content
            .onChange(of: model.legacyWakeInstalled, initial: true) { _, installed in if installed { show = true } }
            .confirmationDialog("Nächtliches Wecken entfernen?", isPresented: $show, titleVisibility: .visible) {
                Button("Entfernen …") { model.removeLegacyWake() }
                Button("Später", role: .cancel) {}
            } message: {
                Text("Eine frühere Version hat einen Systemdienst eingerichtet, der den Mac nachts weckt. Uni-Sheets nutzt ihn nicht mehr: Die lokale KI läuft nur noch in der offenen App am Netzteil. macOS fragt zum Entfernen einmal nach deinem Passwort.")
            }
    }
}
