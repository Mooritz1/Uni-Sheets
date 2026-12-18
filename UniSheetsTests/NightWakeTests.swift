import Foundation
import Synchronization
import Testing
@testable import UniSheets

/// Spiegelt `windows/tests/night-wake.test.ts`. Nichts hier ändert das System: `pmset` und `date` sind Attrappen, alle Pfade temporär.
@MainActor
struct NightWakeTests {
    private func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "nightwake-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    private func run(_ tool: String, _ args: [String], env: [String: String]? = nil) throws -> (code: Int32, output: String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        if let env { p.environment = env }
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private func schedule(_ start: Int, _ end: Int, lead: Int = 0) -> AISchedule {
        var s = AISchedule()
        s.enabled = true
        s.startMinutes = start
        s.endMinutes = end
        s.wake.leadMinutes = lead
        return s
    }

    // MARK: Uhrzeiten und Texte

    @Test func wakeTimeCrossesMidnight() {
        #expect(NightWake.beginMinutes(start: 60, lead: 0) == 58)
        #expect(NightWake.beginMinutes(start: 1, lead: 0) == 1_439)
        #expect(NightWake.beginMinutes(start: 60, lead: 180) == 1_320)
    }

    @Test func settingsDecodeDefensively() throws {
        let s = try JSONDecoder().decode(AISchedule.self, from: Data(#"{"enabled":true,"wake":{"enabled":true,"leadMinutes":7}}"#.utf8))
        #expect(s.wake.enabled && s.wake.leadMinutes == 0)
        #expect(try JSONDecoder().decode(AISchedule.self, from: Data("{}".utf8)).wake == NightWakeSettings())
    }

    @Test func generatedFilesAreValid() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let config = NightWake.config(for: schedule(1_320, 360))
        let script = try #require(NightWake.guardScript(config))
        let file = dir.appending(path: "nightwake.sh")
        try script.write(to: file, atomically: true, encoding: .utf8)
        #expect(try run("/bin/bash", ["-n", file.path]).code == 0)
        #expect(NightWake.parseConfig(script: script) == config)
        #expect(NightWake.guardScript(.init(start: 1_440, end: 0, begin: 0)) == nil)

        let odd = "/Applications/Uni & \"Sheets\" <1>.app"
        for (name, data) in [("daemon", NightWake.daemonPlist(config)), ("agent", NightWake.agentPlist(appPath: odd, startMinutes: 1_320))] {
            let plist = dir.appending(path: "\(name).plist")
            try data.write(to: plist)
            #expect(try run("/usr/bin/plutil", ["-lint", plist.path]).code == 0)
        }
        let agent = try #require(NightWake.parseAgent(NightWake.agentPlist(appPath: odd, startMinutes: 1_325)))
        #expect(agent.appPath == odd && agent.startMinutes == 1_325)
    }

    @Test func adminCommandsAreValidShellAndAppleScript() throws {
        let config = NightWake.config(for: schedule(60, 420))
        let install = try #require(NightWake.installCommand(config: config, uid: 501))
        for command in [install, NightWake.uninstallCommand] {
            #expect(try run("/bin/sh", ["-n", "-c", command]).code == 0)
            var error: NSDictionary?
            // Nur übersetzen, nie ausführen.
            #expect(NSAppleScript(source: NightWake.appleScript(shell: command))?.compileAndReturnError(&error) == true, "\(String(describing: error))")
        }
        #expect(NightWake.appleScript(shell: #"a "b" \c"#) == #"do shell script "a \"b\" \\c" with administrator privileges"#)
        // Der eingebettete Wächter kommt unverändert an.
        let match = try #require(install.firstMatch(of: /echo '([A-Za-z0-9+\/=]+)'/))
        #expect(Data(base64Encoded: String(match.1)).map { String(decoding: $0, as: UTF8.self) } == NightWake.guardScript(config))
    }

    @Test func statusDetectsChanges() throws {
        let s = schedule(60, 420), config = NightWake.config(for: s)
        let script = NightWake.guardScript(config), app = "/Applications/Uni-Sheets.app"
        let agent = NightWake.agentPlist(appPath: app, startMinutes: 60)
        #expect(NightWake.status(installedScript: nil, agent: nil, expected: config, appPath: app) == .notInstalled)
        #expect(NightWake.status(installedScript: script, agent: agent, expected: config, appPath: app) == .current)
        #expect(NightWake.status(installedScript: script, agent: agent, expected: NightWake.config(for: schedule(60, 360)), appPath: app) == .outdated)
        #expect(NightWake.status(installedScript: script, agent: nil, expected: config, appPath: app) == .outdated)
        #expect(NightWake.status(installedScript: script, agent: agent, expected: config, appPath: "/tmp/x.app") == .outdated)
    }

    // MARK: Einrichten

    @Test func installerAsksForAdminOnlyWhenNeeded() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        final class Calls { var admin: [String] = []; var launchctl: [[String]] = [] }
        let calls = Calls(), s = schedule(60, 420)
        var installer = NightWakeInstaller(scriptFile: dir.appending(path: "nightwake.sh"), armedFile: dir.appending(path: "armed"),
                                           agentFile: dir.appending(path: "Agents/a.plist"), appPath: "/Applications/Uni-Sheets.app", uid: 501,
                                           runAdmin: { calls.admin.append($0) }, launchctl: { calls.launchctl.append($0) })
        try installer.install(s)
        #expect(calls.admin.count == 1)
        #expect(calls.launchctl.map { $0[0] } == ["bootout", "bootstrap"])
        func writeScript() throws {
            try NightWake.guardScript(NightWake.config(for: s, app: installer.appPath))!.write(to: installer.scriptFile, atomically: true, encoding: .utf8)
        }
        try writeScript()
        #expect(installer.status(for: s) == .current)
        // Nur der LaunchAgent fehlt: ohne Passwort.
        try FileManager.default.removeItem(at: installer.agentFile)
        #expect(installer.status(for: s) == .outdated)
        try installer.install(s)
        #expect(calls.admin.count == 1 && installer.status(for: s) == .current)
        // Anderer App-Pfad: Der Wächter muss ihn kennen, sonst hielte er die App für gelöscht.
        installer.appPath = "/Applications/Neu.app"
        #expect(installer.status(for: s) == .outdated)
        try installer.install(s)
        try writeScript()
        #expect(calls.admin.count == 2 && installer.status(for: s) == .current)
        try installer.install(schedule(90, 420))
        #expect(calls.admin.count == 3)
        // Abgebrochene Passwort-Abfrage: nichts geändert.
        let before = try Data(contentsOf: installer.agentFile)
        installer.runAdmin = { _ in throw NightWakeInstaller.Failure(errorDescription: "Abgebrochen", cancelled: true) }
        #expect(throws: NightWakeInstaller.Failure.self) { try installer.install(schedule(120, 420)) }
        #expect(throws: NightWakeInstaller.Failure.self) { try installer.uninstall() }
        #expect(try Data(contentsOf: installer.agentFile) == before)
        installer.runAdmin = { calls.admin.append($0) }
        try installer.uninstall()
        #expect(calls.admin.last == NightWake.uninstallCommand && !FileManager.default.fileExists(atPath: installer.agentFile.path))
    }

    // MARK: Wächter-Skript mit Attrappen

    /// Führt den echten Wächter mit falschem `pmset` und falscher Uhr aus.
    private struct Guard {
        let dir: URL
        let script: URL
        var exists: (String) -> Bool { { FileManager.default.fileExists(atPath: dir.appending(path: $0).path) } }
        func signal(_ name: String) { FileManager.default.createFile(atPath: dir.appending(path: "Signal/\(name)").path, contents: nil) }
    }

    private func makeGuard(_ s: AISchedule, app: String = Bundle.main.bundlePath) throws -> Guard {
        let dir = try tempDir(), bin = dir.appending(path: "bin")
        for sub in ["bin", "Signal"] { try FileManager.default.createDirectory(at: dir.appending(path: sub), withIntermediateDirectories: true) }
        let tools = [
            "pmset": """
            #!/bin/bash
            case "$*" in
              "-g batt") echo "Now drawing from '$FAKE_POWER'";;
              "-g") echo " SleepDisabled		$FAKE_DISABLED";;
              *) echo "$*" >> "$FAKE_CALLS";;
            esac
            """,
            "ioreg": """
            #!/bin/bash
            echo '"AppleClamshellState" = '"$FAKE_LID"
            echo '"AppleClamshellCausesSleep" = '"$FAKE_LID_SLEEPS"
            """,
            "date": """
            #!/bin/bash
            case "$*" in
              +%H) echo "${FAKE_TIME%:*}";;
              +%M) echo "${FAKE_TIME#*:}";;
              "+%m/%d/%y") echo "12/17/26";;
              "-v+1d +%m/%d/%y") echo "12/18/26";;
              *) echo "2026-12-17 $FAKE_TIME:00";;
            esac
            """,
            "launchctl": "#!/bin/bash\necho \"launchctl $*\" >> \"$FAKE_CALLS\"\n",
        ]
        for (name, text) in tools {
            let file = bin.appending(path: name)
            try text.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        let script = dir.appending(path: "nightwake.sh")
        try #require(NightWake.guardScript(NightWake.config(for: s, app: app))).write(to: script, atomically: true, encoding: .utf8)
        return Guard(dir: dir, script: script)
    }

    /// Ein Durchgang; liefert die verändernden `pmset`-Aufrufe.
    private func tick(_ g: Guard, _ time: String, power: String = "AC Power", disabled: String = "0", lid: String = "No", lidSleeps: String = "Yes", args: [String] = []) throws -> [String] {
        let calls = g.dir.appending(path: "calls")
        try? FileManager.default.removeItem(at: calls)
        let result = try run("/bin/bash", [g.script.path] + args, env: [
            "UNISHEETS_NIGHTWAKE_DIR": g.dir.path, "UNISHEETS_NIGHTWAKE_PLIST": g.dir.appending(path: "daemon.plist").path, "UNISHEETS_NIGHTWAKE_PATH": "\(g.dir.path)/bin:/usr/bin:/bin",
            "FAKE_TIME": time, "FAKE_POWER": power, "FAKE_DISABLED": disabled, "FAKE_LID": lid, "FAKE_LID_SLEEPS": lidSleeps, "FAKE_CALLS": calls.path,
        ])
        #expect(result.code == 0 && result.output.isEmpty, "\(result.output)")
        return ((try? String(contentsOf: calls, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    @Test func guardKeepsAwakeOnlyDuringRun() throws {
        let g = try makeGuard(schedule(60, 420))
        defer { try? FileManager.default.removeItem(at: g.dir) }
        // Vor dem Zeitraum: nur das Wecken planen, und das nur einmal.
        #expect(try tick(g, "00:08") == ["schedule wake 12/17/26 00:58:00"])
        #expect(try tick(g, "00:09").isEmpty)
        // Geweckt: nächste Nacht planen und wach bleiben (einmal setzen).
        #expect(try tick(g, "00:58") == ["schedule cancel wake 12/17/26 00:58:00", "schedule wake 12/18/26 00:58:00", "-a disablesleep 1"])
        g.signal("started")
        #expect(try tick(g, "00:59").isEmpty)
        #expect(try tick(g, "03:30").isEmpty)
        // Fertig: Ruhezustand sofort wieder erlauben, danach Ruhe.
        g.signal("done")
        #expect(try tick(g, "03:31") == ["-a disablesleep 0"])
        #expect(try tick(g, "03:32").isEmpty)
        // Nach dem Zeitraum sind die Signale weg, damit die nächste Nacht sauber beginnt.
        #expect(try tick(g, "07:00").isEmpty)
        #expect(!g.exists("Signal/done") && !g.exists("Signal/started") && !g.exists("sleep-disabled"))
    }

    @Test func guardStopsOnBatteryAtEndAndWithoutApp() throws {
        let g = try makeGuard(schedule(60, 420))
        defer { try? FileManager.default.removeItem(at: g.dir) }
        _ = try tick(g, "00:10")
        #expect(!(try tick(g, "01:00", power: "Battery Power").contains("-a disablesleep 1")))
        #expect(try tick(g, "01:01").contains("-a disablesleep 1"))
        #expect(try tick(g, "01:02", power: "Battery Power") == ["-a disablesleep 0"])
        // Uni-Sheets startet nicht: nach 20 Minuten aufgeben.
        #expect(try tick(g, "01:03") == ["-a disablesleep 1"])
        #expect(try tick(g, "01:20").isEmpty)
        #expect(try tick(g, "01:21") == ["-a disablesleep 0"])
        // Zeitraum zu Ende, obwohl nie „fertig“ kam.
        g.signal("started")
        #expect(try tick(g, "06:59") == ["-a disablesleep 1"])
        #expect(try tick(g, "07:00") == ["-a disablesleep 0"])
    }

    /// Zugeklappt geweckt: Nach dem Lauf kommt kein Zuklapp-Ereignis mehr, der Wächter legt den Mac selbst schlafen.
    @Test func guardSendsClosedMacToSleep() throws {
        let g = try makeGuard(schedule(60, 420))
        defer { try? FileManager.default.removeItem(at: g.dir) }
        #expect(try tick(g, "01:00", lid: "Yes").last == "-a disablesleep 1")
        #expect(try tick(g, "01:01", power: "Battery Power", lid: "Yes") == ["-a disablesleep 0", "sleepnow"])
        #expect(try tick(g, "01:02", power: "Battery Power", lid: "Yes").isEmpty)
        #expect(try tick(g, "01:03", lid: "Yes") == ["-a disablesleep 1"])
        g.signal("done")
        // Mit externem Bildschirm arbeitet vielleicht jemand am zugeklappten Mac.
        #expect(try tick(g, "01:04", lid: "Yes", lidSleeps: "No") == ["-a disablesleep 0"])
    }

    @Test func guardRespectsOwnSettingAndCleansUp() throws {
        let g = try makeGuard(schedule(1_320, 360, lead: 60))
        defer { try? FileManager.default.removeItem(at: g.dir) }
        // Ruhezustand hat der Nutzer selbst abgeschaltet: nicht anfassen, auch nicht beim Entfernen.
        #expect(try tick(g, "21:30", disabled: "1") == ["schedule wake 12/18/26 21:00:00"])
        #expect(try tick(g, "06:00", disabled: "1") == ["schedule cancel wake 12/18/26 21:00:00", "schedule wake 12/17/26 21:00:00"])
        // Über Mitternacht und mit Vorlauf wach.
        #expect(try tick(g, "21:00").contains("-a disablesleep 1"))
        #expect(try tick(g, "00:00", args: ["uninstall"]) == ["-a disablesleep 0", "schedule cancel wake 12/18/26 21:00:00"])
        #expect(!g.exists("armed-wake") && !g.exists("sleep-disabled"))
    }

    /// App gelöscht: nicht mehr wecken, kurz gefehlt (Update) zählt nicht, nach einem Tag verschwindet der Wächter.
    @Test func guardRemovesItselfWhenAppIsGone() throws {
        let app = try tempDir().appending(path: "Uni ' Sheets.app")
        let g = try makeGuard(schedule(60, 420), app: app.path)
        defer { try? FileManager.default.removeItem(at: g.dir); try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        #expect(try tick(g, "01:00").contains("-a disablesleep 1"))
        try FileManager.default.removeItem(at: app)
        #expect(try tick(g, "01:01") == ["-a disablesleep 0", "schedule cancel wake 12/18/26 00:58:00"])
        #expect(try tick(g, "01:02").isEmpty && g.exists("app-missing"))
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        #expect(try tick(g, "01:03").contains("-a disablesleep 1") && !g.exists("app-missing"))
        try FileManager.default.removeItem(at: app)
        _ = try tick(g, "01:04")
        FileManager.default.createFile(atPath: g.dir.appending(path: "daemon.plist").path, contents: nil)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -90_000)], ofItemAtPath: g.dir.appending(path: "app-missing").path)
        _ = try tick(g, "01:05")
        #expect(!FileManager.default.fileExists(atPath: g.dir.path))
    }

    // MARK: Protokoll

    @Test func logShowsLastRun() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = NightRunLog(file: dir.appending(path: "Logs/Nachtlauf.log"))
        #expect(log.lastRun().isEmpty)
        for text in ["\(NightRunLog.beginMarker) 1", "Ende", "\(NightRunLog.beginMarker) 2", "Modell", "Ende"] { log.append(text) }
        #expect(log.lastRun().count == 3 && log.lastRun()[0].hasSuffix("beginnt 2"))
    }
}

/// Ladefehler und Ersatzmodell. Spiegelt `windows/tests/night-model.test.ts`.
@MainActor
struct NightModelTests {
    nonisolated static let original = "model requires 18.4 GiB but only 17.3 GiB are available (after 512.0 MiB overhead)"

    @Test func loadErrorsStopTheRun() {
        let e = LocalAIError.server(status: 500, text: Self.original)
        #expect(e.kind == .model && e.outOfMemory)
        #expect(e.message.contains("nötig 18,4 GiB, frei 17,3 GiB"))
        for text in ["model requires more system memory (18.4 GiB) than is available (17.3 GiB)", "insufficient memory"] {
            #expect(LocalAIError.server(status: 500, text: text).outOfMemory)
        }
        for text in ["llama: failed to load model", "Load failed", "unable to load model: /x/blob"] {
            let e = LocalAIError.server(status: 500, text: text)
            #expect(e.kind == .model && !e.outOfMemory)
        }
        #expect(LocalAIError.server(status: 500, text: "unexpected EOF").kind == .server)
        #expect(LocalAIError.server(status: 404, text: "model not found").kind == .model)
    }

    private let gb: Int64 = 1_000_000_000
    private var installed: [InstalledModel] {
        [InstalledModel(name: "qwen3.5:4b", sizeBytes: 3 * gb, parameterSize: "4B"), InstalledModel(name: "qwen3.5:27b", sizeBytes: 17 * gb, parameterSize: "27B"),
         InstalledModel(name: "qwen3.5:9b", sizeBytes: 6 * gb, parameterSize: "9B"), InstalledModel(name: "gpt-oss:120b-cloud", sizeBytes: 384, parameterSize: "120B"),
         InstalledModel(name: "nomic-embed-text", sizeBytes: 5 * gb, parameterSize: "7B"), InstalledModel(name: "text:8b", sizeBytes: 5 * gb, parameterSize: "8B")]
    }
    private var infos: [String: ModelInfo] {
        var out = Dictionary(uniqueKeysWithValues: installed.map { ($0.name, ModelInfo(readable: true, capabilities: ["completion", "vision"])) })
        out["nomic-embed-text"] = ModelInfo(readable: true, capabilities: ["embedding"])
        out["text:8b"] = ModelInfo(readable: true, capabilities: ["completion"])
        return out
    }

    private func check(night: String = "qwen3.5:27b", failing: [String: LocalAIError]) async -> (NightModelCheck.Result, [String]) {
        var probed: [String] = []
        let r = await NightModelCheck.run(night: night, day: "qwen3.5:4b", installed: installed, infos: infos, ramGB: 24) { probed.append($0); return failing[$0] }
        return (r, probed)
    }

    @Test func fallsBackToNextSmallerSuitableModel() async {
        let oom = LocalAIError.server(status: 500, text: Self.original)
        var (r, probed) = await check(failing: [:])
        #expect(r == .init(model: "qwen3.5:27b", notes: []) && probed == ["qwen3.5:27b"])
        (r, probed) = await check(failing: ["qwen3.5:27b": oom])
        #expect(r.model == "qwen3.5:9b" && probed == ["qwen3.5:27b", "qwen3.5:9b"])
        #expect(r.notes[0] == "„qwen3.5:27b“ passt nicht in den Speicher, stattdessen „qwen3.5:9b“ verwendet." && r.notes[1].hasPrefix("Empfehlung"))
        // Cloud-, Einbettungs- und reine Textmodelle kommen nie infrage; zuletzt das Tagesmodell.
        (r, probed) = await check(failing: ["qwen3.5:27b": oom, "qwen3.5:9b": oom])
        #expect(r.model == "qwen3.5:4b" && probed == ["qwen3.5:27b", "qwen3.5:9b", "qwen3.5:4b"])
        (r, _) = await check(failing: ["qwen3.5:27b": oom, "qwen3.5:9b": oom, "qwen3.5:4b": oom])
        #expect(r.model == nil && r.notes[0].contains("Nichts ausgewertet"))
        (r, _) = await check(night: "weg:30b", failing: ["weg:30b": LocalAIError(message: "", kind: .model)])
        #expect(r.notes[0].contains("ist nicht installiert"))
        (r, probed) = await check(failing: ["qwen3.5:27b": LocalAIError(message: "aus", kind: .unreachable)])
        #expect(r.model == nil && probed.count == 1)
    }

    private static func refinedDocument() -> IndexedDocument {
        var d = IndexedDocument(relativePath: "VL1.pdf", fileType: .pdf, fingerprint: FileFingerprint(size: 1, modifiedAt: .distantPast),
                                pageCount: 10, title: "VL1", usedOCR: false, keywords: [], topics: [], analyzedAt: .distantPast)
        d.notes = .empty
        d.notes?.aiRefinedAt = .now
        return d
    }

    @Test func substituteNeverDowngradesBetterResults() {
        var doc = Self.refinedDocument()
        let plan = { (only: String?) in AnalysisCoordinator.NightPlan(model: "qwen3.5:9b", deep: false, cards: false, upgrade: true, upgradeOnlyFrom: only) }
        doc.notes?.aiModel = "qwen3.5:27b"
        #expect(AnalysisCoordinator.needsNightWork(doc, plan(nil)))
        #expect(!AnalysisCoordinator.needsNightWork(doc, plan("qwen3.5:4b")))
        doc.notes?.aiModel = "qwen3.5:4b"
        #expect(AnalysisCoordinator.needsNightWork(doc, plan("qwen3.5:4b")))
        var ai = LocalAISettings()
        ai.model = "qwen3.5:4b"
        ai.nightModel = "qwen3.5:27b"
        #expect(ai.nightRun(override: "qwen3.5:9b").model == "qwen3.5:9b" && ai.nightRun(override: nil).model == "qwen3.5:27b")
    }

    /// Ganzer Weg über HTTP: Modell zu groß → Meldung, Lauf hält nach der ersten Datei an, keine Datei gilt als fehlgeschlagen;
    /// danach findet die Vorabprüfung das kleinere Modell und der Lauf wertet damit aus.
    @Test func runStopsOnLoadErrorAndContinuesWithSubstitute() async throws {
        URLProtocol.registerClass(FakeOllama.self)
        defer { URLProtocol.unregisterClass(FakeOllama.self) }
        let base = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appending(path: "Uni"), moduleURL = root.appending(path: "Inhalt/1. Semester/Regelungstechnik")
        try FileManager.default.createDirectory(at: moduleURL, withIntermediateDirectories: true)
        for name in ["VL1", "VL2"] {
            try TestDocuments.writePDF(to: moduleURL.appending(path: "\(name).pdf"), pages: [[
                TestDocuments.Line(text: "Regelkreis \(name)", size: 26, bold: true),
                TestDocuments.Line(text: "Der Regelkreis vergleicht Sollwert und Istwert und bildet die Regelabweichung."),
            ]])
        }
        let model = AppModel(paths: AppSupportPaths(base: base.appending(path: "Support")))
        await model.load()
        let docs = try #require(model.graph.systemNode(.documents)).id
        await model.link(docs, to: root, autoScan: true)
        model.analysis.enqueueAllModules()
        func until(_ what: String, _ condition: () async -> Bool) async throws {
            for _ in 0..<600 {
                if await condition() { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            Issue.record("Zeitlimit: \(what)")
        }
        try await until("Analyse") { !model.graph.allNodes.filter { $0.kind == .module }.isEmpty && !model.analysis.isBusy }
        let module = try #require(model.graph.allNodes.first { $0.kind == .module })
        func usedModels() async -> [String?] { await model.analysis.loadIndex(for: module.id)?.documents.map { $0.notes?.aiModel } ?? [] }

        var ai = model.settings.localAI
        ai.provider = .ollama
        ai.baseURL = FakeOllama.url
        ai.model = "klein:4b"
        ai.nightModel = "gross:27b"
        ai.schedule.enabled = true
        ai.schedule.prepareCards = false
        ai.schedule.improveKnowledge = false
        // Tagsüber: Das Einschalten wertet beide Dateien mit dem Tagesmodell aus.
        model.settings.localAI = ai
        model.analysis.scheduleAllRefinements()
        try await until("Tagesmodell") { await usedModels() == ["klein:4b", "klein:4b"] && !model.analysis.isBusy }
        model.analysis.runStats = (0, 0)
        FakeOllama.chats.withLock { $0 = [] }
        model.analysis.scheduledRunUntil = .now.addingTimeInterval(3_600)
        model.analysis.scheduleAllRefinements()
        try await until("Lauf angehalten") { model.analysis.aiLastError != nil && !model.analysis.isBusy }
        #expect(FakeOllama.chats.withLock { $0 } == ["gross:27b"])
        #expect(model.analysis.runStats == (0, 0))
        #expect(model.analysis.aiLastError?.contains("passt nicht in den freien Arbeitsspeicher") == true)

        let run = NightRun(paths: model.paths, signalDir: base)
        run.windowBegan()
        // Feste 32 GB: Das Ergebnis darf nicht vom Arbeitsspeicher des Testrechners abhängen (CI-Rechner haben 7 bis 14 GB).
        let chosen = await run.prepareModel(ai, ramGB: 32)
        #expect(chosen == "mittel:9b")
        model.analysis.nightModelOverride = chosen
        model.analysis.scheduleAllRefinements()
        try await until("Ersatzmodell") { await usedModels() == ["mittel:9b", "mittel:9b"] && !model.analysis.isBusy }
        #expect(model.analysis.runStats == (2, 0))
        #expect(model.settings.localAI.nightModel == "gross:27b")
        run.quitWhenDone = false
        run.finished(reason: "Alles ausgewertet", refined: 2, failed: 0, error: nil)
        let lines = run.log.lastRun()
        #expect(lines.contains { $0.contains("„gross:27b“ passt nicht in den Speicher, stattdessen „mittel:9b“ verwendet") })
        #expect(lines.last?.contains("2 Datei(en) ausgewertet, 0 fehlgeschlagen") == true)
        #expect(["started", "done"].allSatisfy { FileManager.default.fileExists(atPath: base.appending(path: $0).path) })
    }
}

/// Ollama-Attrappe für `URLSession.shared` (eigener Port, spricht nie mit dem echten Ollama).
final class FakeOllama: URLProtocol, @unchecked Sendable {
    static let url = "http://127.0.0.1:59321"
    static let chats = Mutex<[String]>([])

    override class func canInit(with request: URLRequest) -> Bool { request.url?.port == 59_321 }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while case let n = stream.read(&buffer, maxLength: buffer.count), n > 0 { body.append(contentsOf: buffer[..<n]) }
            stream.close()
        }
        let name = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["model"] as? String ?? ""
        var status = 200, json: [String: Any] = [:]
        switch request.url?.path {
        case "/api/version": json = ["version": "1"]
        case "/api/tags": json = ["models": [("gross:27b", 17), ("mittel:9b", 6), ("klein:4b", 3)].map { ["name": $0.0, "size": $0.1 * 1_000_000_000] }]
        case "/api/show": json = ["capabilities": ["completion", "vision"]]
        case "/api/chat":
            Self.chats.withLock { $0.append(name) }
            if name == "gross:27b" {
                status = 500
                json = ["error": NightModelTests.original]
            } else {
                json = ["message": ["content": #"{"sections":[],"summaries":[],"overview":"Der Regelkreis vergleicht Sollwert und Istwert und regelt die Abweichung aus.","examFocus":[]}"#]]
            }
        default: break
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: (try? JSONSerialization.data(withJSONObject: json)) ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }
}
