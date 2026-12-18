import Foundation
import Observation
import OSLog

/// Hält die eigenen Ergänzungen (Titel, Lesezeichen, Markierungen, Kommentare, Mitschriften) aller geöffneten
/// Module und speichert sie gebündelt unter `Annotations/<moduleID>.json`. Mitschrift-Dateien werden nach
/// `Handnotes/<moduleID>/` kopiert (die Originale bleiben unberührt).
@MainActor
@Observable
final class AnnotationsController {
    private(set) var annotations: [UUID: ModuleAnnotations] = [:]
    /// Gibt es etwas zum Rückgängigmachen (Strg/⌘Z)?
    private(set) var canUndo = false

    @ObservationIgnored private let paths: AppSupportPaths
    @ObservationIgnored private let files: JSONFileStore
    @ObservationIgnored private var saveTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var loading: Set<UUID> = []
    @ObservationIgnored private var undoStack: [(moduleID: UUID, value: ModuleAnnotations)] = []
    @ObservationIgnored private let logger = Logger(subsystem: "de.unisheets.app", category: "Annotations")

    init(paths: AppSupportPaths, files: JSONFileStore) {
        self.paths = paths
        self.files = files
    }

    func annotations(for moduleID: UUID) -> ModuleAnnotations {
        annotations[moduleID] ?? ModuleAnnotations(moduleNodeID: moduleID)
    }

    func load(_ moduleID: UUID) async {
        guard annotations[moduleID] == nil, loading.insert(moduleID).inserted else { return }
        defer { loading.remove(moduleID) }
        let loaded = await files.load(ModuleAnnotations.self, from: paths.annotationsFile(for: moduleID))
        if annotations[moduleID] == nil {
            var value = loaded ?? ModuleAnnotations(moduleNodeID: moduleID)
            if value.moduleNodeID.isEmpty { value.moduleNodeID = moduleID.uuidString.lowercased() }
            annotations[moduleID] = value
        }
    }

    // MARK: Änderungen

    /// Ändert die Ergänzungen einer Datei. `undoable`: ⌘Z nimmt die Änderung zurück.
    func change(_ moduleID: UUID, path: String, undoable: Bool = true, _ change: (inout DocAnnotations) -> Void) {
        let before = annotations(for: moduleID)
        if undoable {
            undoStack.append((moduleID, before))
            if undoStack.count > 40 { undoStack.removeFirst() }
            canUndo = true
        }
        commit(moduleID, before.updating(path, change))
    }

    /// Ändert die Anordnung der Seitenleiste (Dateien/Abschnitte). ⌘Z nimmt die Änderung zurück.
    func changeLayout(_ moduleID: UUID, undoable: Bool = true, _ change: (inout ModuleLayout) -> Void) {
        let before = annotations(for: moduleID)
        if undoable {
            undoStack.append((moduleID, before))
            if undoStack.count > 40 { undoStack.removeFirst() }
            canUndo = true
        }
        commit(moduleID, before.updatingLayout(change))
    }

    /// Dateien im Modul umbenannt/verschoben: Ergänzungen und Anordnung ziehen mit um (ältere Rückgängig-Stände kennen nur die alten Pfade).
    func renamePaths(_ renames: [String: String], in moduleID: UUID) async {
        await load(moduleID)
        let before = annotations(for: moduleID)
        let after = before.renamingPaths(renames)
        guard after != before else { return }
        undoStack.removeAll { $0.moduleID == moduleID }
        canUndo = !undoStack.isEmpty
        commit(moduleID, after)
    }

    @discardableResult
    func undo(in moduleID: UUID) -> Bool {
        guard let at = undoStack.lastIndex(where: { $0.moduleID == moduleID }) else { return false }
        let entry = undoStack.remove(at: at)
        canUndo = !undoStack.isEmpty
        commit(moduleID, entry.value)
        return true
    }

    // MARK: Mitschriften

    /// Kopiert Dateien (Foto, Scan, PDF) in den App-Ordner. Nicht unterstützte Dateien werden übersprungen.
    func importHandnotes(_ urls: [URL], moduleID: UUID, pageIndex: Int?, markID: String? = nil) -> [Handnote] {
        let directory = paths.handnotesDirectory(for: moduleID)
        var result: [Handnote] = []
        for url in urls {
            guard let kind = AnnotationLogic.handnoteKind(for: url.lastPathComponent) else { continue }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let id = AnnotationLogic.newID()
            let name = "\(id).\(url.pathExtension.lowercased())"
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: url, to: directory.appending(path: name))
            } catch {
                logger.error("Mitschrift nicht kopiert: \(error.localizedDescription, privacy: .public)")
                continue
            }
            result.append(Handnote(id: id, title: url.deletingPathExtension().lastPathComponent, fileName: name, kind: kind,
                                   pageIndex: pageIndex, markID: markID, createdAt: AnnotationLogic.nowISO()))
        }
        return result
    }

    func handnoteURL(_ note: Handnote, moduleID: UUID) -> URL {
        paths.handnotesDirectory(for: moduleID).appending(path: note.fileName)
    }

    func deleteHandnoteFile(_ note: Handnote, moduleID: UUID) {
        try? FileManager.default.removeItem(at: handnoteURL(note, moduleID: moduleID))
    }

    // MARK: Lebenszyklus

    /// Modul entfernt: Ergänzungen und Mitschrift-Kopien verwerfen.
    func forget(_ moduleID: UUID) {
        annotations[moduleID] = nil
        saveTasks[moduleID]?.cancel()
        undoStack.removeAll { $0.moduleID == moduleID }
        canUndo = !undoStack.isEmpty
        let file = paths.annotationsFile(for: moduleID)
        let folder = paths.handnotesDirectory(for: moduleID)
        Task {
            try? await files.delete(file)
            try? FileManager.default.removeItem(at: folder)
        }
    }

    func flush() async {
        for (id, task) in saveTasks {
            task.cancel()
            if let value = annotations[id] { try? await files.save(value, to: paths.annotationsFile(for: id)) }
        }
        saveTasks = [:]
    }

    private func commit(_ moduleID: UUID, _ value: ModuleAnnotations) {
        annotations[moduleID] = value
        saveTasks[moduleID]?.cancel()
        let url = paths.annotationsFile(for: moduleID)
        let files = self.files
        saveTasks[moduleID] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            do { try await files.save(value, to: url) } catch {
                self?.logger.error("Ergänzungen nicht gespeichert: \(error.localizedDescription, privacy: .public)")
            }
            self?.saveTasks[moduleID] = nil
        }
    }
}
