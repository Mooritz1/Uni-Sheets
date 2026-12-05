import AppKit
import SwiftUI

/// App-Einstellungen (auch über ⌘, erreichbar).
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Erscheinungsbild") {
                Picker("Modus", selection: $model.settings.appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Akzentfarbe", selection: $model.settings.accent) {
                    ForEach(AccentChoice.allCases) { choice in
                        Label {
                            Text(choice.label)
                        } icon: {
                            Circle().fill(Theme.accentColor(choice)).frame(width: 10, height: 10)
                        }
                        .tag(choice)
                    }
                }
                Picker("Kontrast", selection: $model.settings.contrast) {
                    ForEach(ContrastLevel.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Glow-Intensität") {
                    Slider(value: $model.settings.glowIntensity, in: 0...1)
                        .frame(maxWidth: 220)
                }
                Toggle("Animationen reduzieren", isOn: $model.settings.reduceMotion)
            }

            Section("Start") {
                Picker("Startbildschirm", selection: $model.settings.startScreen) {
                    Text("Start-Canvas").tag(StartScreen.canvas)
                    Text("Zuletzt geöffnet").tag(StartScreen.lastOpened)
                    ForEach(startCandidates) { node in
                        Text(node.title).tag(StartScreen.node(node.id))
                    }
                }
            }

            Section("Unterlagen & Analyse") {
                Toggle("Neue Dateien automatisch erkennen und analysieren", isOn: $model.settings.liveSyncEnabled)
                Toggle("Apple Intelligence (lokal) zur Verfeinerung nutzen", isOn: $model.settings.useLocalAIIfAvailable)
                    .disabled(!LocalAIAvailability.isFoundationModelsAvailable)
                    .help(LocalAIAvailability.isFoundationModelsAvailable
                          ? "Optional. Uni-Sheets funktioniert ohne KI vollständig."
                          : "Auf diesem Mac nicht verfügbar. Die Analyse läuft vollständig offline ohne KI.")
                LabeledContent("Datenordner") {
                    Button("Im Finder zeigen") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.paths.base])
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    /// Semester und Module als mögliche Startbildschirme.
    private var startCandidates: [BubbleNode] {
        model.graph.allNodes
            .filter { $0.kind == .semester || $0.kind == .module }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}
