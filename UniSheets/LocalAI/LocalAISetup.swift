import Foundation
import Observation

/// Zustand der KI-Einrichtung in den Einstellungen: Server-Status, Modell-Download, Test.
/// Lebt unabhängig von der Ansicht, damit ein Download weiterläuft, wenn man den Tab wechselt.
@MainActor
@Observable
final class LocalAISetup {
    static let shared = LocalAISetup()

    struct TestResult: Equatable {
        var ok: Bool
        var message: String
        var seconds: Double?
        var vision: Bool?
    }

    private(set) var status: AIServerStatus?
    /// Seit dem Öffnen neu aufgetauchte Modelle (z. B. per Terminal mit `ollama pull` installiert).
    private(set) var newlyInstalled: [String] = []
    @ObservationIgnored private var knownModels: Set<String>?
    private(set) var checking = false
    /// Modell, das gerade heruntergeladen wird.
    private(set) var pulling: String?
    private(set) var pullFraction: Double?
    private(set) var pullStatus = ""
    private(set) var pullError: String?
    private(set) var testing = false
    private(set) var testResult: TestResult?
    /// Fähigkeiten des gewählten Modells (Ollama: „vision“, „thinking“ …).
    private(set) var capabilities: [String] = []
    /// Gerade im Arbeitsspeicher geladene Modelle (Name → Bytes).
    private(set) var loaded: [String: Int64] = [:]
    /// Modell, das gerade gelöscht wird.
    private(set) var deleting: String?
    private(set) var manageError: String?
    /// `/api/show` je installiertem Modell (Name → Angaben).
    private(set) var infos: [String: ModelInfo] = [:]
    /// Modell-Vergleich: Ergebnisse, laufendes Modell, Fortschritt.
    private(set) var benchmarkResults: [LocalAIBenchmark.Result] = []
    private(set) var benchmarking: String?
    private(set) var benchmarkStep = (done: 0, total: 0)
    @ObservationIgnored private var benchmarkTask: Task<Void, Never>?

    @ObservationIgnored private var pullTask: Task<Void, Never>?
    @ObservationIgnored private var statusKey = ""

    private init() {
        benchmarkResults = Self.loadBenchmark()
    }

    /// Ergebnisse des Modell-Vergleichs bleiben gespeichert (Datenordner, `Cache/model-benchmark.json`).
    private static var benchmarkURL: URL { AppSupportPaths.standard.base.appending(path: "Cache/model-benchmark.json") }

    private static func loadBenchmark() -> [LocalAIBenchmark.Result] {
        guard let data = try? Data(contentsOf: benchmarkURL) else { return [] }
        return (try? JSONDecoder().decode([LocalAIBenchmark.Result].self, from: data)) ?? []
    }

    private func saveBenchmark() {
        let results = benchmarkResults, url = Self.benchmarkURL
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(results).write(to: url, options: .atomic)
        }
    }

    /// Empfehlungen aus dem letzten Vergleich, nur für noch installierte Modelle.
    var recommendation: LocalAIBenchmark.Recommendation {
        LocalAIBenchmark.recommend(benchmarkResults.filter { isInstalled($0.model) || status == nil })
    }

    var reachable: Bool { status?.reachable == true }

    func isInstalled(_ name: String) -> Bool {
        guard let models = status?.models, !name.isEmpty else { return false }
        return models.contains { Self.sameModel($0.name, name) }
    }

    /// „qwen3.5:4b“ = „qwen3.5:4b“; „gemma4“ = „gemma4:latest“.
    nonisolated static func sameModel(_ a: String, _ b: String) -> Bool {
        func norm(_ s: String) -> String {
            let t = s.lowercased().trimmingCharacters(in: .whitespaces)
            return t.contains(":") ? t : t + ":latest"
        }
        return norm(a) == norm(b)
    }

    /// Fragt den lokalen Server ab. `quiet`: ohne Lade-Anzeige (für die regelmäßige Prüfung).
    func refresh(_ settings: LocalAISettings, quiet: Bool = false) async {
        guard settings.provider.usesServer else {
            status = nil
            capabilities = []
            return
        }
        let key = "\(settings.provider.rawValue)|\(settings.baseURL)"
        if key != statusKey { status = nil; testResult = nil; statusKey = key; knownModels = nil; newlyInstalled = [] }
        if !quiet { checking = true }
        let client = LocalAIClient(settings: settings)
        let s = await client.status()
        status = s
        if s.reachable {
            let names = Set(s.models.map(\.name))
            if let known = knownModels {
                let added = names.subtracting(known).sorted()
                newlyInstalled = (newlyInstalled + added).filter { names.contains($0) }
            }
            knownModels = names
        }
        loaded = s.reachable ? await client.loaded() : [:]
        capabilities = s.reachable && settings.provider == .ollama && !settings.model.isEmpty && isInstalled(settings.model)
            ? await client.capabilities()
            : []
        if s.reachable, settings.provider == .ollama {
            let names = Set(s.models.map(\.name))
            infos = infos.filter { names.contains($0.key) }
            for name in names where infos[name] == nil {
                if let info = await client.modelInfo(name) { infos[name] = info }
            }
        }
        checking = false
    }

    func info(_ name: String) -> ModelInfo? { infos.first { Self.sameModel($0.key, name) }?.value }

    /// Einschätzung eines installierten Modells (ohne Probelauf).
    func assessment(_ m: InstalledModel) -> (verdict: ModelAssessment.Verdict, notes: [ModelAssessment.Note]) {
        let i = info(m.name)
        let notes = ModelAssessment.notes(m, info: i, ramGB: CatalogModel.installedRAMGB)
        return (ModelAssessment.verdict(notes, info: i), notes)
    }

    func benchmarkResult(_ name: String) -> LocalAIBenchmark.Result? { benchmarkResults.first { Self.sameModel($0.model, name) } }

    /// Vergleicht die Modelle nacheinander mit derselben Probe. Die Hintergrund-Auswertung pausiert so lange.
    /// `onBattery`: Der Nutzer hat der Akku-Warnung für diesen einen Lauf zugestimmt (siehe `AIPower`).
    func runBenchmark(_ models: [String], model app: AppModel, onBattery: Bool = false) {
        let settings = app.settings.localAI, power = app.aiPower
        guard benchmarking == nil, !models.isEmpty else { return }
        if onBattery { power.allowOnBattery(.benchmark) }
        guard power.block(for: .benchmark) == nil else { return }
        app.analysis.stopRefinement()
        let before = benchmarkResults
        // Ältere Ergebnisse anderer Modelle bleiben stehen; die verglichenen werden ersetzt.
        benchmarkResults.removeAll { r in models.contains { Self.sameModel($0, r.model) } }
        benchmarkStep = (0, models.count)
        // Das aktive Modell zuletzt, damit es danach geladen bleibt.
        let ordered = models.filter { !Self.sameModel($0, settings.model) } + models.filter { Self.sameModel($0, settings.model) }
        benchmarkTask = Task { [weak self] in
            for name in ordered {
                guard let self, !Task.isCancelled else { break }
                self.benchmarking = name
                let r = await LocalAIBenchmark.run(model: name, settings: settings, keepLoaded: Self.sameModel(name, settings.model))
                guard !Task.isCancelled else {
                    // Eigene Aufgabe: In der abgebrochenen ginge keine Anfrage mehr hinaus.
                    Task { await LocalAIClient(settings: settings).unload(name) }
                    break
                }
                self.benchmarkResults.append(r)
                self.benchmarkStep.done += 1
                self.saveBenchmark()
            }
            // Abgebrochen: Für nicht mehr getestete Modelle gilt das vorige Ergebnis weiter.
            if let self {
                let done = self.benchmarkResults
                self.benchmarkResults = done + before.filter { old in !done.contains { Self.sameModel($0.model, old.model) } }
                self.saveBenchmark()
            }
            self?.benchmarking = nil
            self?.benchmarkTask = nil
            power.track(nil, for: .benchmark)
            power.end(.benchmark)
            app.analysis.scheduleAllRefinements()
            await self?.refresh(settings, quiet: true)
        }
        power.track(benchmarkTask, for: .benchmark)
    }

    func dismissNewModels() { newlyInstalled = [] }

    func cancelBenchmark() {
        // Aufräumen und Weitermachen übernimmt die Aufgabe selbst.
        benchmarkTask?.cancel()
    }

    func pull(_ model: String, settings: LocalAISettings) {
        guard pulling == nil, !model.isEmpty else { return }
        pulling = model
        pullFraction = nil
        pullStatus = "Verbinde …"
        pullError = nil
        testResult = nil
        let client = LocalAIClient(settings: settings)
        pullTask = Task { [weak self] in
            do {
                try await client.pull(model) { status, fraction in
                    Task { @MainActor in
                        guard let self, self.pulling == model else { return }
                        self.pullStatus = Self.describe(status)
                        if let fraction { self.pullFraction = fraction }
                    }
                }
                await self?.finishPull(nil, settings: settings)
            } catch {
                let e = error as? LocalAIError
                await self?.finishPull(e?.kind == .cancelled ? nil : (e?.message ?? error.localizedDescription), settings: settings)
            }
        }
    }

    func cancelPull() {
        pullTask?.cancel()
        pullTask = nil
        pulling = nil
        pullFraction = nil
        pullStatus = ""
    }

    private func finishPull(_ error: String?, settings: LocalAISettings) async {
        pulling = nil
        pullFraction = nil
        pullStatus = ""
        pullError = error
        pullTask = nil
        await refresh(settings, quiet: true)
    }

    /// Ollama meldet englische Zwischenschritte; für die Anzeige übersetzt.
    private static func describe(_ status: String) -> String {
        let s = status.lowercased()
        if s.hasPrefix("pulling manifest") { return "Bereite Download vor …" }
        if s.hasPrefix("pulling") || s.hasPrefix("downloading") { return "Lade Modell …" }
        if s.hasPrefix("verifying") { return "Prüfe Download …" }
        if s.hasPrefix("writing") { return "Speichere …" }
        if s == "success" { return "Fertig" }
        return status.isEmpty ? "Lade …" : status
    }

    /// Kurzer Probelauf: lädt das Modell, misst die Antwortzeit und prüft das Bildverständnis.
    func test(_ settings: LocalAISettings) async {
        guard !testing else { return }
        testing = true
        testResult = nil
        defer { testing = false }
        let client = LocalAIClient(settings: settings)
        let start = Date()
        do {
            let answer = try await client.chat(AIChatRequest(
                system: "Du bist ein knapper Assistent. Antworte auf Deutsch.",
                prompt: "Antworte nur mit dem Wort: Bereit",
                maxTokens: 24
            ))
            let seconds = Date().timeIntervalSince(start)
            var vision: Bool? = nil
            if settings.provider == .ollama {
                let caps = await client.capabilities()
                capabilities = caps
                vision = caps.isEmpty ? nil : caps.contains("vision")
            }
            let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
            testResult = TestResult(ok: !text.isEmpty, message: text.isEmpty ? "Das Modell hat leer geantwortet." : "Das Modell antwortet.", seconds: seconds, vision: vision)
        } catch {
            testResult = TestResult(ok: false, message: (error as? LocalAIError)?.message ?? error.localizedDescription)
        }
    }

    func clearTest() { testResult = nil }

    func isLoaded(_ name: String) -> Int64? {
        loaded.first { Self.sameModel($0.key, name) }?.value
    }

    /// Löscht ein Modell von der Festplatte (gibt den Speicherplatz frei).
    func delete(_ name: String, settings: LocalAISettings) async {
        guard deleting == nil else { return }
        deleting = name
        manageError = nil
        let client = LocalAIClient(settings: settings)
        await client.unload(name)
        do {
            try await client.delete(name)
        } catch {
            manageError = (error as? LocalAIError)?.message ?? error.localizedDescription
        }
        deleting = nil
        await refresh(settings, quiet: true)
    }

    /// Nimmt ein Modell sofort aus dem Arbeitsspeicher.
    func unload(_ name: String, settings: LocalAISettings) async {
        await LocalAIClient(settings: settings).unload(name)
        await refresh(settings, quiet: true)
    }
}
