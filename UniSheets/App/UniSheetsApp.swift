import SwiftUI

@main
struct UniSheetsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("Uni-Sheets", id: "main") {
            RootView()
                .environment(model)
                .task {
                    appDelegate.model = model
                    await model.load()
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

    func applicationDidFinishLaunching(_ notification: Notification) {
        CaretFix.install()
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
