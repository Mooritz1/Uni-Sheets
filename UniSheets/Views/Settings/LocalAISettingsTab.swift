import AppKit
import SwiftUI

/// Tab „Lokale KI“: Anbindung eines lokalen Modells (Ollama oder LM Studio) mit Anleitung in drei Schritten.
/// Vollständig optional; ohne KI arbeitet Uni-Sheets mit der eingebauten Analyse.
/// Spiegel: `windows/src/renderer/views/settings/LocalAITab.tsx`.
struct LocalAISettingsTab: View {
    @Environment(AppModel.self) private var model
    @State private var setup = LocalAISetup.shared
    @State private var customModel = ""
    @State private var confirmRedo = false
    @State private var pendingRun: BatteryRun?
    @State private var showAdvanced = false
    @State private var downloadName = ""
    @State private var confirmDelete: String?

    private var ai: LocalAISettings { model.settings.localAI }
    private var ram: Int { CatalogModel.installedRAMGB }
    private var recommended: CatalogModel { CatalogModel.recommended(forRAMGB: ram) }

    var body: some View {
        @Bindable var model = model
        Form {
            introSection
            Section("Quelle") {
                Picker("KI verwenden", selection: providerBinding) {
                    ForEach(AIProvider.allCases) { Text($0.label).tag($0) }
                }
                statusRow
            }
            switch ai.provider {
            case .off:
                offSection
            case .apple:
                appleSection
            case .ollama, .openAI:
                stepInstall
                stepModel
                stepTest
                if setup.reachable, !(setup.status?.models ?? []).isEmpty { rolesSection }
            }
            if ai.provider != .off {
                featuresSection
                if ai.provider.usesServer { tuningSection }
                runSection
                scheduleSection
                if ai.provider == .ollama, ai.schedule.enabled { MemoryReliefSection() }
            }
            if model.legacyWakeInstalled || (ai.provider.usesServer && ai.schedule.enabled) { NightRunSection() }
            if ai.provider.usesServer, setup.reachable { compareSection }
            if ai.provider == .ollama, setup.reachable {
                manageSection
                ollamaSection
            }
            if ai.provider.usesServer { advancedSection }
            privacySection
        }
        .task(id: "\(ai.provider.rawValue)|\(ai.baseURL)|\(ai.model)") {
            await setup.refresh(ai)
            // Noch kein Modell gewählt, aber eines ist schon installiert: gleich das passende nehmen.
            if ai.provider.usesServer, ai.model.isEmpty, let names = setup.status?.models.map(\.name),
               let pick = CatalogModel.autoChoice(installed: names, recommended: CatalogModel.recommended(forRAMGB: CatalogModel.installedRAMGB).id) {
                model.settings.localAI.model = pick
                return
            }
            // Regelmäßig nachsehen: nach der Installation wird Schritt 1 von selbst grün, und Modelle,
            // die per Terminal (`ollama pull …`) dazukommen oder verschwinden, erscheinen ohne Neustart.
            while !Task.isCancelled, ai.provider.usesServer {
                try? await Task.sleep(for: .seconds(setup.reachable ? 6 : 4))
                guard !Task.isCancelled else { break }
                await setup.refresh(ai, quiet: true)
            }
        }
        .confirmationDialog(confirmDelete.map { "„\($0)“ löschen?" } ?? "", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            Button("Löschen", role: .destructive) {
                if let name = confirmDelete { Task { await setup.delete(name, settings: ai) } }
            }
        } message: {
            Text("Das Modell wird von deinem Mac entfernt und gibt den Speicherplatz frei. Du kannst es jederzeit wieder herunterladen. Bereits erzeugte Zusammenfassungen und Karten bleiben erhalten.")
        }
        .confirmationDialog("Alle Dateien neu mit der KI auswerten?", isPresented: $confirmRedo, titleVisibility: .visible) {
            // Auf Akku steht die Warnung gleich mit in dieser Rückfrage.
            let onBattery = model.aiPower.canOverride
            Button(onBattery ? AIPower.overrideButton : "Neu auswerten", role: onBattery ? .destructive : nil) {
                Task { await model.analysis.startRefinement(redo: true, onBattery: onBattery) }
            }
        } message: {
            Text("Die bisherigen KI-Ergebnisse werden verworfen und im Hintergrund neu erzeugt, z. B. nach einem Modellwechsel. Die eingebaute Analyse und dein Lernstand bleiben unverändert."
                 + (model.aiPower.canOverride ? "\n\nAchtung: " + AIPower.overrideWarning(percent: model.aiPower.state.percent) : ""))
        }
        .modifier(BatteryRunDialog(pending: $pendingRun))
    }

    // MARK: Bindings

    private var providerBinding: Binding<AIProvider> {
        Binding(
            get: { ai.provider },
            set: { provider in
                var next = ai
                // Adresse mitwechseln, solange sie noch auf dem Standard des anderen Programms steht.
                if provider == .openAI, next.baseURL == LocalAISettings.defaultOllamaURL { next.baseURL = LocalAISettings.defaultOpenAIURL }
                if provider == .ollama, next.baseURL == LocalAISettings.defaultOpenAIURL { next.baseURL = LocalAISettings.defaultOllamaURL }
                if provider.usesServer, provider != ai.provider { next.model = "" }
                // Erste Einrichtung eines Servers: alle Funktionen an (Erklärungen waren bei Apple Intelligence optional aus).
                if provider.usesServer, !ai.provider.usesServer { next.explanations = true }
                next.provider = provider
                model.settings.localAI = next
                setup.clearTest()
            }
        )
    }

    private func binding<T>(_ keyPath: WritableKeyPath<LocalAISettings, T>) -> Binding<T> {
        Binding(get: { ai[keyPath: keyPath] }, set: { model.settings.localAI[keyPath: keyPath] = $0 })
    }

    private func choose(_ name: String) {
        guard name != ai.model else { return }
        model.settings.localAI.model = name
        setup.clearTest()
    }

    // MARK: Einleitung und Status

    private var introSection: some View {
        Section {
            HStack(alignment: .top, spacing: Theme.Spacing.s) {
                Image(systemName: "sparkles")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(.secondary)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ausführliche Analyse mit einem lokalen KI-Modell")
                        .font(.headline)
                    Text("Optional. Uni-Sheets funktioniert ohne KI vollständig. Mit einem Modell auf deinem Mac werden Zusammenfassungen, Stichpunkte, Begriffe, Klausur-Schwerpunkte und Karteikarten deutlich besser, auch bei Scans, Fotos, Diagrammen und Formeln. Die schnelle Analyse bleibt zuerst dran, die KI arbeitet danach im Hintergrund.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        LabeledContent("Status") {
            HStack(spacing: 6) {
                if setup.checking {
                    ProgressView().controlSize(.small)
                } else {
                    Circle().fill(statusColor).frame(width: 8, height: 8)
                }
                Text(statusText)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var statusColor: Color {
        switch ai.provider {
        case .off: return .secondary.opacity(0.5)
        case .apple: return LocalAIAvailability.isFoundationModelsAvailable ? .green : .orange
        case .ollama, .openAI:
            if !setup.reachable { return setup.status == nil ? .secondary.opacity(0.5) : .orange }
            return ai.model.isEmpty || !setup.isInstalled(ai.model) ? .yellow : .green
        }
    }

    private var statusText: String {
        switch ai.provider {
        case .off: return "Aus – eingebaute Analyse"
        case .apple: return LocalAIAvailability.isFoundationModelsAvailable ? "Bereit" : "Auf diesem Mac nicht verfügbar"
        case .ollama, .openAI:
            guard let status = setup.status else { return "Prüfe …" }
            guard status.reachable else { return "\(programName) nicht erreichbar" }
            let version = status.version.map { " \($0)" } ?? ""
            if ai.model.isEmpty { return "\(programName)\(version) verbunden · Modell wählen" }
            if !setup.isInstalled(ai.model) { return "\(programName)\(version) verbunden · Modell fehlt" }
            return "Bereit · \(ai.model)"
        }
    }

    private var programName: String { ai.provider == .openAI ? "LM Studio" : "Ollama" }

    // MARK: Aus / Apple

    private var offSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("Die KI ist aus. Uni-Sheets analysiert deine Unterlagen mit dem eingebauten Algorithmus, komplett offline.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Lokale KI einrichten (Ollama)") { providerBinding.wrappedValue = .ollama }
                    .buttonStyle(.accentProminent)
            }
            .padding(.vertical, 2)
        }
    }

    private var appleSection: some View {
        Section("Apple Intelligence") {
            Text(LocalAIAvailability.isFoundationModelsAvailable
                 ? "Nutzt Apples kleines Modell auf deinem Mac. Es verbessert Zusammenfassungen und Erklärungen, versteht aber keine Bilder und erzeugt keine Karteikarten. Für Scans, Diagramme und Karteikarten ist Ollama deutlich stärker."
                 : "Apple Intelligence ist auf diesem Mac nicht verfügbar (ab macOS 26, Apple-Chip, in den Systemeinstellungen eingeschaltet). Wähle Ollama für die ausführliche Analyse.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Stattdessen Ollama einrichten") { providerBinding.wrappedValue = .ollama }
        }
    }

    // MARK: Schritt 1: Programm

    private var stepInstall: some View {
        Section {
            StepHeader(number: 1, title: "\(programName) installieren und öffnen", done: setup.reachable)
            if ai.provider == .ollama {
                Text("Ollama ist ein kostenloses Programm, das KI-Modelle auf deinem Mac ausführt. Nach dem Öffnen sitzt es still in der Menüleiste (Lama-Symbol). Dort siehst du jederzeit, ob es läuft, und kannst es beenden.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    if ollamaAppURL == nil {
                        Button("Ollama herunterladen") { NSWorkspace.shared.open(LocalAILinks.ollamaDownload) }
                            .buttonStyle(.accentProminent)
                    } else if !setup.reachable {
                        Button("Ollama öffnen") { openOllama() }
                            .buttonStyle(.accentProminent)
                    }
                    Button("Erneut prüfen") { Task { await setup.refresh(ai) } }
                    Spacer()
                }
                if ollamaAppURL == nil {
                    CopyableCommand(label: "Oder im Terminal mit Homebrew:", command: "brew install --cask ollama-app")
                }
            } else {
                Text("LM Studio ist ein kostenloses Programm mit eigener Oberfläche. Lade dort ein Modell (z. B. „Qwen 3.5 4B“), öffne links den Bereich „Developer“ und starte den lokalen Server. Er läuft dann auf Port 1234.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("LM Studio herunterladen") { NSWorkspace.shared.open(LocalAILinks.lmStudio) }
                    Button("Erneut prüfen") { Task { await setup.refresh(ai) } }
                    Spacer()
                }
            }
            if let status = setup.status, !status.reachable, let error = status.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var ollamaAppURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.electron.ollama") }

    private func openOllama() {
        guard let url = ollamaAppURL else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
        Task {
            for _ in 0..<10 {
                try? await Task.sleep(for: .seconds(1))
                await setup.refresh(ai, quiet: true)
                if setup.reachable { break }
            }
        }
    }

    // MARK: Schritt 2: Modell

    private var stepModel: some View {
        Section {
            StepHeader(number: 2, title: "Modell wählen", done: !ai.model.isEmpty && setup.isInstalled(ai.model))
            Text("Dein Mac hat \(ram) GB Arbeitsspeicher. Empfohlen: \(recommended.label) (\(recommended.sizeLabel)). Kleine Modelle sind schnell und brauchen wenig Speicher; alle hier genannten verstehen PDFs und Bilder.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if ai.provider == .ollama {
                ForEach(CatalogModel.catalog) { entry in
                    ModelRow(
                        entry: entry,
                        selected: LocalAISetup.sameModel(ai.model, entry.id),
                        installed: setup.isInstalled(entry.id),
                        recommended: entry.id == recommended.id,
                        tooBig: entry.minRAMGB > ram
                    ) { choose(entry.id) }
                }
                let others = (setup.status?.models ?? [])
                    .filter { m in !CatalogModel.catalog.contains { LocalAISetup.sameModel($0.id, m.name) } }
                    .sorted { $0.name < $1.name }
                if !others.isEmpty {
                    Text("Weitere installierte Modelle").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.top, 4)
                    ForEach(others) { m in
                        let a = setup.assessment(m)
                        InstalledChoiceRow(model: m, verdict: a.verdict, note: a.notes.first { $0.level != .good }?.text,
                                           result: setup.benchmarkResult(m.name),
                                           isNew: setup.newlyInstalled.contains(m.name),
                                           selected: LocalAISetup.sameModel(ai.model, m.name)) { choose(m.name) }
                            .disabled(a.verdict == .unusable)
                    }
                }
            } else {
                let models = setup.status?.models ?? []
                if models.isEmpty {
                    Text(setup.reachable ? "In LM Studio ist noch kein Modell geladen." : "Sobald der Server läuft, erscheinen hier deine Modelle.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Picker("Modell", selection: Binding(get: { ai.model }, set: { choose($0) })) {
                        if ai.model.isEmpty { Text("Bitte wählen").tag("") }
                        ForEach(models) { Text($0.name).tag($0.name) }
                    }
                }
            }
            HStack {
                TextField("Anderes Modell, z. B. qwen3.5:9b", text: $customModel)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(useCustom)
                Button("Übernehmen", action: useCustom)
                    .disabled(customModel.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            HStack(spacing: Theme.Spacing.m) {
                Link(destination: LocalAILinks.modelFinder) {
                    Label("Passendes Modell für deinen Rechner finden", systemImage: "arrow.up.right.square")
                }
                Link(destination: LocalAILinks.visionModels) {
                    Label("Modelle mit Bildverständnis", systemImage: "arrow.up.right.square")
                }
                Spacer()
            }
            .font(.caption)
            .help("canirun.ai erkennt im Browser deinen Chip und Arbeitsspeicher und zeigt, welche Modelle flüssig laufen. Für PDFs und Bilder ein Modell mit „Vision“ wählen.")
        }
    }

    // MARK: Modelle je Aufgabe

    /// Vorschlag eines größeren Nachtmodells (nur wenn es noch nicht installiert ist). Laden erst auf Klick.
    @ViewBuilder
    private func nightSuggestion(installed: [String]) -> some View {
        let ram = CatalogModel.installedRAMGB
        let candidates = CatalogModel.nightCatalog.filter { entry in !installed.contains { LocalAISetup.sameModel($0, entry.id) } }
        if let pick = candidates.last(where: { $0.minRAMGB <= ram }) ?? candidates.first(where: { $0.minRAMGB <= ram + 8 }) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Größeres Modell für die Nacht: \(pick.label) (\(pick.sizeLabel))").font(.callout)
                    Text(pick.blurb + " Danach unter „Bestes Modell finden“ vergleichen.").font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Herunterladen") { setup.pull(pick.id, settings: ai) }
                    .controlSize(.small)
                    .disabled(setup.pulling != nil)
            }
        }
    }

    /// Tagsüber, nachts und im Chat darf je ein anderes Modell arbeiten.
    private var rolesSection: some View {
        let installed = (setup.status?.models ?? []).filter { setup.assessment($0).verdict != .unusable }.map(\.name).sorted()
        let rec = setup.recommendation
        return Section {
            if !setup.newlyInstalled.isEmpty {
                HStack(alignment: .firstTextBaseline) {
                    Label("Neu installiert: \(setup.newlyInstalled.joined(separator: ", "))", systemImage: "sparkles")
                        .font(.callout)
                    Spacer()
                    Button("Jetzt testen") {
                        let names = setup.newlyInstalled
                        benchmark(names) { setup.dismissNewModels() }
                    }
                    .controlSize(.small)
                    .disabled(setup.benchmarking != nil || model.aiPower.isLocked)
                    Button { setup.dismissNewModels() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).help("Hinweis ausblenden")
                }
            }
            RolePicker(title: "Tagsüber", subtitle: "Auswertung neuer Dateien im Hintergrund. Ein schnelles Modell hält den Rechner ruhig.",
                       selection: ai.model, sameAsLabel: nil, models: installed, recommended: rec.day) { choose($0) }
            RolePicker(title: "Nachtlauf", subtitle: "Geplanter Durchlauf. Zeit spielt keine Rolle, hier darf das gründlichste Modell arbeiten.",
                       selection: ai.nightModel, sameAsLabel: "Wie tagsüber", models: installed, recommended: rec.night) {
                model.settings.localAI.nightModel = $0
            }
            nightSuggestion(installed: installed)
            if !ai.nightModel.isEmpty, !LocalAISetup.sameModel(ai.nightModel, ai.model), !ai.schedule.enabled {
                Label("Der geplante Durchlauf ist noch aus. Du schaltest ihn unten unter „Geplanter Durchlauf“ ein.", systemImage: "moon.zzz")
                    .font(.caption).foregroundStyle(.secondary)
            }
            RolePicker(title: "Chat und Erklärungen", subtitle: "Fragen im Modul und „Erklären“. Hier zählt eine flüssige Antwort.",
                       selection: ai.chatModel, sameAsLabel: "Wie tagsüber", models: installed, recommended: rec.chat) {
                model.settings.localAI.chatModel = $0
            }
            if setup.benchmarkResults.isEmpty {
                Text("Empfehlungen erscheinen, sobald du unten unter „Bestes Modell finden“ die Modelle verglichen hast.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("Modelle je Aufgabe")
        } footer: {
            Text("Es ist immer nur ein Modell gleichzeitig im Arbeitsspeicher. Wechselt die Aufgabe, lädt Ollama das andere Modell nach (einige Sekunden).")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func useCustom() {
        let name = customModel.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        choose(name)
        customModel = ""
    }

    // MARK: Schritt 3: Laden und testen

    private var stepTest: some View {
        Section {
            StepHeader(number: 3, title: ai.provider == .ollama ? "Herunterladen und testen" : "Testen", done: setup.testResult?.ok == true)
            if ai.model.isEmpty {
                Text("Wähle zuerst ein Modell.").font(.callout).foregroundStyle(.secondary)
            } else if let pulling = setup.pulling {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(pulling): \(setup.pullStatus)").font(.callout)
                        Spacer()
                        Button("Abbrechen") { setup.cancelPull() }
                    }
                    if let f = setup.pullFraction {
                        ProgressView(value: f) {
                            EmptyView()
                        } currentValueLabel: {
                            Text(f.formatted(.percent.precision(.fractionLength(0))))
                        }
                    } else {
                        ProgressView().progressViewStyle(.linear)
                    }
                    Text("Der Download läuft weiter, auch wenn du die Einstellungen schließt. Du kannst Uni-Sheets solange normal nutzen.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else if ai.provider == .ollama, setup.reachable, !setup.isInstalled(ai.model) {
                let size = CatalogModel.catalog.first { LocalAISetup.sameModel($0.id, ai.model) }?.sizeLabel
                HStack {
                    Text("„\(ai.model)“ ist noch nicht auf deinem Mac.").font(.callout)
                    Spacer()
                    Button(size.map { "Herunterladen (\($0))" } ?? "Herunterladen") { setup.pull(ai.model, settings: ai) }
                        .buttonStyle(.accentProminent)
                }
            } else {
                HStack {
                    Text(!setup.reachable ? "Starte zuerst \(programName)."
                         : setup.testing && model.analysis.aiProgress.running ? "Die KI wertet gerade im Hintergrund aus, der Test wartet kurz, bis sie frei ist."
                         : "Ein kurzer Probelauf lädt das Modell und misst die Antwortzeit.")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button(setup.testing ? "Teste …" : "Test starten") { Task { await setup.test(ai) } }
                        .disabled(!setup.reachable || setup.testing)
                        .buttonStyle(.accentProminent)
                }
            }
            if let error = setup.pullError {
                Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            if let r = setup.testResult {
                VStack(alignment: .leading, spacing: 3) {
                    Label(testSummary(r), systemImage: r.ok ? "checkmark.circle.fill" : "xmark.octagon")
                        .foregroundStyle(r.ok ? Color.green : Color.orange)
                    if r.ok {
                        Text("Fertig eingerichtet. Uni-Sheets wertet deine Unterlagen jetzt im Hintergrund aus; den Fortschritt siehst du unten und oben rechts in der App.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.callout)
            }
        }
    }

    private func testSummary(_ r: LocalAISetup.TestResult) -> String {
        guard r.ok else { return r.message }
        var parts = [r.message]
        if let s = r.seconds { parts.append("Antwort in " + s.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "de_DE"))) + " s") }
        if let v = r.vision { parts.append(v ? "versteht Bilder" : "kein Bildverständnis (Scans nur per Texterkennung)") }
        return parts.joined(separator: " · ")
    }

    // MARK: Funktionen

    private var featuresSection: some View {
        @Bindable var model = model
        let server = ai.provider.usesServer
        return Section("Was die KI übernimmt") {
            Toggle(isOn: binding(\.notes)) {
                RowLabel("Ausführliche Analyse", "Zusammenfassungen, Überblick, Stichpunkte, Begriffe und Klausur-Schwerpunkte je Datei.")
            }
            if server {
                Toggle(isOn: binding(\.vision)) {
                    RowLabel("Seiten als Bild auswerten", "Für Scans, Fotos, Tafelbilder, Diagramme und Formeln. Etwas langsamer.")
                }
                .disabled(setup.capabilities.isEmpty == false && !setup.capabilities.contains("vision"))
                Toggle(isOn: binding(\.cards)) {
                    RowLabel("Karteikarten mit KI", "Im Karteikarten-Dialog „Karten erzeugen“ steht dann „Lokale KI“ zur Wahl.")
                }
            }
            Toggle(isOn: binding(\.explanations)) {
                RowLabel("Erklärungen auf Abruf", "In der Stichpunkt-Karte ein Thema in eigenen Worten erklären lassen.")
            }
            Toggle(isOn: $model.settings.showAIContent) {
                RowLabel("KI-Fassung anzeigen", "Aus: überall die Originalfassung der eingebauten Analyse. In den Lernnotizen lässt sich das auch direkt umschalten.")
            }
            if server {
                Picker("Modell im Speicher halten", selection: binding(\.keepAliveMinutes)) {
                    Text("Sofort freigeben").tag(0)
                    Text("2 Minuten").tag(2)
                    Text("5 Minuten").tag(5)
                    Text("15 Minuten").tag(15)
                    if ![0, 2, 5, 15].contains(ai.keepAliveMinutes) { Text("\(ai.keepAliveMinutes) Minuten").tag(ai.keepAliveMinutes) }
                }
                .help("So lange bleibt das Modell nach der letzten Anfrage geladen. Danach ist der Arbeitsspeicher wieder frei. Nach der Hintergrund-Auswertung gibt Uni-Sheets ihn sofort frei.")
            }
        }
    }

    // MARK: Auswertung

    /// Modell-Vergleich starten: am Netzteil sofort, auf Akku erst nach der Warnung.
    private func benchmark(_ names: [String], started: @escaping @MainActor () -> Void = {}) {
        pendingRun = model.aiPower.request { onBattery in
            setup.runBenchmark(names, model: model, onBattery: onBattery)
            started()
        }
    }

    private var runSection: some View {
        let p = model.analysis.aiProgress, power = model.aiPower
        return Section {
            LabeledContent {
                HStack {
                    if p.running {
                        Button("Anhalten") { model.analysis.stopRefinement(byUser: true) }
                    } else {
                        let waiting = !ai.schedule.allowsRefinement(at: Date())
                        Button(power.canOverride ? "Trotzdem auf Akku auswerten …" : waiting ? "Jetzt trotzdem auswerten" : "Jetzt auswerten") {
                            pendingRun = power.request { onBattery in Task { await model.analysis.startRefinement(onBattery: onBattery) } }
                        }
                        .disabled(!ready || power.isLocked)
                    }
                    Button("Neu auswerten …") { confirmRedo = true }
                        .disabled(!ready || p.done == 0 || power.isLocked)
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.total > 0 ? "\(p.done) von \(p.total) Dateien ausgewertet" : "Noch keine analysierten Dateien geladen")
                    if let until = model.analysis.scheduledRunUntil, power.block() == nil {
                        Text("Geplanter Durchlauf bis \(until.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                    }
                    if let file = model.analysis.refiningFile {
                        Text("Gerade: \(file)").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    } else if ready, let block = power.block(for: .analysis) {
                        Text(AIPower.pausedText(block, percent: power.state.percent)).font(.caption).foregroundStyle(.orange)
                    } else if !ai.schedule.allowsRefinement(at: Date()) && !model.analysis.manualRunOutsideWindow {
                        Text("Wartet auf den geplanten Durchlauf (\(ai.schedule.statusText(now: Date())))").font(.caption).foregroundStyle(.secondary)
                    } else if !ready, ai.provider.usesServer {
                        Text("Startet, sobald die Schritte oben erledigt sind.").font(.caption).foregroundStyle(.secondary)
                    }
                    if power.override != nil {
                        Text("Läuft auf Akku\(power.state.percent.map { " (\($0) %)" } ?? ""), nur dieser Lauf. Automatischer Stopp bei \(AIPower.lowBatteryPercent) %.")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
            }
            if p.total > 0 {
                ProgressView(value: Double(p.done), total: Double(max(p.total, 1)))
            }
            if let error = model.analysis.aiLastError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
        } header: {
            Text("Auswertung")
        } footer: {
            Text("Die KI wertet nur aus, solange Uni-Sheets offen ist und der Mac am Netzteil hängt. Ziehst du das Netzteil ab oder schließt das Fenster, pausiert sie sofort und macht später an derselben Stelle weiter.")
        }
    }

    // MARK: Geplanter Durchlauf

    private func clockBinding(_ keyPath: WritableKeyPath<AISchedule, Int>) -> Binding<Date> {
        Binding(get: {
            Calendar.current.date(byAdding: .minute, value: ai.schedule[keyPath: keyPath], to: Calendar.current.startOfDay(for: Date())) ?? Date()
        }, set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            model.settings.localAI.schedule[keyPath: keyPath] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        })
    }

    private var scheduleSection: some View {
        let s = ai.schedule
        return Section {
            Toggle(isOn: binding(\.schedule.enabled)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Durchlauf planen")
                    Text("Z. B. nachts: Die KI wertet im gewählten Zeitraum neue, geänderte und unvollständige Dateien aus, während du den Rechner nicht brauchst.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if s.enabled {
                DatePicker("Von", selection: clockBinding(\.startMinutes), displayedComponents: .hourAndMinute)
                DatePicker("Bis", selection: clockBinding(\.endMinutes), displayedComponents: .hourAndMinute)
                Toggle(isOn: binding(\.schedule.onlyInWindow)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Nur in diesem Zeitraum auswerten")
                        Text("Tagsüber bleibt der Rechner frei. Neue Dateien bekommen sofort die eingebaute Analyse, die KI-Fassung folgt im nächsten Durchlauf.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: binding(\.schedule.thorough)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Im Durchlauf gründlich auswerten")
                        Text("Mehr Text und Seitenbilder je Anfrage, höhere Auflösung, das Modell denkt nach. Genauer, aber etwa dreimal langsamer.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: binding(\.schedule.deepAnalysis)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tiefenanalyse mit dem Nachtmodell")
                        Text("Wertet Dateien, die nachts drankommen, ausführlich aus: längere Zusammenfassungen, mehr Stichpunkte und Begriffe, ohne Organisatorisches und Wiederholungen. Schließt „gründlich“ ein.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: binding(\.schedule.improveDayFiles)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tagsüber Ausgewertetes nachts noch einmal gründlicher auswerten")
                        Text("Kostet deutlich mehr Strom, weil jede Datei zweimal drankommt. Aus: Fertige Dateien bleiben, wie sie sind.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: binding(\.schedule.prepareCards)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ausführliche Lernkarten vorbereiten")
                        Text("Je Datei Karten mit erklärenden Antworten. „Karten erzeugen › Lokale KI“ übernimmt sie dann ohne Wartezeit; in deine Stapel kommen sie erst dort.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: binding(\.schedule.improveKnowledge)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Modul-Wissen verbessern")
                        Text("Schreibt je Modul die Kurzbeschreibung in „Kontext/…/Modul.md“ (nur Entwürfe, nie deinen Text) und ergänzt belegte Notizen. Nur für Module, in denen sich etwas geändert hat. Der Modul-Chat liest diese Datei mit. Verwaltungsordner bleiben unberührt.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: binding(\.schedule.keepAwake)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Mac dafür wach halten, auch zugeklappt")
                        Text("Ab 6 Stunden vor Beginn, nur am Netzteil, bei offener App und solange etwas auszuwerten ist. Sperren und Zuklappen sind erlaubt. Ist alles fertig, darf der Mac schlafen.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: binding(\.schedule.redoAllNext)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Beim nächsten Durchlauf alles neu auswerten")
                        Text("Einmalig: verwirft alle KI-Ergebnisse und wertet vollständig neu aus, z. B. nach einem Modellwechsel. Danach wieder nur Offenes.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Nächster Durchlauf") {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(s.statusText(now: context.date)).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Geplanter Durchlauf")
        } footer: {
            if s.enabled {
                Text("Dafür muss das Fenster von Uni-Sheets offen sein (im Dock abgelegt reicht) und der Mac eingeschaltet am Netzteil hängen, er darf gesperrt und zugeklappt sein. Uni-Sheets startet nie von selbst und weckt den Mac nicht. Fehlt eins davon, wartet der Durchlauf und startet von selbst, sobald beides passt und der Zeitraum noch läuft.")
            }
        }
    }

    private var ready: Bool {
        switch ai.provider {
        case .off: false
        case .apple: LocalAIAvailability.isFoundationModelsAvailable
        case .ollama, .openAI: ai.isServerConfigured && setup.reachable && (ai.provider == .openAI || setup.isInstalled(ai.model))
        }
    }

    // MARK: Modelle verwalten (Ollama)

    private var manageSection: some View {
        let models = (setup.status?.models ?? []).sorted { $0.name < $1.name }
        let totalBytes = models.compactMap(\.sizeBytes).reduce(0, +)
        return Section {
            if models.isEmpty {
                Text("Noch keine Modelle auf diesem Mac.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(models) { m in
                let a = setup.assessment(m)
                InstalledModelRow(
                    model: m,
                    verdict: a.verdict,
                    notes: a.notes,
                    score: setup.benchmarkResult(m.name)?.score?.total,
                    active: LocalAISetup.sameModel(m.name, ai.model),
                    loadedBytes: setup.isLoaded(m.name),
                    deleting: setup.deleting == m.name,
                    use: { choose(m.name) },
                    unload: { Task { await setup.unload(m.name, settings: ai) } },
                    delete: { confirmDelete = m.name }
                )
            }
            HStack {
                TextField("Weiteres Modell laden, z. B. gemma4:e4b", text: $downloadName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(downloadOther)
                Button("Herunterladen", action: downloadOther)
                    .disabled(downloadName.trimmingCharacters(in: .whitespaces).isEmpty || setup.pulling != nil)
            }
            if let pulling = setup.pulling, !LocalAISetup.sameModel(pulling, ai.model) {
                HStack {
                    Text("\(pulling): \(setup.pullStatus)").font(.caption)
                    if let f = setup.pullFraction { ProgressView(value: f).frame(maxWidth: 160) }
                    Spacer()
                    Button("Abbrechen") { setup.cancelPull() }.controlSize(.small)
                }
            }
            if let error = setup.manageError {
                Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            HStack(spacing: Theme.Spacing.m) {
                Link(destination: LocalAILinks.visionModels) {
                    Label("Modelle bei Ollama ansehen", systemImage: "arrow.up.right.square")
                }
                Spacer()
                Button("Ollama im Finder zeigen") {
                    if let url = ollamaAppURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
                .controlSize(.small)
                .disabled(ollamaAppURL == nil)
            }
            .font(.caption)
        } header: {
            Text("Modelle verwalten")
        } footer: {
            Text("\(models.count) Modell(e), zusammen \(Self.bytes(totalBytes)) auf der Festplatte. Ob Ollama läuft, siehst du am Lama-Symbol in der Menüleiste; dort lässt es sich auch beenden. Uni-Sheets gibt den Arbeitsspeicher nach jeder Auswertung von selbst frei.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func downloadOther() {
        let name = downloadName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, setup.pulling == nil else { return }
        setup.pull(name, settings: ai)
        downloadName = ""
    }

    static func bytes(_ b: Int64) -> String {
        let gb = Double(b) / 1_000_000_000
        if gb >= 1 { return gb.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "de_DE"))) + " GB" }
        return "\(b / 1_000_000) MB"
    }

    // MARK: Feinabstimmung

    private var tuningSection: some View {
        let t = ai.tuning
        let rec = AIPreset.recommended(forRAMGB: ram)
        let canThink = setup.capabilities.isEmpty || setup.capabilities.contains("thinking")
        return Section {
            Picker("Tempo und Gründlichkeit", selection: presetBinding) {
                ForEach(AIPreset.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(ai.preset.detail + (ai.preset == rec ? " Passt zu deinem Mac." : ""))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if ai.preset == .custom {
                Picker("Kontextlänge", selection: binding(\.contextTokens)) {
                    ForEach(AITuning.contextChoices, id: \.self) { Text("\($0 / 1_024)k Token").tag($0) }
                    if !AITuning.contextChoices.contains(ai.contextTokens) { Text("\(ai.contextTokens) Token").tag(ai.contextTokens) }
                }
                .help("Wie viel Text das Modell auf einmal sieht. Mehr = größere Abschnitte, aber mehr Arbeitsspeicher und langsamer.")
                Picker("Auflösung der Seitenbilder", selection: binding(\.imageMaxSide)) {
                    ForEach(AITuning.imageChoices, id: \.self) { Text("\($0) px").tag($0) }
                    if !AITuning.imageChoices.contains(ai.imageMaxSide) { Text("\(ai.imageMaxSide) px").tag(ai.imageMaxSide) }
                }
                .help("Höher liest kleine Schrift und Formeln besser, braucht aber länger.")
                Stepper("Seitenbilder je Anfrage: \(ai.imagesPerCall)", value: binding(\.imagesPerCall), in: 1...6)
                Toggle(isOn: binding(\.thinking)) {
                    RowLabel("Vor der Antwort nachdenken", canThink
                             ? "Gründlicher bei schwierigen Themen, aber zwei- bis dreimal langsamer."
                             : "Das gewählte Modell hat keinen Denkmodus.")
                }
                .disabled(!canThink)
            }
            LabeledContent("Wirksam") {
                Text("\(t.contextTokens / 1_024)k Kontext · Bilder \(t.imageMaxSide) px · bis \(t.imagesPerCall) Bilder · \(t.thinking && canThink ? "mit" : "ohne") Nachdenken")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if ai.preset != rec {
                Button("Empfehlung für deinen Mac: \(rec.label)") { model.settings.localAI.preset = rec }
                    .controlSize(.small)
            }
        } header: {
            Text("Feinabstimmung")
        } footer: {
            Text("Gilt für neue Auswertungen. Schon ausgewertete Dateien bleiben, bis du „Neu auswerten …“ wählst.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Beim Wechsel auf „Eigene“ die bisherigen Werte als Ausgangspunkt übernehmen.
    private var presetBinding: Binding<AIPreset> {
        Binding(get: { ai.preset }, set: { p in
            var next = ai
            if p == .custom, ai.preset != .custom {
                let t = ai.tuning
                next.contextTokens = t.contextTokens
                next.imageMaxSide = t.imageMaxSide
                next.imagesPerCall = t.imagesPerCall
                next.thinking = t.thinking
            }
            next.preset = p
            model.settings.localAI = next
        })
    }

    // MARK: Bestes Modell finden

    private var compareSection: some View {
        let candidates = (setup.status?.models ?? []).filter { setup.assessment($0).verdict != .unusable }.map(\.name).sorted()
        let results = setup.benchmarkResults.sorted {
            ($0.score.map { LocalAIBenchmark.quality($0, nil) } ?? -1, $0.model) > ($1.score.map { LocalAIBenchmark.quality($0, nil) } ?? -1, $1.model)
        }.sorted { LocalAIBenchmark.dayScore($0) > LocalAIBenchmark.dayScore($1) }
        let rec = setup.recommendation
        let untested = candidates.filter { name in setup.benchmarkResult(name)?.tasks?.isCurrent != true }
        return Section {
            Text("Uni-Sheets gibt jedem Modell dieselben Aufgaben: eine Probe-Unterlage mit Seitenbild und einer organisatorischen Ablenkung auswerten, Fragen wie im Modul-Chat mit Quellen beantworten, bei fehlendem Stoff ehrlich bleiben und ausführliche Lernkarten wie im Nachtlauf schreiben. Daraus ergibt sich, welches Modell tagsüber, nachts und im Chat am besten passt.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if let running = setup.benchmarking {
                    ProgressView().controlSize(.small)
                    Text("Teste \(setup.benchmarkStep.done + 1) von \(setup.benchmarkStep.total): \(running)")
                        .font(.caption).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Abbrechen") { setup.cancelBenchmark() }.controlSize(.small)
                } else {
                    Text(candidates.isEmpty ? "Kein nutzbares Modell installiert." : "\(candidates.count) Modell(e) · etwa \(candidates.count * 2) Minuten")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if !results.isEmpty, !untested.isEmpty {
                        Button("Nur neue testen (\(untested.count))") {
                            benchmark(untested)
                        }
                        .disabled(model.aiPower.isLocked)
                    }
                    Button(results.isEmpty ? "Modelle vergleichen" : "Erneut vergleichen") {
                        benchmark(candidates)
                    }
                    .buttonStyle(.accentProminent)
                    .disabled(candidates.isEmpty || model.aiPower.isLocked)
                }
            }
            ForEach(results) { r in
                BenchmarkRow(result: r,
                             roles: roles(of: r.model, in: rec),
                             inUse: rolesInUse(r.model),
                             useDay: { choose(r.model) },
                             useNight: { model.settings.localAI.nightModel = LocalAISetup.sameModel(r.model, ai.model) ? "" : r.model },
                             useChat: { model.settings.localAI.chatModel = LocalAISetup.sameModel(r.model, ai.model) ? "" : r.model })
            }
            if setup.benchmarking == nil, !results.isEmpty, !matchesRecommendation(rec) {
                HStack {
                    Label("Empfehlung für deinen Rechner: tagsüber \(rec.day ?? "–"), nachts \(rec.night ?? "–"), Chat \(rec.chat ?? "–").", systemImage: "lightbulb")
                        .font(.caption)
                    Spacer()
                    Button("Alle übernehmen") { applyRecommendation(rec) }.controlSize(.small)
                }
            }
        } header: {
            Text("Bestes Modell finden")
        } footer: {
            Text("Qualität (0–100) aus Aufbau, Inhalt, exakten Formeln, Bildverständnis, Antworten mit Quellen, Ehrlichkeit, Lernkarten, ausführlichen Erklärungen und ob Organisatorisches weggelassen wird. Tempo zählt nur für die Empfehlung „tagsüber“ und „Chat“. Die Ergebnisse bleiben gespeichert. Die Hintergrund-Auswertung pausiert während des Vergleichs, andere Modelle werden danach sofort aus dem Arbeitsspeicher genommen.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func roles(of name: String, in rec: LocalAIBenchmark.Recommendation) -> [String] {
        var out: [String] = []
        if rec.day.map({ LocalAISetup.sameModel($0, name) }) == true { out.append("Tagsüber") }
        if rec.night.map({ LocalAISetup.sameModel($0, name) }) == true { out.append("Nachts") }
        if rec.chat.map({ LocalAISetup.sameModel($0, name) }) == true { out.append("Chat") }
        return out
    }

    private func rolesInUse(_ name: String) -> [String] {
        var out: [String] = []
        if LocalAISetup.sameModel(ai.model(for: .background), name) { out.append("Tagsüber") }
        if LocalAISetup.sameModel(ai.model(for: .night), name) { out.append("Nachts") }
        if LocalAISetup.sameModel(ai.model(for: .chat), name) { out.append("Chat") }
        return out
    }

    private func matchesRecommendation(_ rec: LocalAIBenchmark.Recommendation) -> Bool {
        func same(_ a: String?, _ role: LocalAISettings.Role) -> Bool { a.map { LocalAISetup.sameModel($0, ai.model(for: role)) } ?? true }
        return same(rec.day, .background) && same(rec.night, .night) && same(rec.chat, .chat)
    }

    private func applyRecommendation(_ rec: LocalAIBenchmark.Recommendation) {
        if let day = rec.day { choose(day) }
        let base = model.settings.localAI.model
        if let night = rec.night { model.settings.localAI.nightModel = LocalAISetup.sameModel(night, base) ? "" : night }
        if let chat = rec.chat { model.settings.localAI.chatModel = LocalAISetup.sameModel(chat, base) ? "" : chat }
    }

    // MARK: Ollama selbst

    private var ollamaSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label("Kontextlänge, Speicherdauer und Nachdenken schickt Uni-Sheets bei jeder Anfrage selbst mit. Den Kontext-Regler in den Ollama-Einstellungen musst du dafür nicht ändern.", systemImage: "checkmark.circle")
                Label("In Ollama › Settings „Expose Ollama to the network“ ausgeschaltet lassen: dann ist die KI nur auf diesem Mac erreichbar.", systemImage: "lock")
                Label("Updates installiert die Ollama-App selbst. Neue Versionen machen Modelle oft schneller.", systemImage: "arrow.triangle.2.circlepath")
            }
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("Ollama \(setup.status?.version ?? "–")").font(.caption)
                Spacer()
                Button("Ollama öffnen", action: openOllama)
                    .controlSize(.small)
                    .disabled(ollamaAppURL == nil)
            }
        } header: {
            Text("Ollama-Einstellungen")
        }
    }

    // MARK: Erweitert, Datenschutz

    private var advancedSection: some View {
        Section {
            DisclosureGroup("Erweitert", isExpanded: $showAdvanced) {
                LabeledContent("Server-Adresse") {
                    HStack {
                        TextField("", text: binding(\.baseURL))
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 260)
                        Button("Standard") {
                            model.settings.localAI.baseURL = ai.provider == .openAI ? LocalAISettings.defaultOpenAIURL : LocalAISettings.defaultOllamaURL
                        }
                    }
                }
                if !LocalAISettings.isLoopback(ai.baseURL) {
                    Label("Diese Adresse liegt nicht auf diesem Rechner. Inhalte deiner Unterlagen würden über das Netzwerk geschickt.", systemImage: "exclamationmark.shield")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }

    private var privacySection: some View {
        Section {
            Label("Uni-Sheets spricht nur mit dem KI-Programm auf diesem Mac. Deine Unterlagen verlassen den Rechner nicht; nur das Modell selbst wird einmalig aus dem Internet geladen.", systemImage: "lock")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Bausteine

private struct StepHeader: View {
    var number: Int
    var title: String
    var done: Bool

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            ZStack {
                Circle()
                    .fill(done ? Color.green.opacity(0.18) : Color.primary.opacity(0.07))
                    .frame(width: 24, height: 24)
                if done {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.green)
                } else {
                    Text("\(number)").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            Text(title).font(.headline)
            Spacer()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Schritt \(number): \(title)\(done ? ", erledigt" : "")")
    }
}

private struct ModelRow: View {
    var entry: CatalogModel
    var selected: Bool
    var installed: Bool
    var recommended: Bool
    var tooBig: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: Theme.Spacing.s) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .font(.system(size: 14))
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(entry.label).fontWeight(.medium)
                        if recommended { Badge(text: "Empfohlen", tint: .accentColor) }
                        if installed { Badge(text: "Installiert", tint: .green) }
                        if tooBig { Badge(text: "ab \(entry.minRAMGB) GB RAM", tint: .orange) }
                    }
                    Text("\(entry.blurb) \(entry.sizeLabel) Download.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct Badge: View {
    var text: String
    var tint: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(tint.opacity(0.14), in: Capsule())
            .foregroundStyle(tint)
    }
}

/// Installiertes Modell außerhalb der Auswahlliste (z. B. per Terminal geladen) als wählbare Zeile.
private struct InstalledChoiceRow: View {
    var model: InstalledModel
    var verdict: ModelAssessment.Verdict
    var note: String?
    var result: LocalAIBenchmark.Result?
    var isNew: Bool
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: Theme.Spacing.s) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .font(.system(size: 14))
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(model.name).fontWeight(.medium)
                        if isNew { Badge(text: "Neu", tint: .accentColor) }
                        Badge(text: verdict.label, tint: verdict == .suitable ? .green : verdict == .unusable ? .red : .orange)
                        if let score = result?.score { Badge(text: "Qualität \(LocalAIBenchmark.quality(score, result?.tasks))", tint: .secondary) }
                    }
                    Text([model.parameterSize, model.sizeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }, note]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Auswahl des Modells für eine Aufgabe, mit Empfehlung aus dem Vergleich.
private struct RolePicker: View {
    var title: String
    var subtitle: String
    var selection: String
    /// Eintrag für „leer = wie tagsüber“ (nil: kein solcher Eintrag).
    var sameAsLabel: String?
    var models: [String]
    var recommended: String?
    var onChange: @MainActor @Sendable (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Picker(title, selection: Binding(get: { current }, set: { onChange($0) })) {
                    if let sameAsLabel { Text(sameAsLabel).tag("") }
                    if sameAsLabel == nil, selection.isEmpty { Text("Bitte wählen").tag("") }
                    ForEach(choices, id: \.self) { name in
                        Text(name == recommended ? "\(name)  (empfohlen)" : name).tag(name)
                    }
                }
                if let recommended, !LocalAISetup.sameModel(recommended, selection) {
                    Button("Empfehlung") { onChange(recommended) }
                        .controlSize(.small)
                        .help("\(recommended) übernehmen")
                }
            }
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var current: String {
        guard !selection.isEmpty else { return "" }
        return choices.first { LocalAISetup.sameModel($0, selection) } ?? selection
    }

    private var choices: [String] {
        models.contains { LocalAISetup.sameModel($0, selection) } || selection.isEmpty ? models : models + [selection]
    }
}

private struct RowLabel: View {
    var title: String
    var detail: String
    init(_ title: String, _ detail: String) { self.title = title; self.detail = detail }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct CopyableCommand: View {
    var label: String
    var command: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(command)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
            Button(copied ? "Kopiert" : "Kopieren") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copied = true
            }
            .controlSize(.small)
            Spacer()
        }
    }
}

private struct InstalledModelRow: View {
    var model: InstalledModel
    var verdict: ModelAssessment.Verdict
    var notes: [ModelAssessment.Note]
    var score: Int?
    var active: Bool
    var loadedBytes: Int64?
    var deleting: Bool
    var use: () -> Void
    var unload: () -> Void
    var delete: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: "cube")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(model.name).fontWeight(.medium)
                    if active { Badge(text: "In Verwendung", tint: .accentColor) }
                    if let loadedBytes { Badge(text: "Im Arbeitsspeicher · \(LocalAISettingsTab.bytes(loadedBytes))", tint: .green) }
                }
                Text([model.parameterSize.map { "\($0) Parameter" }, model.quantization, model.sizeBytes.map { LocalAISettingsTab.bytes($0) }]
                        .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Badge(text: verdict.label, tint: verdictColor)
                    if let score { Badge(text: "Vergleich: \(score) Punkte", tint: .secondary) }
                }
                ForEach(notes, id: \.text) { n in
                    Label(n.text, systemImage: n.level == .good ? "checkmark" : n.level == .warn ? "exclamationmark.triangle" : "xmark.octagon")
                        .font(.caption)
                        .foregroundStyle(n.level == .good ? Color.secondary : n.level == .warn ? Color.orange : Color.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if deleting {
                ProgressView().controlSize(.small)
            } else {
                if loadedBytes != nil {
                    Button("Freigeben", action: unload)
                        .controlSize(.small)
                        .help("Nimmt das Modell sofort aus dem Arbeitsspeicher.")
                }
                if !active, verdict != .unusable {
                    Button("Verwenden", action: use).controlSize(.small)
                }
                Button(role: .destructive, action: delete) {
                    Image(systemName: "trash")
                }
                .controlSize(.small)
                .help("Modell löschen")
            }
        }
    }
}

private extension InstalledModelRow {
    var verdictColor: Color {
        switch verdict {
        case .suitable: .green
        case .limited: .orange
        case .unusable: .red
        case .unknown: .secondary
        }
    }
}

private struct BenchmarkRow: View {
    var result: LocalAIBenchmark.Result
    /// Empfohlen für …
    var roles: [String]
    /// Verwendet für …
    var inUse: [String]
    var useDay: () -> Void
    var useNight: () -> Void
    var useChat: () -> Void

    private static func num(_ d: Double, _ digits: Int = 0) -> String {
        d.formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: "de_DE")))
    }

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.s) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(result.model).fontWeight(.medium)
                    ForEach(roles, id: \.self) { Badge(text: "Empfohlen: \($0)", tint: .green) }
                    if !inUse.isEmpty { Badge(text: "In Verwendung: \(inUse.joined(separator: ", "))", tint: .accentColor) }
                }
                if let s = result.score {
                    let quality = LocalAIBenchmark.quality(s, result.tasks)
                    HStack(spacing: 8) {
                        ProgressView(value: Double(quality), total: 100).frame(maxWidth: 200)
                        Text("Qualität \(quality)").font(.caption.weight(.semibold))
                        Text("Tempo \(s.speed)/20").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(breakdown(s)).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text([result.seconds.map { "Auswertung \(Self.num($0, 1)) s" },
                          result.answerSeconds.map { "Chat-Antwort \(Self.num($0, 1)) s" },
                          result.tokensPerSecond.map { "\(Self.num($0)) Token/s" },
                          result.loadSeconds.map { "Laden \(Self.num($0, 1)) s" },
                          LocalAIBenchmark.filesPerHour(result).map { "nachts etwa \($0) kurze Dateien je Stunde" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Label(result.error ?? "Kein Ergebnis", systemImage: "xmark.octagon").font(.caption).foregroundStyle(.red)
                }
            }
            Spacer()
            if result.score != nil {
                Menu("Verwenden") {
                    Button("Tagsüber (Hintergrund)", action: useDay)
                    Button("Für den Nachtlauf", action: useNight)
                    Button("Für Chat und Erklärungen", action: useChat)
                }
                .controlSize(.small)
                .fixedSize()
            }
        }
    }

    private func breakdown(_ s: LocalAIBenchmark.Score) -> String {
        var parts = ["Aufbau \(s.structure)/25", "Inhalt \(s.facts)/25", "Formeln \(s.accuracy)/10",
                     "Bild \(result.vision ? "\(s.image)/20" : "–")"]
        if let t = result.tasks {
            parts += ["Antworten \(t.answer + t.citation)/15", "Ehrlichkeit \(t.honesty)/10", "Karten \(t.cards)/10"]
            if let r = t.relevance { parts.append("Nichts Überflüssiges \(r)/10") }
            if let d = t.depth { parts.append("Ausführlich \(d)/10") }
            if !t.isCurrent { parts.append("älterer Test") }
        } else {
            parts.append("Fragen und Karten nicht getestet")
        }
        return parts.joined(separator: " · ")
    }
}
