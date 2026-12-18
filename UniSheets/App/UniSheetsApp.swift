import SwiftUI

@main
struct UniSheetsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        appDelegate.model = model
    }

    var body: some Scene {
        WindowGroup("Uni-Sheets", id: "main") {
            RootView()
                .environment(model)
                .task {
                    if let load = appDelegate.nightLoad { await load.value } else { await model.load() }
                }
        }
        .defaultSize(width: 1280, height: 820)
        .windowToolbarStyle(.unifiedCompact(showsTitle: false))
        .commands {
            CommandGroup(after: .sidebar) {
                Button("Zurück") { model.goBack() }
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled(!model.canGoBack)
                Button("Start-Canvas") { model.goHome() }
                    .keyboardShortcut("0", modifiers: [.command, .shift])
            }
            CommandMenu("Timer") {
                Button(model.timer.status == .running ? "Pausieren" : "Starten") { model.timer.toggle() }
                    .keyboardShortcut("t", modifiers: [.command, .option])
                Button("Phase überspringen") { model.timer.skip() }
                    .keyboardShortcut("s", modifiers: [.command, .option])
                Button("Zurücksetzen") { model.timer.reset() }
            }
        }

        Settings {
            SettingsView()
                .environment(model)
                .padding(.top, Theme.Spacing.m)
                .frame(width: 620, height: 640)
        }
    }
}

/// Sichert ausstehende Änderungen beim Beenden.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?
    /// Für den Nachtlauf gestartet: Laden hängt nicht daran, dass ein Fenster erscheint.
    private(set) var nightLoad: Task<Void, Never>?

    func applicationWillFinishLaunching(_ notification: Notification) {
        if NightRun.isLaunch, let model { nightLoad = Task { await model.load() } }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        CaretFix.install()
        if NightRun.isLaunch { NSApp.hide(nil) }
    }

    /// Der Nutzer hat die unsichtbar gestartete App selbst geöffnet: nach dem Nachtlauf nicht beenden.
    func applicationDidBecomeActive(_ notification: Notification) {
        model?.nightRun?.quitWhenDone = false
    }

    /// Läuft Uni-Sheets beim Beginn des Nachtlaufs schon, „öffnet“ der LaunchAgent es erneut: dann kein Fenster zeigen.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard let schedule = model?.settings.localAI.schedule, schedule.enabled, schedule.wake.enabled, !sender.isActive else { return true }
        let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return (now.hour ?? 0) * 60 + (now.minute ?? 0) != schedule.startMinutes
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        Task {
            await model.flush()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Das Schließen des Fensters beendet die App nicht (Moritz, 2026-12-09); Beenden über ⌘Q.
    /// Ein Klick auf das Dock-Symbol öffnet das Fenster wieder (SwiftUI-`WindowGroup`).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
