import AppKit
import SwiftUI

/// Bereiche der Einstellungen. Der zuletzt gewählte wird in `AppSettings.settingsTab` gemerkt.
/// Spiegel: `SETTINGS_TABS` in `windows/src/renderer/views/SettingsView.tsx`.
enum SettingsTab: String, CaseIterable, Identifiable {
    case general, appearance, ai, data, privacy

    var id: String { rawValue }
    var label: String {
        switch self {
        case .general: "Allgemein"
        case .appearance: "Darstellung"
        case .ai: "Lokale KI"
        case .data: "Daten"
        case .privacy: "Datenschutz"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .ai: "sparkles"
        case .data: "externaldrive"
        case .privacy: "hand.raised"
        }
    }
}

/// App-Einstellungen in Tabs (auch über ⌘, erreichbar).
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmDetach = false
    @State private var confirmReset = false

    private var tab: SettingsTab {
        model.settings.settingsTab.flatMap(SettingsTab.init(rawValue:)) ?? .general
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.s) {
            SettingsTabBar(selection: Binding(
                get: { tab },
                set: { model.settings.settingsTab = $0.rawValue }
            ))
            .padding(.horizontal, Theme.Spacing.m)
            Group {
                switch tab {
                case .general: generalTab
                case .appearance: appearanceTab
                case .ai: LocalAISettingsTab()
                case .data: dataTab
                case .privacy: privacyTab
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .confirmationDialog(ResetTexts.detachTitle, isPresented: $confirmDetach, titleVisibility: .visible) {
            Button(ResetTexts.detachButton) {
                if let node = linkedDocuments { model.detachFolder(node.id) }
            }
        } message: {
            Text(ResetTexts.detachMessage(linkedDocuments?.title ?? "Uni-Ordner"))
        }
        .confirmationDialog(ResetTexts.resetTitle, isPresented: $confirmReset, titleVisibility: .visible) {
            Button(ResetTexts.resetButton, role: .destructive) { model.resetApp() }
        } message: {
            Text(ResetTexts.resetMessage)
        }
    }

    // MARK: Allgemein

    private var generalTab: some View {
        @Bindable var model = model
        return Form {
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
                AnalyzeAllRow()
                LabeledContent {
                    Button("Lokale KI …") { model.settings.settingsTab = SettingsTab.ai.rawValue }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ausführliche Auswertung mit KI")
                        Text("Optional. Verbessert Zusammenfassungen, Stichpunkte und Karteikarten, auch für Scans und Bilder.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Datenordner") {
                    Button("Im Finder zeigen") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.paths.base])
                    }
                }
            }
        }
    }

    // MARK: Darstellung

    private var appearanceTab: some View {
        @Bindable var model = model
        return Form {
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
                LabeledContent("Halo-Intensität") {
                    HStack(spacing: Theme.Spacing.s) {
                        Slider(value: $model.settings.glowIntensity, in: 0...1)
                            .frame(maxWidth: 200)
                        Text("Aa")
                            .font(.system(size: 15, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                            .glassCapsule()
                            .softHalo()
                            .accessibilityHidden(true)
                    }
                }
                .help("Stärke des weichen Schatten-Halos um Titel und Bubbles. 0 = aus.")
            }

            Section("Start-Canvas & Bewegung") {
                Toggle("Bubbles schweben leicht", isOn: $model.settings.canvasIdleMotion)
                    .disabled(model.settings.reduceMotion)
                Toggle("Sammel-Bubble „Dateien“ zeigen", isOn: $model.settings.canvasShowsLooseFiles)
                Toggle("Animationen reduzieren", isOn: $model.settings.reduceMotion)
                LabeledContent("Anordnung") {
                    Button("Alle Positionen zurücksetzen") { model.resetCanvasLayout() }
                }
            }

            Section("Bubbles") {
                Toggle("Dateiendungen ausblenden", isOn: $model.settings.hideFileExtensions)
                    .help("Zeigt „Skript“ statt „Skript.pdf“ in Bubbles. Nur die Anzeige ändert sich, Dateien bleiben unberührt; umbenannte Bubbles bleiben, wie sie sind.")
                Toggle("Vor „Aus Uni-Sheets entfernen“ nachfragen", isOn: $model.settings.confirmBubbleRemoval)
                    .help("Entfernte Bubbles lassen sich per Rechtsklick auf freie Fläche wiederholen. Dateien im Finder bleiben immer unberührt.")
            }
        }
    }

    // MARK: Daten

    private var dataTab: some View {
        Form {
            Section("Übertragen (macOS ⇄ Windows)") {
                LabeledContent {
                    Button("Exportieren …") { Task { await model.exportTransfer() } }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Aufbau exportieren")
                        Text("Speichert Bubble-Struktur, Lernstand, Planung, Klausurtermine und Einstellungen in einer kompakten .unisheets-Datei (ohne Pfade und ohne Dateiinhalte). Die Datei enthält deine Modulnamen: nur selbst weitergeben.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent {
                    Button("Importieren …") { Task { await model.importTransfer() } }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Aufbau importieren")
                        Text("Liest eine .unisheets-Datei von macOS oder Windows. Du wählst die passenden Ordner auf diesem Mac, vorher wird eine Sicherung angelegt.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Zurücksetzen") {
                LabeledContent {
                    Button("Trennen …") { confirmDetach = true }
                        .disabled(linkedDocuments == nil)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Uni-Ordner trennen")
                        Text("Löst die Verknüpfung. Analysen und Lernstand bleiben gespeichert und sind beim erneuten Verknüpfen wieder da.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent {
                    Button("Zurücksetzen …", role: .destructive) { confirmReset = true }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("App komplett zurücksetzen")
                        Text("Löscht alle Daten von Uni-Sheets auf diesem Mac und startet neu. Deine Dateien bleiben unverändert.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: Datenschutz & Feedback

    private var privacyTab: some View {
        @Bindable var model = model
        return Form {
            Section("Datenschutz & Fehlerberichte") {
                Toggle("Bei Fehlern nach einem anonymen Bericht fragen", isOn: $model.settings.askToReportErrors)
                    .help("Es wird nie automatisch etwas gesendet. Berichte enthalten keine Pfade, Dateinamen oder Modulnamen.")
                Text("Alle Daten bleiben lokal auf deinem Mac. Auch die optionale KI läuft nur auf diesem Rechner.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Feedback") {
                LabeledContent {
                    Button("Vorschlagen …") {
                        if let url = URL(string: "https://github.com/Mooritz1/Uni-Sheets/issues/new?template=verbesserungsvorschlag.yml") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Verbesserung vorschlagen")
                        Text("Öffnet das GitHub-Formular im Browser. Es wird nichts automatisch gesendet oder vorausgefüllt. Bitte keine persönlichen Daten eintragen (öffentliches Repository).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// Die Haupt-Bubble, sofern sie (oder ihre erzeugten Unter-Bubbles) mit einem Uni-Ordner verknüpft ist.
    private var linkedDocuments: BubbleNode? {
        guard let node = model.graph.systemNode(.documents), !model.graph.detachableBookmarks(node.id).isEmpty else { return nil }
        return node
    }

    /// Semester und Module als mögliche Startbildschirme.
    private var startCandidates: [BubbleNode] {
        model.graph.allNodes
            .filter { $0.kind == .semester || $0.kind == .module }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}

/// Button „Alle Dateien analysieren“ mit Fortschritt. Läuft vollständig lokal (kein Netz, keine KI nötig).
private struct AnalyzeAllRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let progress = model.analysis.overallProgress
        let busy = progress.pendingModules > 0
        LabeledContent {
            Button(busy ? "Analyse läuft …" : "Alle Dateien analysieren") {
                model.analysis.analyzeEverything()
            }
            .disabled(busy)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Gesamte Analyse")
                Text(busy
                     ? "\(progress.pendingModules) Modul(e) offen" + (progress.total > 0 ? " · \(progress.completed)/\(progress.total) Dateien im aktuellen Lauf" : "")
                     : "Analysiert neue und geänderte Dateien aller Module – nur auf diesem Mac, ohne Internet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Tab-Leiste der Einstellungen im Glas-Stil: Symbol + Name, gewählter Tab hervorgehoben.
private struct SettingsTabBar: View {
    @Binding var selection: SettingsTab
    @Namespace private var highlight

    var body: some View {
        HStack(spacing: 2) {
            ForEach(SettingsTab.allCases) { tab in
                Button {
                    withAnimation(Theme.Motion.hover) { selection = tab }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 15, weight: .medium))
                            .frame(height: 18)
                        Text(tab.label)
                            .font(.caption)
                            .lineLimit(1)
                    }
                    .foregroundStyle(selection == tab ? Color.primary : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background {
                        if selection == tab {
                            RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                                .fill(Color.primary.opacity(0.07))
                                .matchedGeometryEffect(id: "tab", in: highlight)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        .padding(4)
        .glassSurface(RoundedRectangle(cornerRadius: Theme.Radius.control + 4, style: .continuous))
        .frame(maxWidth: 560)
    }
}
