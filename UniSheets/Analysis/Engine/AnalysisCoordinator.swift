import Foundation
import Observation
import OSLog
import PDFKit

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

    var isWorking: Bool { !phases.values.allSatisfy { if case .failed = $0 { true } else { false } } }

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var queue: [UUID] = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private let engine: ModuleAnalysisEngine
    @ObservationIgnored private let exporter = ExamCalendarExporter()
    @ObservationIgnored private let logger = Logger(subsystem: "de.unisheets.app", category: "AnalysisCoordinator")

    init(engine: ModuleAnalysisEngine = ModuleAnalysisEngine()) {
        self.engine = engine
    }

    func attach(_ model: AppModel) {
        self.model = model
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

    /// Erzwingt eine komplette Neuanalyse (alle Dateien), z. B. nach einem Update der Engine.
    func reanalyzeCompletely(_ moduleID: UUID) async {
        guard let model else { return }
        if var index = await loadIndex(for: moduleID) {
            index.documents = []
            index.groups = []
            indexes[moduleID] = index
            try? await model.indexStore.save(index)
        }
        enqueue(moduleID)
    }

    /// Modul wurde entfernt: Cache und Warteschlange bereinigen (Index-Datei löscht `AppModel`).
    func forget(_ moduleID: UUID) {
        queue.removeAll { $0 == moduleID }
        phases[moduleID] = nil
        indexes[moduleID] = nil
    }

    private func startWorkerIfNeeded() {
        guard worker == nil else { return }
        worker = Task { [weak self] in
            while let self, let next = self.dequeue() {
                await self.process(next)
            }
            self?.worker = nil
        }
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
                                         existing: existing, progress: progress)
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
                indexes[moduleID] = index
                try await model.indexStore.save(index)
                logger.info("Modul analysiert: \(result.analyzedFiles) Datei(en), \(result.failedFiles.count) Fehler")
            }
            phases[moduleID] = queue.contains(moduleID) ? .queued : nil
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

    private func mutateIndex(_ moduleID: UUID, _ change: (inout ModuleIndex) -> Void) async throws -> ModuleIndex {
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

    // MARK: Optionaler KI-Hook

    /// Erklärung zu einem Thema vom lokalen Sprachmodell – nur wenn in den Einstellungen aktiviert
    /// und auf dem Mac verfügbar. Ergebnis wird im Index gespeichert. Ohne KI: `nil`
    /// (die Stichpunkt-Karte nutzt dann die deterministische Zusammenfassung).
    func aiExplanation(for topicID: UUID, in moduleID: UUID) async -> String? {
        guard let model, model.settings.useLocalAIIfAvailable,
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
