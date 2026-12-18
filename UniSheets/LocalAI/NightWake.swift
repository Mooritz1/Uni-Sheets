import Foundation

/// „Mac zum Nachtlauf wecken“ (Teil von `AISchedule`, Spiegel: `windows/src/core/localai/night-wake.ts`).
struct NightWakeSettings: Codable, Equatable, Sendable {
    /// Wunsch des Nutzers; ob die Systemteile wirklich eingerichtet sind, zeigt `NightWake.Status`.
    var enabled = false
    /// Schon so viele Minuten vor Beginn nicht mehr einschlafen (0 = nur 2 Minuten vorher wecken).
    var leadMinutes = 0
    static let leadChoices = [0, 30, 60, 180]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        let lead = (try? c.decodeIfPresent(Int.self, forKey: .leadMinutes)) ?? 0
        leadMinutes = Self.leadChoices.contains(lead) ? lead : 0
    }
}

/// Reine Logik des Nachtlauf-Weckens: erzeugt Wächter-Skript, LaunchDaemon, LaunchAgent und die Admin-Befehle als Text.
/// Ausgeführt wird das in `NightWakeInstaller`.
///
/// Ablauf: Ein root-eigener Wächter (`nightwake.sh`, launchd jede Minute, beim Systemstart und nach dem Aufwachen)
/// plant das nächste Wecken als **einmaliges** `pmset schedule wake` (überschreibt kein vorhandenes `pmset repeat`),
/// verhindert im Zeitraum nur im Netzbetrieb den Ruhezustand (`pmset -a disablesleep 1`, auch bei zugeklapptem Deckel)
/// und erlaubt ihn sofort wieder, sobald Uni-Sheets „fertig“ meldet, der Zeitraum endet, das Netzteil fehlt oder
/// Uni-Sheets 20 Minuten nach Beginn nicht gestartet ist. Ein LaunchAgent des Nutzers öffnet Uni-Sheets zum Beginn
/// unsichtbar mit `--nightrun`.
enum NightWake {
    static let daemonLabel = "de.unisheets.nightwake"
    static let agentLabel = "de.unisheets.nightrun"
    static let launchArgument = "--nightrun"
    static let supportDir = "/Library/Application Support/UniSheets"
    static let dir = supportDir + "/NightWake"
    static let scriptPath = dir + "/nightwake.sh"
    /// Gehört dem Nutzer: Uni-Sheets legt hier `started` und `done` ab. Der Wächter prüft nur, ob es sie gibt.
    static let signalDir = dir + "/Signal"
    /// Vom Wächter geschrieben (root): nächstes geplantes Wecken, z. B. „12/18/26 00:58:00“.
    static let armedFile = dir + "/armed-wake"
    static let guardLog = dir + "/nightwake.log"
    static let daemonPlistPath = "/Library/LaunchDaemons/\(daemonLabel).plist"
    static let scriptVersion = 2
    /// So lange nach Beginn wartet der Wächter auf Uni-Sheets, bevor er den Ruhezustand wieder erlaubt.
    static let startGraceMinutes = 20

    /// Uhrzeiten des Wächters in Minuten nach Mitternacht. `begin` = Wecken bzw. ab dann wach bleiben.
    struct Config: Equatable, Sendable {
        var start: Int
        var end: Int
        var begin: Int
        /// Pfad der App: Fehlt sie länger als einen Tag (gelöscht), entfernt sich der Wächter selbst.
        var app = Bundle.main.bundlePath
    }

    /// Wecken 2 Minuten vor Beginn bzw. `leadMinutes` vorher (über Mitternacht).
    static func beginMinutes(start: Int, lead: Int) -> Int { ((start - max(lead, 2)) % 1_440 + 1_440) % 1_440 }

    static func config(for schedule: AISchedule, app: String = Bundle.main.bundlePath) -> Config {
        Config(start: schedule.startMinutes, end: schedule.endMinutes,
               begin: beginMinutes(start: schedule.startMinutes, lead: schedule.wake.leadMinutes), app: app)
    }

    private static func valid(_ c: Config) -> Bool { [c.start, c.end, c.begin].allSatisfy { (0..<1_440).contains($0) } }

    // MARK: Wächter-Skript (root)

    /// Aus festen Bausteinen; eingesetzt werden nur geprüfte Zahlen und Base64. Pfad und PATH sind nur für Tests überschreibbar
    /// (launchd startet den Wächter mit leerer Umgebung).
    static func guardScript(_ c: Config) -> String? {
        guard valid(c) else { return nil }
        let app = Data(c.app.utf8).base64EncodedString()
        return """
        #!/bin/bash
        # Uni-Sheets Nachtlauf-Wächter. Von Uni-Sheets erzeugt (nicht bearbeiten), läuft als root über launchd.
        # Führt nie Inhalte aus Dateien aus: Die Signal-Dateien zählen nur, wenn es sie gibt.
        # unisheets-nightwake VERSION=\(scriptVersion) START=\(c.start) END=\(c.end) BEGIN=\(c.begin) APP=\(app)
        PATH="${UNISHEETS_NIGHTWAKE_PATH:-/usr/bin:/bin:/usr/sbin:/sbin}"
        START=\(c.start)
        END=\(c.end)
        BEGIN=\(c.begin)
        GRACE=\(startGraceMinutes)
        DIR="${UNISHEETS_NIGHTWAKE_DIR:-\(dir)}"
        SIG="$DIR/Signal"
        MARK="$DIR/sleep-disabled"
        ARMED="$DIR/armed-wake"
        LOG="$DIR/nightwake.log"
        APP="$(echo '\(app)' | base64 -D)"
        GONE="$DIR/app-missing"
        PLIST="${UNISHEETS_NIGHTWAKE_PLIST:-\(daemonPlistPath)}"

        log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"; }
        # Nur zurücksetzen, was der Wächter selbst gesetzt hat (eigenes `disablesleep 1` des Nutzers bleibt).
        release() {
          if [ -e "$MARK" ]; then
            pmset -a disablesleep 0 && rm -f "$MARK" && log "Ruhezustand wieder erlaubt: $1"
            # War der Deckel schon zu, kommt kein neues Zuklapp-Ereignis: selbst schlafen legen (nicht mit externem Bildschirm).
            lid=$(ioreg -r -k AppleClamshellState -d 1)
            if echo "$lid" | grep -q '"AppleClamshellState" = Yes' && echo "$lid" | grep -q '"AppleClamshellCausesSleep" = Yes'; then
              log "Deckel ist zu, der Mac geht schlafen"; pmset sleepnow >/dev/null
            fi
          fi
        }
        cancel_wake() {
          if [ -s "$ARMED" ]; then
            pmset schedule cancel wake "$(head -c 40 "$ARMED")" >/dev/null 2>&1
            rm -f "$ARMED"
          fi
        }

        if [ "$1" = "uninstall" ]; then
          release "Nachtlauf-Wecken entfernt"
          cancel_wake
          exit 0
        fi

        # Uni-Sheets gelöscht: nicht mehr wecken, nach einem Tag alles entfernen (kürzer fehlt die App auch bei einem Update).
        if [ ! -d "$APP" ]; then
          release "Uni-Sheets fehlt"
          cancel_wake
          if [ ! -e "$GONE" ]; then touch "$GONE"; log "Uni-Sheets fehlt: $APP"; fi
          if [ -n "$(find "$GONE" -mmin +1440)" ]; then
            rm -f "$PLIST"; rm -rf "$DIR"
            launchctl bootout system/\(daemonLabel) >/dev/null 2>&1
          fi
          exit 0
        fi
        rm -f "$GONE"

        now=$(( 10#$(date +%H) * 60 + 10#$(date +%M) ))
        span=$(( (END - BEGIN + 1440) % 1440 )); [ "$span" -eq 0 ] && span=1440
        off=$(( (now - BEGIN + 1440) % 1440 ))
        lead=$(( (START - BEGIN + 1440) % 1440 ))

        # Nächstes Wecken als einmaliges Ereignis (ein vorhandenes `pmset repeat` bleibt unberührt).
        if [ "$now" -lt "$BEGIN" ]; then day=$(date +%m/%d/%y); else day=$(date -v+1d +%m/%d/%y); fi
        next="$day $(printf '%02d:%02d:00' $(( BEGIN / 60 )) $(( BEGIN % 60 )))"
        if [ "$(cat "$ARMED" 2>/dev/null)" != "$next" ]; then
          cancel_wake
          if pmset schedule wake "$next" >/dev/null 2>&1; then
            echo "$next" > "$ARMED"; log "Wecken geplant: $next"
          else
            log "Wecken planen fehlgeschlagen: $next"
          fi
        fi

        if [ "$off" -ge "$span" ]; then
          release "Zeitraum vorbei"
          rm -f "$SIG/done" "$SIG/started"
          exit 0
        fi
        # Im Akkubetrieb nie wach halten (zugeklappt in der Tasche droht Überhitzung).
        if ! pmset -g batt | grep -q "AC Power"; then release "Akkubetrieb"; exit 0; fi
        if [ -e "$SIG/done" ]; then release "Nachtlauf fertig"; exit 0; fi
        if [ ! -e "$SIG/started" ] && [ "$off" -gt $(( lead + GRACE )) ]; then
          release "Uni-Sheets hat den Nachtlauf nicht gestartet"; exit 0
        fi
        if [ ! -e "$MARK" ]; then
          if pmset -g | grep -Eq '^[[:space:]]*SleepDisabled[[:space:]]+1'; then exit 0; fi
          # Erst merken, dann setzen: Bricht der Wächter dazwischen ab, räumt der nächste Lauf auf.
          touch "$MARK"
          if pmset -a disablesleep 1; then log "Ruhezustand verhindert (Netzbetrieb, Deckel darf zu sein)"; else rm -f "$MARK"; log "Ruhezustand ließ sich nicht verhindern"; fi
        fi
        exit 0

        """
    }

    /// Liest die Uhrzeiten aus einem eingerichteten Wächter-Skript (für die Statusanzeige).
    static func parseConfig(script: String) -> Config? {
        guard let line = script.split(separator: "\n").first(where: { $0.contains("# unisheets-nightwake ") }) else { return nil }
        var values: [String: Int] = [:]
        var app: String?
        for part in line.split(separator: " ") {
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            if kv[0] == "APP" { app = Data(base64Encoded: String(kv[1])).map { String(decoding: $0, as: UTF8.self) } }
            else if let n = Int(kv[1]) { values[String(kv[0])] = n }
        }
        guard values["VERSION"] == scriptVersion, let s = values["START"], let e = values["END"], let b = values["BEGIN"], let app else { return nil }
        return Config(start: s, end: e, begin: b, app: app)
    }

    // MARK: launchd

    /// LaunchDaemon: Wächter jede Minute und beim Systemstart. Dazu zur Weckzeit als Kalender-Termin: Nur den holt launchd
    /// nach dem Aufwachen sofort nach (`StartInterval` nicht, siehe `man launchd.plist`).
    static func daemonPlist(_ c: Config) -> Data {
        let plist: [String: Any] = [
            "Label": daemonLabel,
            "ProgramArguments": ["/bin/bash", scriptPath],
            "RunAtLoad": true,
            "StartInterval": 60,
            "StartCalendarInterval": ["Hour": c.begin / 60, "Minute": c.begin % 60],
            "ProcessType": "Background",
        ]
        return (try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)) ?? Data()
    }

    /// LaunchAgent des Nutzers: öffnet Uni-Sheets zum Beginn unsichtbar im Hintergrund.
    static func agentPlist(appPath: String, startMinutes: Int) -> Data {
        let plist: [String: Any] = [
            "Label": agentLabel,
            "ProgramArguments": ["/usr/bin/open", "-g", "-j", "-a", appPath, "--args", launchArgument],
            "StartCalendarInterval": ["Hour": startMinutes / 60, "Minute": startMinutes % 60],
            "ProcessType": "Interactive",
        ]
        return (try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)) ?? Data()
    }

    static func parseAgent(_ data: Data) -> (appPath: String, startMinutes: Int)? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let args = plist["ProgramArguments"] as? [String], let i = args.firstIndex(of: "-a"), i + 1 < args.count,
              let cal = plist["StartCalendarInterval"] as? [String: Any],
              let h = cal["Hour"] as? Int, let m = cal["Minute"] as? Int else { return nil }
        return (args[i + 1], h * 60 + m)
    }

    // MARK: Admin-Befehle

    /// Einrichten bzw. Aktualisieren (läuft als root). Dateiinhalte kommen als Base64 (nur `A–Z a–z 0–9 + / =`),
    /// es gibt keine Zwischendateien, die jemand austauschen könnte.
    static func installCommand(config: Config, uid: UInt32) -> String? {
        guard let script = guardScript(config) else { return nil }
        let s = Data(script.utf8).base64EncodedString(), p = daemonPlist(config).base64EncodedString()
        return [
            "set -e",
            "P='\(supportDir)'",
            "D='\(dir)'",
            // Vorher angelegte Verknüpfungen entfernen, damit root nichts außerhalb dieses Ordners anfasst.
            "if [ -L \"$P\" ]; then rm -f \"$P\"; fi",
            "mkdir -p \"$P\"",
            "chown root:wheel \"$P\"",
            "chmod 755 \"$P\"",
            "if [ -L \"$D\" ]; then rm -f \"$D\"; fi",
            "mkdir -p \"$D\"",
            "chown root:wheel \"$D\"",
            "chmod 755 \"$D\"",
            "rm -f \"$D/nightwake.sh\"",
            "echo '\(s)' | base64 -D > \"$D/nightwake.sh\"",
            "chown root:wheel \"$D/nightwake.sh\"",
            "chmod 755 \"$D/nightwake.sh\"",
            "if [ -L \"$D/Signal\" ]; then rm -f \"$D/Signal\"; fi",
            "mkdir -p \"$D/Signal\"",
            "chown \(uid) \"$D/Signal\"",
            "chmod 755 \"$D/Signal\"",
            "rm -f '\(daemonPlistPath)'",
            "echo '\(p)' | base64 -D > '\(daemonPlistPath)'",
            "chown root:wheel '\(daemonPlistPath)'",
            "chmod 644 '\(daemonPlistPath)'",
            "launchctl bootout system/\(daemonLabel) >/dev/null 2>&1 || true",
            // `bootout` endet manchmal erst kurz danach; dann klappt der zweite Versuch.
            "launchctl bootstrap system '\(daemonPlistPath)' || { sleep 2; launchctl bootstrap system '\(daemonPlistPath)'; }",
        ].joined(separator: "; ")
    }

    /// Vollständig entfernen: Wächter stoppen, Ruhezustand erlauben, geplantes Wecken löschen, Dateien weg.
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

    // MARK: Status

    enum Status: Equatable, Sendable {
        case notInstalled
        /// Systemteile vorhanden, aber Uhrzeit oder App-Pfad weichen ab → „Aktualisieren“.
        case outdated
        case current
    }

    /// `installedScript`/`agent`: aktuelle Dateien (nil = fehlt). Weicht nur der LaunchAgent ab, kann die App ihn ohne Admin erneuern.
    static func status(installedScript: String?, agent: Data?, expected: Config, appPath: String) -> Status {
        guard let installedScript else { return .notInstalled }
        guard parseConfig(script: installedScript) == expected,
              let a = agent.flatMap(parseAgent), a.appPath == appPath, a.startMinutes == expected.start else { return .outdated }
        return .current
    }

    /// Braucht nur der LaunchAgent eine Erneuerung (ohne Admin-Abfrage)?
    static func onlyAgentOutdated(installedScript: String?, expected: Config) -> Bool {
        installedScript.flatMap(parseConfig) == expected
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
