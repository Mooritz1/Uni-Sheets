import Foundation
import Observation
import OSLog

/// Eigene Notizen und freie Termine je Modul (`Plans/<moduleID>.json`), Termin-Ordner im Finder
/// und Kalender-Export. Änderungen werden gebündelt gespeichert (500 ms).
@MainActor
@Observable
final class PlannerController {
    /// Letzte Zuordnung von Dateien zu einem Termin, solange sie sich rückgängig machen lässt.
    struct Placement: Equatable {
        var eventID: UUID
        var eventTitle: String
        var records: [EventFolderManager.Record]
        var movedCount: Int { records.filter { $0.kind == .moved }.count }
        var copiedCount: Int { records.count - movedCount }
    }

    private(set) var plans: [UUID: ModulePlan] = [:]
    private(set) var lastPlacement: [UUID: Placement] = [:]

    @ObservationIgnored private let paths: AppSupportPaths
    @ObservationIgnored private let files: JSONFileStore
    @ObservationIgnored private let exporter = ExamCalendarExporter()
    @ObservationIgnored private var saveTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var loading: Set<UUID> = []
    @ObservationIgnored private let logger = Logger(subsystem: "de.unisheets.app", category: "Planner")
    /// Wird nach Datei-Änderungen im Modul aufgerufen (z. B. Neuanalyse anstoßen).
    @ObservationIgnored var onModuleFilesChanged: (UUID) -> Void = { _ in }

    init(paths: AppSupportPaths, files: JSONFileStore) {
        self.paths = paths
        self.files = files
    }

    func plan(for moduleID: UUID) -> ModulePlan { plans[moduleID] ?? ModulePlan(moduleNodeID: moduleID) }

    func load(_ moduleID: UUID) async {
        guard plans[moduleID] == nil, loading.insert(moduleID).inserted else { return }
        defer { loading.remove(moduleID) }
        let loaded = await files.load(ModulePlan.self, from: paths.planFile(for: moduleID))
        if plans[moduleID] == nil { plans[moduleID] = loaded ?? ModulePlan(moduleNodeID: moduleID) }
    }

    // MARK: Notizen

    func setNotes(_ text: String, for moduleID: UUID) {
        guard plan(for: moduleID).notes != text else { return }
        mutate(moduleID) { $0.notes = text }
    }

    // MARK: Termine

    @discardableResult
    func addEvent(_ event: ModuleEvent, to moduleID: UUID) -> ModuleEvent {
        mutate(moduleID) { $0.events.append(event) }
        return event
    }

    func updateEvent(_ event: ModuleEvent, in moduleID: UUID) {
        mutate(moduleID) { plan in
            if let i = plan.events.firstIndex(where: { $0.id == event.id }) { plan.events[i] = event }
        }
    }

    /// Entfernt den Termin aus der App (und dessen Kalendereintrag). Der Ordner mit den Dateien bleibt im Finder.
    func removeEvent(_ eventID: UUID, in moduleID: UUID) {
        guard let event = plan(for: moduleID).events.first(where: { $0.id == eventID }) else { return }
        mutate(moduleID) { $0.events.removeAll { $0.id == eventID } }
        if lastPlacement[moduleID]?.eventID == eventID { lastPlacement[moduleID] = nil }
        if let identifier = event.calendarEventIdentifier, ExamCalendarExporter.hasAccess {
            let exporter = self.exporter
            Task { try? await exporter.removeEvent(identifier: identifier) }
        }
    }

    func forget(_ moduleID: UUID) {
        plans[moduleID] = nil
        lastPlacement[moduleID] = nil
        saveTasks[moduleID]?.cancel()
        Task { try? await files.delete(paths.planFile(for: moduleID)) }
    }

    // MARK: Ordner & Dateien

    /// Ordner des Termins im Finder (nil, wenn keiner angelegt oder das Modul virtuell ist).
    func folderURL(for event: ModuleEvent, moduleURL: URL?) -> URL? {
        guard let name = event.folderName, let moduleURL else { return nil }
        return moduleURL.appending(path: name, directoryHint: .isDirectory)
    }

    /// Legt den Ordner an (falls noch nicht vorhanden bzw. inzwischen gelöscht) und speichert den Namen.
    @discardableResult
    func ensureFolder(for eventID: UUID, in moduleID: UUID, moduleURL: URL) throws -> URL {
        guard let event = plan(for: moduleID).events.first(where: { $0.id == eventID }) else {
            throw EventFolderManager.FolderError.outsideModule
        }
        let access = SecurityScopedAccess(moduleURL)
        defer { withExtendedLifetime(access) {} }
        if let url = folderURL(for: event, moduleURL: moduleURL),
           FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            return url
        }
        let name = try EventFolderManager.createFolder(titled: event.title, in: moduleURL)
        var updated = event
        updated.folderName = name
        updateEvent(updated, in: moduleID)
        onModuleFilesChanged(moduleID)
        return moduleURL.appending(path: name, directoryHint: .isDirectory)
    }

    /// Nach Umbenennung des Termins folgt der Ordner dem neuen Titel.
    func renameEvent(_ eventID: UUID, to title: String, in moduleID: UUID, moduleURL: URL?) throws {
        guard var event = plan(for: moduleID).events.first(where: { $0.id == eventID }) else { return }
        event.title = title
        if let moduleURL, let folder = event.folderName {
            let access = SecurityScopedAccess(moduleURL)
            defer { withExtendedLifetime(access) {} }
            event.folderName = try EventFolderManager.renameFolder(folder, toTitle: title, in: moduleURL)
            onModuleFilesChanged(moduleID)
        }
        updateEvent(event, in: moduleID)
    }

    /// Ordnet Dateien dem Termin zu (Modul-Dateien werden verschoben, fremde kopiert). Legt den Ordner bei Bedarf an.
    func place(_ urls: [URL], into eventID: UUID, in moduleID: UUID, moduleURL: URL) throws {
        let folder = try ensureFolder(for: eventID, in: moduleID, moduleURL: moduleURL)
        let access = SecurityScopedAccess(moduleURL)
        defer { withExtendedLifetime(access) {} }
        let records = try EventFolderManager.place(urls, intoFolder: folder, module: moduleURL)
        guard !records.isEmpty else { return }
        let title = plan(for: moduleID).events.first { $0.id == eventID }?.title ?? ""
        lastPlacement[moduleID] = Placement(eventID: eventID, eventTitle: title, records: records)
        onModuleFilesChanged(moduleID)
    }

    func undoLastPlacement(in moduleID: UUID, moduleURL: URL?) throws {
        guard let placement = lastPlacement[moduleID] else { return }
        let access = moduleURL.map(SecurityScopedAccess.init)
        defer { withExtendedLifetime(access) {} }
        try EventFolderManager.undo(placement.records)
        lastPlacement[moduleID] = nil
        onModuleFilesChanged(moduleID)
    }

    func dismissUndo(for moduleID: UUID) { lastPlacement[moduleID] = nil }

    // MARK: Kalender

    func exportToCalendar(_ eventID: UUID, in moduleID: UUID, moduleName: String) async throws {
        guard let event = plan(for: moduleID).events.first(where: { $0.id == eventID }), let date = event.date else { return }
        let draft = ExamEventDraft(title: "\(event.title): \(moduleName)", date: date, hasTime: event.hasTime,
                                   durationMinutes: event.durationMinutes, location: event.location,
                                   notes: event.note.isEmpty ? "Erstellt von Uni-Sheets." : event.note)
        let identifier = try await exporter.export(draft, existingIdentifier: event.calendarEventIdentifier)
        if var current = plan(for: moduleID).events.first(where: { $0.id == eventID }), current.calendarEventIdentifier != identifier {
            current.calendarEventIdentifier = identifier
            updateEvent(current, in: moduleID)
        }
    }

    func removeFromCalendar(_ eventID: UUID, in moduleID: UUID) async throws {
        guard var event = plan(for: moduleID).events.first(where: { $0.id == eventID }),
              let identifier = event.calendarEventIdentifier else { return }
        try await exporter.removeEvent(identifier: identifier)
        event.calendarEventIdentifier = nil
        updateEvent(event, in: moduleID)
    }

    // MARK: Speichern

    func flush() async {
        for (id, task) in saveTasks {
            task.cancel()
            if let value = plans[id] { try? await files.save(value, to: paths.planFile(for: id)) }
        }
        saveTasks = [:]
    }

    /// Ersetzt den Stand eines Moduls komplett (Übertragungsdatei-Import).
    func replace(_ value: ModulePlan) {
        mutate(value.moduleNodeID) { $0 = value }
    }

    private func mutate(_ moduleID: UUID, _ change: (inout ModulePlan) -> Void) {
        var value = plan(for: moduleID)
        change(&value)
        plans[moduleID] = value
        saveTasks[moduleID]?.cancel()
        let url = paths.planFile(for: moduleID)
        let files = self.files
        saveTasks[moduleID] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            do { try await files.save(value, to: url) } catch {
                self?.logger.error("Plan nicht gespeichert: \(error.localizedDescription, privacy: .public)")
            }
            self?.saveTasks[moduleID] = nil
        }
    }
}
