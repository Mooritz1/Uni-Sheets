import Foundation
import Observation
import OSLog

/// Hält den Lernfortschritt (Themenstatus, Lernkarten, erledigte Aufgaben) aller geöffneten Module
/// und speichert ihn gebündelt unter `Progress/<moduleID>.json`.
@MainActor
@Observable
final class StudyController {
    private(set) var progress: [UUID: StudyProgress] = [:]

    @ObservationIgnored private let paths: AppSupportPaths
    @ObservationIgnored private let files: JSONFileStore
    @ObservationIgnored private var saveTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var loading: Set<UUID> = []
    @ObservationIgnored private let logger = Logger(subsystem: "de.unisheets.app", category: "Study")
    /// Uhr (für Tests austauschbar).
    @ObservationIgnored var now: () -> Date = { Date() }

    init(paths: AppSupportPaths, files: JSONFileStore) {
        self.paths = paths
        self.files = files
    }

    /// Fortschritt eines Moduls (leer, solange noch nicht geladen).
    func progress(for moduleID: UUID) -> StudyProgress {
        progress[moduleID] ?? StudyProgress(moduleNodeID: moduleID)
    }

    func load(_ moduleID: UUID) async {
        guard progress[moduleID] == nil, loading.insert(moduleID).inserted else { return }
        defer { loading.remove(moduleID) }
        let loaded = await files.load(StudyProgress.self, from: paths.progressFile(for: moduleID))
        if progress[moduleID] == nil { progress[moduleID] = loaded ?? StudyProgress(moduleNodeID: moduleID) }
    }

    // MARK: Änderungen

    func setStatus(_ status: TopicStatus, documentPath: String, topicTitle: String, in moduleID: UUID) {
        mutate(moduleID) { p in
            let key = StudyProgress.topicKey(documentPath: documentPath, topicTitle: topicTitle)
            if status == .new { p.topics[key] = nil } else { p.topics[key] = status }
        }
    }

    func toggleTask(documentPath: String, number: String, in moduleID: UUID) {
        mutate(moduleID) { p in
            let key = StudyProgress.taskKey(documentPath: documentPath, number: number)
            if p.doneTasks.contains(key) { p.doneTasks.remove(key) } else { p.doneTasks.insert(key) }
        }
    }

    func review(card key: String, knewIt: Bool, in moduleID: UUID) {
        let date = now()
        mutate(moduleID) { p in
            p.cards[key] = (p.cards[key] ?? CardState()).reviewed(knewIt: knewIt, at: date)
        }
    }

    func resetCards(in moduleID: UUID) {
        mutate(moduleID) { $0.cards = [:] }
    }

    /// Dateien im Modul umbenannt/verschoben: Lernstand zieht mit um.
    func renamePaths(_ renames: [String: String], in moduleID: UUID) async {
        await load(moduleID)
        let after = progress(for: moduleID).renamingPaths(renames)
        if after != progress(for: moduleID) { mutate(moduleID) { $0 = after } }
    }

    /// Modul entfernt: Fortschritt verwerfen.
    func forget(_ moduleID: UUID) {
        progress[moduleID] = nil
        saveTasks[moduleID]?.cancel()
        Task { try? await files.delete(paths.progressFile(for: moduleID)) }
    }

    func flush() async {
        for (id, task) in saveTasks {
            task.cancel()
            if let value = progress[id] { try? await files.save(value, to: paths.progressFile(for: id)) }
        }
        saveTasks = [:]
    }

    /// Ersetzt den Stand eines Moduls komplett (Übertragungsdatei-Import).
    func replace(_ value: StudyProgress) {
        mutate(value.moduleNodeID) { $0 = value }
    }

    private func mutate(_ moduleID: UUID, _ change: (inout StudyProgress) -> Void) {
        var value = progress(for: moduleID)
        change(&value)
        progress[moduleID] = value
        saveTasks[moduleID]?.cancel()
        let url = paths.progressFile(for: moduleID)
        let files = self.files
        saveTasks[moduleID] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            do { try await files.save(value, to: url) } catch {
                self?.logger.error("Lernfortschritt nicht gespeichert: \(error.localizedDescription, privacy: .public)")
            }
            self?.saveTasks[moduleID] = nil
        }
    }
}
