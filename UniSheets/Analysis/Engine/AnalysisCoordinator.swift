import Foundation
import Observation
import OSLog
import PDFKit
import Darwin

/// Steuert die Hintergrund-Analyse aller Module (Main Actor, beobachtbar für die UI).
///
/// - Konsumiert `AppModel.pendingAnalysis` (Auto-Scan, FSEvents) und prüft beim Start alle
///   verknüpften Module inkrementell.
/// - Arbeitet die Warteschlange seriell ab; das gerade geöffnete Modul wird vorgezogen.
/// - Hält geladene `ModuleIndex`-Werte im Speicher (`indexes`) und speichert über `ModuleIndexStore`.
/// - Bietet Klausurtermin-Funktionen (Extraktion aus Datei, setzen, Kalender-Export) und den
///   optionalen KI-Hook für Erklärungen.
@MainActor
@Observable
final class AnalysisCoordinator {
    enum Phase: Equatable, Sendable {
        case queued
        case running(completed: Int, total: Int, currentFile: String?)
        case failed(String)
    }

    /// Status je Modul. Kein Eintrag = analysiert bzw. nichts zu tun.
    private(set) var phases: [UUID: Phase] = [:]
    /// Geladene Indizes (Cache). Über `index(for:)` bzw. `loadIndex(for:)` lesen.
    private(set) var indexes: [UUID: ModuleIndex] = [:]

    /// Fortschritt des optionalen KI-Feinschliffs je Modul (erledigte / alle Dateien).
    private(set) var refinement: [UUID: (done: Int, total: Int)] = [:]
    /// Datei, die die KI gerade auswertet (für die Anzeige).
    private(set) var refiningFile: String?
    /// Läuft gerade ein geplanter Durchlauf: bis wann (sonst nil). Gesetzt von `AIScheduler`.
    var scheduledRunUntil: Date?
    /// Nur für den laufenden Nachtlauf: Ersatz, wenn das Nachtmodell nicht lädt (siehe `NightModelCheck`).
    var nightModelOverride: String?
    /// Vom Nachtlauf ausgewertete bzw. fehlgeschlagene Dateien (setzt `AIScheduler` zu Beginn zurück).
    var runStats = (refined: 0, failed: 0)
    /// Arbeitet gerade irgendetwas im Hintergrund (Analyse, KI-Auswertung, Modul-Wissen)?
    var isBusy: Bool { worker != nil }
    /// „Jetzt trotzdem auswerten“ außerhalb des geplanten Zeitraums (gilt bis „Anhalten“ oder zum Ende des nächsten Zeitraums).
    var manualRunOutsideWindow = false
    /// Letzter Fehler der lokalen KI (Server aus, Modell fehlt). `nil` = alles in Ordnung.
    private(set) var aiLastError: String?

    var isWorking: Bool { !phases.values.allSatisfy { if case .failed = $0 { true } else { false } } }

    @ObservationIgnored private(set) weak var model: AppModel?
    /// Module, deren Chat-Kontext gerade nachgeholt wird.
    var chatContextLoading: Set<UUID> = []
    @ObservationIgnored private(set) var chatContextWriter: ModuleChatContextWriter?
    @ObservationIgnored private var queue: [UUID] = []
    /// Module, die beim nächsten Durchlauf komplett neu gelesen werden („Modul neu analysieren“).
    @ObservationIgnored private var forceFull: Set<UUID> = []
    /// Module, deren Chat-Kontext noch geprüft bzw. nachgeholt werden soll (nach der Analyse, vor der KI-Auswertung).
    @ObservationIgnored private var chatBackfill: [UUID] = []
    /// Nachtlauf: Module, deren Modul-Wissen (`Kontext/…/Modul.md`) verbessert werden soll, und schon erledigte in diesem Zeitraum.
    @ObservationIgnored private var knowledgeQueue: [UUID] = []
    @ObservationIgnored private var knowledgeDone: Set<UUID> = []
    @ObservationIgnored private var knowledgeWindow: Date?
    @ObservationIgnored private var worker: Task<Void, Never>?
    /// Laufende KI-Aufgabe (eine Datei oder ein Modul-Wissen), einzeln abbrechbar.
    @ObservationIgnored private var aiTask: Task<Void, Never>?
    /// Modelle, die seit dem letzten Entladen benutzt wurden.
    @ObservationIgnored private var usedModels: Set<String> = []
    /// Der Stromschutz (`AIPower`) hat die Auswertung angehalten.
    @ObservationIgnored private var powerBlocked = false
    /// Der Nutzer hat „Anhalten“ gedrückt: nicht von selbst weitermachen, wenn das Netzteil angeschlossen wird.
    @ObservationIgnored private var stoppedByUser = false
    /// Module, die `scheduleAllRefinements` gerade noch lädt.
    @ObservationIgnored private var pendingSchedules = 0
    /// Module, deren Notizen noch mit dem lokalen Sprachmodell verfeinert werden sollen.
    @ObservationIgnored private var refineModules: [UUID] = []
    @ObservationIgnored private var failedRefinements: Set<UUID> = []
    @ObservationIgnored private let engine: ModuleAnalysisEngine
    @ObservationIgnored private let exporter = ExamCalendarExporter()
    @ObservationIgnored private let logger = Logger(subsystem: "de.unisheets.app", category: "AnalysisCoordinator")

    init(engine: ModuleAnalysisEngine = ModuleAnalysisEngine()) {
        self.engine = engine
    }

    func attach(_ model: AppModel) {
        self.model = model
        chatContextWriter = ModuleChatContextWriter(store: ModuleChatStore(base: model.paths.base))
    }

    // MARK: Warteschlange

    /// Übernimmt alle von Sync/Watcher gemeldeten Module in die Warteschlange.
    func drainPending() {
        guard let model else { return }
        for id in model.pendingAnalysis.keys.sorted(by: { $0.uuidString < $1.uuidString }) { enqueue(id) }
    }

    /// Prüft alle verknüpften Module (inkrementell – unveränderte Dateien kosten fast nichts).
    func enqueueAllModules() {
        guard let model else { return }
        for node in model.graph.allNodes where node.kind == .module && node.link?.target == .folder {
            enqueue(node.id)
        }
    }

    func enqueue(_ moduleID: UUID) {
        if !queue.contains(moduleID) { queue.append(moduleID) }
        if phases[moduleID] == nil || phases[moduleID].map({ if case .failed = $0 { true } else { false } }) == true {
            phases[moduleID] = .queued
        }
        startWorkerIfNeeded()
    }

    /// Erzwingt eine komplette Neuanalyse (alle Dateien), z. B. nach einem Update der Engine. Der alte Index bleibt
    /// bis zum Ende stehen: KI-Felder von Dateien mit unverändertem Inhalt (Hash) werden übernommen, nicht verworfen.
    func reanalyzeCompletely(_ moduleID: UUID) {
        forceFull.insert(moduleID)
        enqueue(moduleID)
    }

    /// Prüft alle verknüpften Module (nur lokal, ohne Netz/KI). Für den Button in den Einstellungen.
    /// Unveränderte, bereits analysierte Dateien werden übersprungen (Größe + Änderungsdatum, sonst Inhalts-Hash);
    /// komplett neu liest nur „Modul neu analysieren“ (`reanalyzeCompletely`).
    func analyzeEverything() {
        enqueueAllModules()
    }

    /// Gesamtfortschritt über alle Module in der Warteschlange: (fertige Dateien, alle Dateien, offene Module).
    var overallProgress: (completed: Int, total: Int, pendingModules: Int) {
        var done = 0, total = 0, pending = 0
        for phase in phases.values {
            switch phase {
            case .queued: pending += 1
            case .running(let c, let t, _): pending += 1; done += c; total += t
            case .failed: break
            }
        }
        return (done, total, pending)
    }

    /// Modul wurde entfernt: Cache und Warteschlange bereinigen (Index-Datei löscht `AppModel`).
    func forget(_ moduleID: UUID) {
        queue.removeAll { $0 == moduleID }
        forceFull.remove(moduleID)
        chatBackfill.removeAll { $0 == moduleID }
        refineModules.removeAll { $0 == moduleID }
        refinement[moduleID] = nil
        phases[moduleID] = nil
        indexes[moduleID] = nil
    }

    /// Bricht alle laufenden und wartenden Analysen ab (vor „App komplett zurücksetzen“).
    func stopAll() {
        queue.removeAll()
        chatBackfill.removeAll()
        refineModules.removeAll()
        aiTask?.cancel()
        worker?.cancel()
    }

    /// Speicherbedarf ab dem die Anzeige warnt (PDFKit behält bei langen Läufen Speicher zurück, bis 7,2 GB beobachtet).
    /// Die Analyse läuft trotzdem weiter; die Anzeige macht den Verbrauch sichtbar (Entscheidung Moritz, 2026-12-15).
    static let memoryWarning: UInt64 = 4 * 1024 * 1024 * 1024

    /// Aktueller Speicher-Fußabdruck der App in Bytes (0, wenn nicht lesbar).
    nonisolated static func memoryFootprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    private func startWorkerIfNeeded() {
        guard worker == nil else { return }
        worker = Task { [weak self] in
            // Erst alle Analysen, dann (nachrangig) der KI-Feinschliff – Datei für Datei, damit neue
            // Analysen sofort wieder Vorrang haben.
            while let self {
                if let next = self.dequeue() {
                    await self.process(next)
                    self.queueChatContext(next)
                } else if let id = self.dequeueChatContext() {
                    _ = await self.ensureChatContext(for: id)
                } else if let job = self.nextRefinement() {
                    await self.runAI { await $0.refine(moduleID: job.moduleID, documentID: job.documentID) }
                } else if let id = self.nextKnowledgeJob() {
                    await self.runAI { await $0.improveKnowledge(id) }
                } else {
                    break
                }
            }
            self?.worker = nil
            self?.refiningFile = nil
            self?.finishRunIfIdle()
            await self?.unloadUsed()
        }
    }

    /// KI-Arbeit in einer eigenen Aufgabe: Anhalten und Stromschutz brechen nur sie ab, nicht die eingebaute Analyse.
    private func runAI(_ work: @escaping @MainActor (AnalysisCoordinator) async -> Void) async {
        let task = Task { await work(self) }
        aiTask = task
        await task.value
        aiTask = nil
    }

    /// Alles ausgewertet oder angehalten: Ein Akku-Override gilt nicht für den nächsten Lauf.
    private func finishRunIfIdle() {
        if worker == nil, pendingSchedules == 0 { model?.aiPower.end(.analysis) }
    }

    private func unloadUsed(timeout: TimeInterval = 10) async {
        let names = usedModels
        usedModels = []
        guard let settings = model?.settings.localAI, settings.isServerConfigured else { return }
        for name in names { await LocalAIClient(settings: settings).unload(name, timeout: timeout) }
    }

    /// Jedes Modul bekommt seinen eigenen Chat-Kontext: alle verknüpften Module prüfen und Fehlendes nachholen
    /// (nur bei eingerichteter lokaler KI; neue Analysen legen den Kontext ohnehin an).
    func scheduleChatContexts() {
        guard let model, model.settings.localAI.isServerConfigured else { return }
        for node in model.graph.allNodes where node.kind == .module && node.link?.target == .folder { queueChatContext(node.id) }
    }

    private func queueChatContext(_ moduleID: UUID) {
        guard model?.settings.localAI.isServerConfigured == true, !chatBackfill.contains(moduleID) else { return }
        chatBackfill.append(moduleID)
        startWorkerIfNeeded()
    }

    private func dequeueChatContext() -> UUID? {
        guard !chatBackfill.isEmpty else { return nil }
        if let current = model?.currentNodeID, let i = chatBackfill.firstIndex(of: current) { return chatBackfill.remove(at: i) }
        return chatBackfill.removeFirst()
    }

    private func dequeue() -> UUID? {
        guard !queue.isEmpty else { return nil }
        // Gerade geöffnetes Modul zuerst.
        if let current = model?.currentNodeID, let i = queue.firstIndex(of: current) {
            return queue.remove(at: i)
        }
        return queue.removeFirst()
    }

    private func process(_ moduleID: UUID) async {
        guard let model, let node = model.graph[moduleID], node.kind == .module,
              node.link?.target == .folder else {
            phases[moduleID] = nil
            model?.markAnalyzed(moduleID: moduleID)
            return
        }
        // Ab hier gilt die Meldung als übernommen; neue Änderungen während der Analyse landen erneut in der Warteschlange.
        model.markAnalyzed(moduleID: moduleID)
        guard let url = model.resolveURL(for: moduleID) else {
            phases[moduleID] = .failed("Ordner nicht erreichbar")
            return
        }
        phases[moduleID] = .running(completed: 0, total: 0, currentFile: nil)
        let existing = await loadIndex(for: moduleID)
        let force = forceFull.remove(moduleID) != nil
        let access = SecurityScopedAccess(url)
        let engine = self.engine
        let name = node.title
        let progress: @Sendable (ModuleAnalysisEngine.Progress) -> Void = { [weak self] p in
            Task { @MainActor in
                guard let self, case .running = self.phases[moduleID] else { return }
                self.phases[moduleID] = .running(completed: p.completed, total: p.total, currentFile: p.currentFile)
            }
        }
        do {
            let result = try await Task.detached(priority: .utility) {
                try await engine.analyze(moduleURL: access.url, moduleNodeID: moduleID, moduleName: name,
                                         existing: existing, force: force, progress: progress)
            }.value
            withExtendedLifetime(access) {}
            // Modul könnte während der Analyse entfernt worden sein.
            guard model.graph[moduleID] != nil else { phases[moduleID] = nil; return }
            if result.changed {
                // Manuelle Änderungen (Klausurtermin, Modus), die während der Analyse gemacht wurden, behalten.
                var index = result.index
                if let current = indexes[moduleID], current != existing {
                    if current.examDate != existing?.examDate { index.examDate = current.examDate }
                    if current.modeIsUserDefined != existing?.modeIsUserDefined {
                        index.mode = current.mode
                        index.modeIsUserDefined = current.modeIsUserDefined
                        index.groups = ModuleGrouper.groups(for: index.documents, mode: index.mode, previous: index.groups)
                    }
                }
                let renames = Dictionary(result.chatMoves.filter { $0.from != $0.to }.map { ($0.from, $0.to) }, uniquingKeysWith: { a, _ in a })
                if !renames.isEmpty {
                    await model.annotations.renamePaths(renames, in: moduleID)
                    await model.study.renamePaths(renames, in: moduleID)
                    model.flashcards.update { $0.renamePaths(renames, moduleID: moduleID.uuidString) }
                }
                indexes[moduleID] = index
                try await model.indexStore.save(index)
                await saveChatContexts(result.chatContexts, moves: result.chatMoves, index: index, moduleID: moduleID)
                logger.info("Modul analysiert: \(result.analyzedFiles) Datei(en), \(result.failedFiles.count) Fehler")
            }
            phases[moduleID] = queue.contains(moduleID) ? .queued : nil
            await model.annotations.load(moduleID)
            scheduleRefinement(moduleID)
        } catch is CancellationError {
            phases[moduleID] = nil
        } catch {
            logger.error("Analyse fehlgeschlagen: \(error.localizedDescription, privacy: .public)")
            phases[moduleID] = .failed(error.localizedDescription)
        }
    }

    // MARK: Indizes

    func index(for moduleID: UUID) -> ModuleIndex? { indexes[moduleID] }

    /// Lädt den Index von der Platte (einmalig) und cacht ihn.
    @discardableResult
    func loadIndex(for moduleID: UUID) async -> ModuleIndex? {
        if let cached = indexes[moduleID] { return cached }
        guard let model, let loaded = await model.indexStore.load(moduleNodeID: moduleID) else { return nil }
        // Ältere Schemata werden beim nächsten Durchlauf neu analysiert.
        if loaded.schemaVersion < ModuleIndex.currentSchemaVersion {
            var reset = loaded
            reset.documents = []
            reset.groups = []
            indexes[moduleID] = reset
            enqueue(moduleID)
            return reset
        }
        indexes[moduleID] = loaded
        return loaded
    }

    func mutateIndex(_ moduleID: UUID, _ change: (inout ModuleIndex) -> Void) async throws -> ModuleIndex {
        guard let model else { throw CocoaError(.featureUnsupported) }
        var index = await loadIndex(for: moduleID)
            ?? ModuleIndex(moduleNodeID: moduleID, mode: .unstructured)
        change(&index)
        indexes[moduleID] = index
        try await model.indexStore.save(index)
        return index
    }

    /// Setzt den Sortiermodus manuell (`nil` = wieder automatisch erkennen).
    func setMode(_ mode: ModuleMode?, for moduleID: UUID) async {
        do {
            _ = try await mutateIndex(moduleID) { index in
                if let mode {
                    index.mode = mode
                    index.modeIsUserDefined = true
                    index.groups = ModuleGrouper.groups(for: index.documents, mode: mode, previous: index.groups)
                } else {
                    index.modeIsUserDefined = false
                }
            }
            if mode == nil { enqueue(moduleID) }
        } catch {
            model?.report(error, title: "Sortierung konnte nicht gespeichert werden")
        }
    }

    // MARK: Klausurtermin

    /// Sucht Klausurtermine in einer Prüfungsplan-PDF oder einem Bild/Screenshot.
    func examCandidates(fromFileAt url: URL, for moduleID: UUID) async throws -> [ExamDateCandidate] {
        let name = model?.graph[moduleID]?.title ?? ""
        let access = SecurityScopedAccess(url)
        let extractor = ExamDateExtractor()
        let result = try await Task.detached(priority: .userInitiated) {
            try extractor.extract(fromFileAt: access.url, moduleName: name)
        }.value
        withExtendedLifetime(access) {}
        return result
    }

    /// Setzt bzw. entfernt den Klausurtermin. Ein bereits exportierter Kalendertermin wird
    /// aktualisiert (bzw. auf Wunsch gelöscht), sofern Kalenderzugriff besteht.
    func setExamDate(_ exam: ExamDate?, for moduleID: UUID, removeCalendarEvent: Bool = false) async {
        let previous = await loadIndex(for: moduleID)?.examDate
        var newExam = exam
        if newExam != nil, newExam?.calendarEventIdentifier == nil {
            newExam?.calendarEventIdentifier = previous?.calendarEventIdentifier
        }
        do {
            _ = try await mutateIndex(moduleID) { $0.examDate = newExam }
            if let newExam, newExam.calendarEventIdentifier != nil, ExamCalendarExporter.hasAccess {
                try await exportExamToCalendar(for: moduleID)
            } else if newExam == nil, removeCalendarEvent, let identifier = previous?.calendarEventIdentifier {
                try await exporter.removeEvent(identifier: identifier)
            }
        } catch {
            model?.report(error, title: "Klausurtermin konnte nicht gespeichert werden")
        }
    }

    /// Exportiert den Klausurtermin in den Apple Kalender (legt an oder aktualisiert).
    func exportExamToCalendar(for moduleID: UUID) async throws {
        guard let exam = await loadIndex(for: moduleID)?.examDate else { return }
        let name = model?.graph[moduleID]?.title ?? "Modul"
        let identifier = try await exporter.export(exam, moduleName: name)
        if identifier != exam.calendarEventIdentifier {
            _ = try await mutateIndex(moduleID) { $0.examDate?.calendarEventIdentifier = identifier }
        }
    }

    // MARK: KI-Feinschliff der Lernnotizen (optional)

    private var refinementEnabled: Bool {
        guard let model, model.settings.localAI.notes, model.aiPower.block(for: .analysis) == nil, LocalAISetup.shared.benchmarking == nil else { return false }
        let ai = model.settings.localAI
        if !manualRunOutsideWindow && !ai.schedule.allowsRefinement(at: Date()) { return false }
        switch ai.provider {
        case .off: return false
        case .apple: return LocalAIAvailability.isFoundationModelsAvailable
        case .ollama, .openAI: return ai.isServerConfigured
        }
    }

    /// Ist die KI-Auswertung eingerichtet (unabhängig von Zeitraum und Strom)?
    var isAIReady: Bool {
        guard let ai = model?.settings.localAI, ai.notes else { return false }
        return ai.provider == .apple ? LocalAIAvailability.isFoundationModelsAvailable : ai.isServerConfigured
    }

    /// Lohnt sich ein Nachtlauf? Sonst wird weder Speicher freigemacht noch ein Modell geladen.
    func hasNightWork() async -> Bool {
        guard let model, isAIReady else { return false }
        if model.settings.localAI.schedule.redoAllNext { return true }
        let plan = planForNight()
        for node in model.graph.allNodes where node.kind == .module && node.link?.target == .folder {
            guard let index = await loadIndex(for: node.id) else { continue }
            await model.annotations.load(node.id)
            // Frühere Fehler vergisst der Nachtlauf zu Beginn (`scheduleAllRefinements`), bis die Datei aufgegeben ist.
            if index.documents.contains(where: { isOpen($0, plan: plan, moduleID: node.id) }) { return true }
            if usesServerAI, model.settings.localAI.schedule.improveKnowledge, knowledgeJob(node.id, index: index) != nil { return true }
        }
        return false
    }

    /// Hat die KI an dieser Datei etwas zu tun? Nur neue, geänderte und unvollständige Dateien, keine aufgegebenen.
    private func isOpen(_ document: IndexedDocument, plan: NightPlan?, moduleID: UUID) -> Bool {
        guard usesServerAI else { return Self.needsRefinement(document) }
        return !LocalAIRefinement.hasGivenUp(document) && (LocalAIRefinement.needsRefinement(document, replacingApple: true)
            || Self.needsNightWork(document, plan) || Self.needsSupplement(document, docAnnotations(moduleID, document.relativePath)))
    }

    private var usesServerAI: Bool { model?.settings.localAI.provider.usesServer == true }

    /// Gesamtstand der KI-Auswertung über alle geladenen Module (für Einstellungen und Statusanzeige).
    var aiProgress: (done: Int, total: Int, running: Bool) {
        var done = 0, total = 0
        for index in indexes.values {
            let p = LocalAIRefinement.progress(index.documents, replacingApple: usesServerAI)
            done += p.done
            total += p.total
        }
        return (done, total, refiningFile != nil || !refinement.isEmpty)
    }

    /// Nach Änderungen an der KI-Einstellung: alle verknüpften Module (erneut) zur Auswertung vormerken.
    func scheduleAllRefinements() {
        guard let model else { return }
        scheduleChatContexts()
        aiLastError = nil
        stoppedByUser = false
        failedRefinements.removeAll()
        let modules = model.graph.allNodes.filter { $0.kind == .module && $0.link?.target == .folder }
        pendingSchedules += modules.count
        for node in modules {
            Task {
                await self.loadIndex(for: node.id)
                await model.annotations.load(node.id)
                self.scheduleRefinement(node.id)
                self.pendingSchedules -= 1
                self.finishRunIfIdle()
            }
        }
        finishRunIfIdle()
    }

    /// „Jetzt auswerten“ bzw. „Neu auswerten“. `onBattery`: Der Nutzer hat der Akku-Warnung für diesen einen Lauf zugestimmt.
    /// Lässt der Stromschutz den Lauf nicht zu, passiert nichts (auch keine Ergebnisse werden verworfen).
    func startRefinement(redo: Bool = false, onBattery: Bool = false) async {
        guard let model else { return }
        if onBattery {
            // Den Lauf startet diese Funktion selbst, nicht zusätzlich `powerChanged`.
            powerBlocked = false
            model.aiPower.allowOnBattery(.analysis)
        } else {
            model.aiPower.refresh()
        }
        guard model.aiPower.block(for: .analysis) == nil else { return }
        if !model.settings.localAI.schedule.allowsRefinement(at: Date()) { manualRunOutsideWindow = true }
        if redo { return await redoRefinement(nil) }
        // Auch Dateien wieder versuchen, die nach mehreren Fehlern aufgegeben wurden.
        for (id, index) in indexes where index.documents.contains(where: { $0.notes?.aiFailures != nil }) {
            _ = try? await mutateIndex(id) { index in
                for i in index.documents.indices { index.documents[i].notes?.aiFailures = nil }
            }
        }
        scheduleAllRefinements()
    }

    // MARK: Stromschutz (siehe `AIPower`)

    /// Netzteil, Akkustand oder Fenster geprüft: Auswertung sofort anhalten bzw. (`resume`) danach von selbst weitermachen.
    func powerChanged(resume: Bool) {
        guard let model else { return }
        let blocked = model.aiPower.block(for: .analysis) != nil
        guard blocked != powerBlocked else { return }
        powerBlocked = blocked
        if blocked {
            logger.notice("Lokale KI pausiert (Stromschutz)")
            cancelRefinement()
            Task { await unloadUsed() }
        } else if resume, !stoppedByUser {
            scheduleAllRefinements()
        }
    }

    /// Bricht die laufende Anfrage ab und leert die Warteschlange. Fertige Dateien sind schon gespeichert, die unterbrochene
    /// bleibt offen und kommt beim nächsten `scheduleAllRefinements` erneut dran.
    private func cancelRefinement() {
        aiTask?.cancel()
        refineModules.removeAll()
        knowledgeQueue.removeAll()
        refinement = [:]
        refiningFile = nil
    }

    /// Vor dem Beenden der App: KI anhalten und den Speicher des Servers freigeben (kurz, damit das Beenden nicht hängt).
    func shutDownAI() async {
        cancelRefinement()
        await unloadUsed(timeout: 2)
    }

    /// Verwirft die KI-Ergebnisse eines Moduls (oder aller) und wertet neu aus, z. B. nach einem Modellwechsel.
    func redoRefinement(_ moduleID: UUID?) async {
        guard let model else { return }
        let ids = moduleID.map { [$0] } ?? model.graph.allNodes.filter { $0.kind == .module && $0.link?.target == .folder }.map(\.id)
        // Zählt schon als Lauf, damit ein Akku-Override nicht mittendrin endet.
        pendingSchedules += 1
        for id in ids {
            guard await loadIndex(for: id) != nil else { continue }
            // Netzteil weg: nichts verwerfen, was gerade nicht neu ausgewertet werden darf.
            guard model.aiPower.block(for: .analysis) == nil else { break }
            let cleared = try? await mutateIndex(id) { index in index.documents = index.documents.map(LocalAIRefinement.clear) }
            for document in cleared?.documents ?? [] { ReplyJournal.remove(model.paths, document.id) }
        }
        pendingSchedules -= 1
        scheduleAllRefinements()
    }

    /// Hält die KI-Auswertung an (bis zur nächsten Einstellungsänderung oder „Jetzt auswerten“).
    func stopRefinement(byUser: Bool = false) {
        manualRunOutsideWindow = false
        stoppedByUser = byUser
        cancelRefinement()
        model?.aiPower.end(.analysis)
    }

    private func scheduleRefinement(_ moduleID: UUID) {
        guard refinementEnabled, !refineModules.contains(moduleID) else { return }
        refineModules.append(moduleID)
        startWorkerIfNeeded()
    }

    private func docAnnotations(_ moduleID: UUID, _ path: String) -> DocAnnotations {
        model?.annotations.annotations(for: moduleID).documents[path] ?? DocAnnotations()
    }

    /// Gibt es in einer schon ausgewerteten Datei neue Markierungen, Kommentare oder Lesezeichen? Gilt auch für fertige
    /// Tiefenanalysen: dort wird nur ergänzt (`LocalAIEngine.supplement`), nichts ersetzt.
    nonisolated static func needsSupplement(_ document: IndexedDocument, _ annotations: DocAnnotations) -> Bool {
        guard document.notes?.aiRefinedAt != nil, document.kind != .organisational, document.pageCount > 0,
              !LocalAIRefinement.needsRefinement(document, replacingApple: true) else { return false }
        return !AnnotationHints.newKeys(document, annotations).isEmpty
    }

    /// Nächste Datei ohne KI-Feinschliff (geöffnetes Modul zuerst).
    private func nextRefinement() -> (moduleID: UUID, documentID: UUID)? {
        guard refinementEnabled else {
            refineModules = []
            refinement = [:]
            return nil
        }
        if let current = model?.currentNodeID, let i = refineModules.firstIndex(of: current), i > 0 {
            refineModules.swapAt(0, i)
        }
        while let moduleID = refineModules.first {
            let documents = indexes[moduleID]?.documents ?? []
            let server = usesServerAI
            let night = nightPlan
            let extra: (IndexedDocument) -> Bool = { [self] in Self.needsNightWork($0, night) || Self.needsSupplement($0, docAnnotations(moduleID, $0.relativePath)) }
            let candidates = documents.filter { isOpen($0, plan: night, moduleID: moduleID) && !failedRefinements.contains($0.id) }
            if let next = candidates.first {
                if server {
                    let p = LocalAIRefinement.progress(documents, replacingApple: true)
                    let open = documents.filter { !LocalAIRefinement.needsRefinement($0, replacingApple: true) && extra($0) }.count
                    refinement[moduleID] = (done: max(0, p.done - open), total: p.total)
                } else {
                    let total = documents.filter { $0.notes != nil && !$0.topics.isEmpty }.count
                    refinement[moduleID] = (done: total - candidates.count, total: total)
                }
                return (moduleID, next.id)
            }
            refineModules.removeFirst()
            refinement[moduleID] = nil
            queueKnowledge(moduleID)
        }
        return nil
    }

    // MARK: Modul-Wissen im Nachtlauf

    /// Modul fertig ausgewertet: im Nachtlauf einmal je Zeitraum das Modul-Wissen verbessern lassen.
    private func queueKnowledge(_ moduleID: UUID) {
        guard usesServerAI, nightPlan != nil, model?.settings.localAI.schedule.improveKnowledge == true else { return }
        if knowledgeWindow != scheduledRunUntil { knowledgeWindow = scheduledRunUntil; knowledgeDone = [] }
        guard !knowledgeDone.contains(moduleID), !knowledgeQueue.contains(moduleID),
              let index = indexes[moduleID], knowledgeJob(moduleID, index: index) != nil else { return }
        knowledgeQueue.append(moduleID)
    }

    private func nextKnowledgeJob() -> UUID? {
        guard nightPlan != nil, refinementEnabled, !knowledgeQueue.isEmpty else { knowledgeQueue = []; return nil }
        return knowledgeQueue.removeFirst()
    }

    /// Was am Modul-Wissen zu tun ist; nil, wenn sich seit dem letzten Mal nichts geändert hat oder es nichts zu verbessern gibt.
    private func knowledgeJob(_ moduleID: UUID, index: ModuleIndex) -> (url: URL, title: String, text: String, material: String)? {
        guard let model else { return nil }
        let url = ModuleKnowledge.locate(base: model.paths.base, moduleID: moduleID, graph: model.graph)
        let title = model.graph[moduleID]?.title ?? "Modul"
        let existing = ModuleKnowledge.read(url)
        if let existing {
            guard !ModuleKnowledge.isLean(existing) else { return nil }
        } else {
            guard index.documents.contains(where: { [.lecture, .script, .exercise].contains($0.resolvedKind) }) else { return nil }
        }
        let material = ModuleKnowledge.material(index)
        guard !material.isEmpty,
              !KnowledgeState(paths: model.paths).isCurrent(moduleID, material: material, fileExists: existing != nil) else { return nil }
        return (url, title, existing ?? ModuleKnowledge.skeleton(title: title, moduleID: moduleID, date: ModuleKnowledge.today()), material)
    }

    /// Kurzbeschreibung (nur Entwurf oder KI-Text) und belegte Notizen im keep-Bereich von `Modul.md` – nie auto-Abschnitte,
    /// nie Verwaltungsordner. Module ohne Datei bekommen eine, wenn sie Lernstoff enthalten.
    private func improveKnowledge(_ moduleID: UUID) async {
        knowledgeDone.insert(moduleID)
        guard let model, nightPlan != nil, let index = await loadIndex(for: moduleID),
              let (url, title, text, material) = knowledgeJob(moduleID, index: index) else { return }
        let date = ModuleKnowledge.today()
        var ai = model.settings.localAI.nightRun(override: nightModelOverride)
        ai.preset = .thorough
        refiningFile = "Modul-Wissen: \(title)"
        usedModels.insert(ai.model)
        let prompt = ModuleKnowledge.improvePrompt(moduleTitle: title, knowledge: ModuleKnowledge.digest(text, limit: 5_000), material: material,
                                                   existingNotes: ModuleKnowledge.keep("notizen", in: text) ?? "",
                                                   replaceSummary: ModuleKnowledge.summaryIsReplaceable(text))
        do {
            let reply = try await LocalAIEngine(settings: ai, timeout: 1_800).client.chat(AIChatRequest(system: LocalAIPrompts.system, prompt: prompt,
                                                                                  schema: ModuleKnowledge.improveSchema, maxTokens: 2_400, temperature: 0.3))
            let improvement = ModuleKnowledge.parseImprovement(reply, index: index, model: ai.model, date: date)
            try Task.checkCancellation()
            // Datei erneut lesen: Moritz oder „Merken“ könnten sie inzwischen geändert haben.
            let latest = ModuleKnowledge.read(url) ?? text
            let updated = ModuleKnowledge.applying(improvement, to: latest, model: ai.model, date: date)
            if updated != latest { try ModuleKnowledge.write(updated, to: url) }
            KnowledgeState(paths: model.paths).save(moduleID, material: material, fileExists: ModuleKnowledge.read(url) != nil)
            logger.info("Modul-Wissen verbessert: \(improvement.notes.count) Notiz(en)")
        } catch where Task.isCancelled {
            // Unterbrochen (z. B. Netzteil weg): dieses Modul beim Weitermachen erneut.
            knowledgeDone.remove(moduleID)
        } catch let error as LocalAIError where error.kind == .unreachable || error.kind == .model || error.kind == .cancelled {
            if error.kind != .cancelled { aiLastError = error.message }
            stopRefinement()
        } catch {
            logger.notice("Modul-Wissen nicht verbessert: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Was der Nachtlauf an schon ausgewerteten Dateien zusätzlich erledigt: fehlende Karten vorbereiten und, nur mit
    /// `improveDayFiles`, vertiefen (`deep`) bzw. mit dem Nachtmodell nachbessern (`upgrade`).
    struct NightPlan: Sendable, Equatable {
        var model: String
        var deep: Bool
        var cards: Bool
        /// Dateien, die ein anderes Modell ausgewertet hat, mit dem Nachtmodell neu auswerten.
        var upgrade: Bool
        /// Mit Ersatzmodell: nur Dateien dieses Modells (Tagesmodell) nachbessern, nie Ergebnisse eines größeren überschreiben.
        var upgradeOnlyFrom: String?
    }

    /// Nur während des geplanten Durchlaufs.
    var nightPlan: NightPlan? {
        scheduledRunUntil == nil ? nil : planForNight()
    }

    private func planForNight() -> NightPlan? {
        guard let ai = model?.settings.localAI else { return nil }
        let night = ai.nightRun(override: nightModelOverride).model
        return NightPlan(model: night, deep: ai.schedule.improveDayFiles && ai.schedule.deepAnalysis, cards: ai.schedule.prepareCards,
                         upgrade: ai.schedule.improveDayFiles && !ai.nightModel.isEmpty && !LocalAISetup.sameModel(night, ai.model),
                         upgradeOnlyFrom: nightModelOverride == nil ? nil : ai.model)
    }

    /// Hat der Nachtlauf an dieser (schon ausgewerteten) Datei noch etwas zu tun?
    nonisolated static func needsNightWork(_ document: IndexedDocument, _ plan: NightPlan?) -> Bool {
        guard let plan, let notes = document.notes, notes.aiRefinedAt != nil, document.kind != .organisational, document.pageCount > 0,
              !LocalAIRefinement.isFinal(document) else { return false }
        if needsUpgrade(document, plan) { return true }
        if plan.deep && notes.aiDepth != "deep" { return true }
        return plan.cards && notes.aiCards == nil
    }

    nonisolated static func needsUpgrade(_ document: IndexedDocument, _ plan: NightPlan) -> Bool {
        guard plan.upgrade, needsUpgrade(document, to: plan.model) else { return false }
        return plan.upgradeOnlyFrom.map { LocalAISetup.sameModel(document.notes?.aiModel ?? "", $0) } ?? true
    }

    nonisolated static func needsUpgrade(_ document: IndexedDocument, to model: String?) -> Bool {
        guard let model, let used = document.notes?.aiModel, document.notes?.aiRefinedAt != nil, !LocalAIRefinement.isFinal(document) else { return false }
        return used != "Apple Intelligence" && !LocalAISetup.sameModel(used, model)
    }

    static func needsRefinement(_ document: IndexedDocument) -> Bool {
        guard let notes = document.notes, notes.aiRefinedAt == nil || !LocalAIRefinement.matchesContent(document) else { return false }
        return !document.topics.isEmpty && !notes.digests.isEmpty
    }

    /// Wertet eine Datei mit dem lokalen KI-Server aus (Ollama / LM Studio): Kurzfassungen, Stichpunkte,
    /// Begriffe, Klausur-Schwerpunkte, Überblick – mit Seitenbildern für Scans und Grafiken.
    private func refineWithServer(moduleID: UUID, documentID: UUID) async {
        guard let model, let document = indexes[moduleID]?.documents.first(where: { $0.id == documentID }),
              let moduleURL = model.resolveURL(for: moduleID) else {
            failedRefinements.insert(documentID)
            return
        }
        var ai = model.settings.localAI
        let night = nightPlan
        // Im geplanten Durchlauf: Nachtmodell und auf Wunsch gründlicher, Zeit spielt dann keine Rolle.
        if night != nil {
            ai = ai.nightRun(override: nightModelOverride)
            if ai.schedule.thorough || ai.schedule.deepAnalysis { ai.preset = .thorough }
        }
        let journal = ReplyJournal(paths: model.paths, document: document)
        let engine = LocalAIEngine(settings: ai, timeout: night == nil ? 300 : 1_800, journal: journal)
        usedModels.insert(ai.model)
        let access = SecurityScopedAccess(moduleURL)
        refiningFile = LocalAIEngine.title(of: document)
        do {
            let fileURL = access.url.appending(path: document.relativePath)
            var updated = document
            // Notizen neu, wenn noch keine da sind, ein anderes Modell nachgebessert wird oder die Tiefenanalyse fehlt.
            let redoNotes = LocalAIRefinement.needsRefinement(document, replacingApple: true)
                || (night.map { Self.needsUpgrade(document, $0) || ($0.deep && document.notes?.aiDepth != "deep") } ?? false)
            let annotations = docAnnotations(moduleID, document.relativePath)
            let title = model.graph[moduleID]?.title ?? ""
            if redoNotes {
                updated = try await engine.refine(document, fileURL: fileURL, depth: night != nil && ai.schedule.deepAnalysis ? .deep : .standard, annotations: annotations)
            } else if Self.needsSupplement(document, annotations) {
                updated = try await engine.supplement(document, fileURL: fileURL, moduleTitle: title, annotations: annotations)
            }
            if let night, night.cards, updated.notes != nil, redoNotes || (updated.notes?.aiCards == nil && !LocalAIRefinement.isFinal(document)) {
                let cards = try await engine.prepareCards(for: updated, fileURL: fileURL, moduleTitle: title, annotations: annotations)
                updated.notes?.aiCards = cards
                updated.notes?.aiCardsModel = ai.model
            }
            withExtendedLifetime(access) {}
            try Task.checkCancellation()
            updated.notes?.aiFailures = nil
            let finished = updated
            var saved = false
            _ = try await mutateIndex(moduleID) { index in
                guard let d = index.documents.firstIndex(where: { $0.id == documentID }) else { return }
                let now = index.documents[d]
                if now.fingerprint == document.fingerprint {
                    index.documents[d] = finished
                } else if now.contentHash != nil, now.contentHash == document.contentHash, now.analyzedAt == document.analyzedAt {
                    // Neues Datum oder neuer Name, aber gleicher Inhalt (z. B. iCloud): Das Ergebnis gilt weiter.
                    index.documents[d].notes = finished.notes
                } else { return }
                saved = true
            }
            guard saved else { return }
            ReplyJournal.remove(model.paths, documentID)
            runStats.refined += 1
            aiLastError = nil
        } catch where Task.isCancelled {
            // Angehalten oder Stromschutz: Die Datei ist weder fertig noch fehlgeschlagen und kommt später erneut dran.
            logger.notice("KI-Auswertung unterbrochen")
        } catch let error as LocalAIError where error.kind == .unreachable || error.kind == .model || error.kind == .cancelled {
            // Server aus oder Modell fehlt: nicht jede Datei einzeln scheitern lassen, sondern anhalten.
            if error.kind != .cancelled { aiLastError = error.message }
            logger.notice("Lokale KI angehalten: \(error.message, privacy: .public)")
            stopRefinement()
        } catch {
            failedRefinements.insert(documentID)
            journal.dropLast()
            _ = try? await mutateIndex(moduleID) { index in
                guard let d = index.documents.firstIndex(where: { $0.id == documentID && $0.contentHash == document.contentHash }) else { return }
                let failures = index.documents[d].notes?.aiFailures ?? 0
                index.documents[d].notes?.aiFailures = failures + 1
            }
            runStats.failed += 1
            logger.notice("KI-Auswertung übersprungen: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Formuliert Themen-Kurzfassungen und den Überblick einer Datei mit dem lokalen Sprachmodell.
    private func refine(moduleID: UUID, documentID: UUID) async {
        if usesServerAI {
            await refineWithServer(moduleID: moduleID, documentID: documentID)
            return
        }
        guard let model, let writer = LocalAINoteWriterFactory.make(),
              let document = indexes[moduleID]?.documents.first(where: { $0.id == documentID }),
              let notes = document.notes, let moduleURL = model.resolveURL(for: moduleID) else {
            failedRefinements.insert(documentID)
            return
        }
        let fileURL = moduleURL.appending(path: document.relativePath)
        let access = SecurityScopedAccess(moduleURL)
        let title = ModuleOutline.labeledTitle(of: document)
        let topicsByID = Dictionary(document.topics.flatMap(\.flattened).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let type = document.fileType
        var digests = notes.digests
        for i in digests.indices.prefix(16) {
            guard digests[i].aiSummary == nil, let topic = topicsByID[digests[i].topicID] else { continue }
            let pages = topic.pageIndex...max(topic.pageIndex, topic.endPageIndex ?? topic.pageIndex)
            let source = await Task.detached(priority: .utility) {
                SourceText.load(fileURL, type: type, pages: pages)
            }.value
            guard source.count >= 120 else { continue }
            if let text = try? await writer.summarize(topicTitle: topic.title, documentTitle: title, sourceText: source),
               text.count >= 20 {
                digests[i].aiSummary = text
            }
            // Analyse hat Vorrang: neue Arbeit in der Warteschlange → später weitermachen.
            if !queue.isEmpty || Task.isCancelled { break }
        }
        withExtendedLifetime(access) {}
        let summaries = digests.map { "\($0.title): \($0.aiSummary ?? $0.summary)" }
        let overview = try? await writer.overview(documentTitle: title, topicSummaries: summaries)
        let finished = !Task.isCancelled && (queue.isEmpty || digests.allSatisfy { $0.aiSummary != nil })
        do {
            _ = try await mutateIndex(moduleID) { index in
                guard let d = index.documents.firstIndex(where: { $0.id == documentID }),
                      index.documents[d].fingerprint == document.fingerprint else { return }
                index.documents[d].notes?.digests = digests
                if let overview, overview.count >= 40 { index.documents[d].notes?.aiOverview = overview }
                if finished {
                    index.documents[d].notes?.aiRefinedAt = Date()
                    index.documents[d].notes?.aiModel = "Apple Intelligence"
                    index.documents[d].notes?.aiSourceHash = document.contentHash
                }
            }
        } catch {
            failedRefinements.insert(documentID)
        }
    }

    // MARK: Optionaler KI-Hook

    private func serverExplanation(for topicID: UUID, in moduleID: UUID, settings: LocalAISettings) async -> String? {
        guard settings.isServerConfigured, let model, let index = await loadIndex(for: moduleID),
              let found = index.topic(withID: topicID) else { return nil }
        let (topic, document) = found
        if let cached = topic.aiExplanation { return cached }
        guard let moduleURL = model.resolveURL(for: moduleID) else { return nil }
        let access = SecurityScopedAccess(moduleURL)
        let fileURL = access.url.appending(path: document.relativePath)
        let pages = topic.pageIndex...max(topic.pageIndex, topic.endPageIndex ?? topic.pageIndex)
        let type = document.fileType
        let source = await Task.detached(priority: .userInitiated) { SourceText.load(fileURL, type: type, pages: pages) }.value
        defer { withExtendedLifetime(access) {} }
        do {
            await model.annotations.load(moduleID)
            let text = try await LocalAIEngine(settings: settings.forRole(.chat)).explain(topic: topic, sourceText: source, fileURL: fileURL, type: type,
                                                                                           annotations: docAnnotations(moduleID, document.relativePath))
            guard text.count >= 20 else { return nil }
            _ = try await mutateIndex(moduleID) { $0.updateTopic(topicID) { $0.aiExplanation = text } }
            return text
        } catch {
            aiLastError = (error as? LocalAIError)?.message
            logger.notice("KI-Erklärung nicht möglich: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Erklärung zu einem Thema vom lokalen Sprachmodell – nur wenn in den Einstellungen aktiviert
    /// und auf dem Mac verfügbar. Ergebnis wird im Index gespeichert. Ohne KI: `nil`
    /// (die Stichpunkt-Karte nutzt dann die deterministische Zusammenfassung).
    func aiExplanation(for topicID: UUID, in moduleID: UUID) async -> String? {
        guard let model, model.settings.localAI.explanations else { return nil }
        let ai = model.settings.localAI
        if ai.provider.usesServer { return await serverExplanation(for: topicID, in: moduleID, settings: ai) }
        guard ai.provider == .apple,
              let summarizer = LocalAISummarizerFactory.make(),
              let index = await loadIndex(for: moduleID),
              let found = index.topic(withID: topicID) else { return nil }
        let (topic, document) = found
        if let cached = topic.aiExplanation { return cached }
        guard let moduleURL = model.resolveURL(for: moduleID) else { return nil }
        let fileURL = moduleURL.appending(path: document.relativePath)
        let access = SecurityScopedAccess(moduleURL)
        let pages = topic.pageIndex...max(topic.pageIndex, topic.endPageIndex ?? topic.pageIndex)
        let type = document.fileType
        let source = await Task.detached(priority: .userInitiated) {
            SourceText.load(fileURL, type: type, pages: pages)
        }.value
        withExtendedLifetime(access) {}
        do {
            let text = try await summarizer.refine(topicTitle: topic.title, keyPoints: topic.keyPoints, sourceText: source)
            guard !text.isEmpty else { return nil }
            _ = try await mutateIndex(moduleID) { $0.updateTopic(topicID) { $0.aiExplanation = text } }
            return text
        } catch {
            logger.notice("KI-Erklärung nicht möglich: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}

extension AnalysisCoordinator {
    /// Ist für Erklärungen auf Abruf eine KI eingerichtet?
    var explanationsAvailable: Bool {
        guard let ai = model?.settings.localAI, ai.explanations else { return false }
        switch ai.provider {
        case .off: return false
        case .apple: return LocalAIAvailability.isFoundationModelsAvailable
        case .ollama, .openAI: return ai.isServerConfigured
        }
    }
}

/// Lädt den Originaltext eines Seitenbereichs (für den KI-Hook).
enum SourceText {
    static func load(_ url: URL, type: DocumentFileType, pages: ClosedRange<Int>) -> String {
        if type == .pdf, let document = PDFDocument(url: url) {
            let upper = min(pages.upperBound, document.pageCount - 1)
            guard pages.lowerBound <= upper else { return "" }
            return (pages.lowerBound...upper).compactMap { document.page(at: $0)?.string }.joined(separator: "\n")
        }
        guard let extracted = try? DocumentAnalyzer.extractor(for: type).extract(from: url) else { return "" }
        return extracted.pages.filter { pages.contains($0.index) }.map(\.plainText).joined(separator: "\n")
    }
}

extension ModuleIndex {
    /// Findet ein Thema (beliebige Tiefe) samt Dokument.
    func topic(withID id: UUID) -> (Topic, IndexedDocument)? {
        for document in documents {
            if let topic = document.topics.lazy.flatMap(\.flattened).first(where: { $0.id == id }) {
                return (topic, document)
            }
        }
        return nil
    }

    /// Ändert ein Thema (beliebige Tiefe) in-place.
    mutating func updateTopic(_ id: UUID, _ change: (inout Topic) -> Void) {
        func update(_ topics: inout [Topic]) -> Bool {
            for i in topics.indices {
                if topics[i].id == id { change(&topics[i]); return true }
                if update(&topics[i].subtopics) { return true }
            }
            return false
        }
        for d in documents.indices where update(&documents[d].topics) { return }
    }
}
