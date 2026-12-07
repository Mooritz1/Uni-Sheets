import AppKit
import SwiftUI

/// Bereich „Planung“ im Modul: links die Termine (Vorleistung, Praktikum …) mit Ordner und Dateien,
/// rechts Raum für eigene Notizen und Kommentare zum Modul.
struct PlannerView: View {
    let node: BubbleNode
    let moduleURL: URL?
    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme
    @State private var editing: ModuleEvent?
    @State private var showsNewEvent = false
    @State private var moduleFiles: [URL] = []

    private var plan: ModulePlan { model.planner.plan(for: node.id) }

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            eventsColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            notesColumn
                .frame(minWidth: 260, idealWidth: 340, maxWidth: 420, maxHeight: .infinity)
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.bottom, Theme.Spacing.m)
        .overlay(alignment: .bottom) { undoBar }
        .task(id: node.id) { await model.planner.load(node.id); refreshFiles() }
    }

    // MARK: Termine

    private var eventsColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                HStack {
                    Text("Termine")
                        .font(.system(size: 15, weight: .semibold))
                    Text("neben der Klausur")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Button { showsNewEvent = true } label: {
                        Label("Termin hinzufügen", systemImage: "plus")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .glassCapsule(interactive: true)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showsNewEvent, arrowEdge: .bottom) {
                        EventEditor(event: nil, hasFolderSupport: moduleURL != nil) { created, wantsFolder in
                            showsNewEvent = false
                            create(created, withFolder: wantsFolder)
                        } onCancel: { showsNewEvent = false }
                    }
                }
                if plan.events.isEmpty {
                    emptyState
                } else {
                    ForEach(plan.sortedEvents) { event in
                        EventCard(event: event, moduleID: node.id, moduleTitle: node.title,
                                  moduleURL: moduleURL, moduleFiles: moduleFiles,
                                  onEdit: { editing = event }, onFilesChanged: refreshFiles)
                    }
                }
            }
            .padding(Theme.Spacing.xs)
        }
        .scrollIndicators(.hidden)
        .sheet(item: $editing) { event in
            EventEditor(event: event, hasFolderSupport: moduleURL != nil) { updated, _ in
                editing = nil
                save(updated, previous: event)
            } onCancel: { editing = nil } onDelete: {
                editing = nil
                model.planner.removeEvent(event.id, in: node.id)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.xs) {
            Image(systemName: "calendar.badge.plus")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
            Text("Noch keine weiteren Termine")
                .font(.system(size: 13, weight: .medium))
            Text("Lege z. B. eine Vorleistung oder ein Praktikum an – mit Datum und einem eigenen Ordner für die Vorbereitung.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
        }
        .frame(maxWidth: .infinity)
        .padding(Theme.Spacing.xl)
        .glassCard()
    }

    private func create(_ event: ModuleEvent, withFolder: Bool) {
        model.planner.addEvent(event, to: node.id)
        guard withFolder, let moduleURL else { return }
        do { try model.planner.ensureFolder(for: event.id, in: node.id, moduleURL: moduleURL) } catch {
            model.report(error, title: "Ordner konnte nicht angelegt werden")
        }
        refreshFiles()
    }

    private func save(_ updated: ModuleEvent, previous: ModuleEvent) {
        var event = updated
        let newTitle = updated.title
        event.title = previous.title
        model.planner.updateEvent(event, in: node.id)
        if newTitle != previous.title {
            do { try model.planner.renameEvent(event.id, to: newTitle, in: node.id, moduleURL: moduleURL) } catch {
                model.report(error, title: "Ordner konnte nicht umbenannt werden")
            }
            refreshFiles()
        }
    }

    // MARK: Notizen

    private var notesColumn: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("Notizen")
                .font(.system(size: 15, weight: .semibold))
            TextEditor(text: Binding(
                get: { plan.notes },
                set: { model.planner.setNotes($0, for: node.id) }))
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(Theme.Spacing.xs)
                .glassCard(radius: Theme.Radius.control)
                .overlay(alignment: .topLeading) {
                    if plan.notes.isEmpty {
                        Text("Eigene Notizen, Kommentare, offene Fragen …")
                            .font(.system(size: 13))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, Theme.Spacing.xs + 5)
                            .padding(.top, Theme.Spacing.xs + 8)
                            .allowsHitTesting(false)
                    }
                }
            Text("Wird automatisch lokal gespeichert.")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
    }

    // MARK: Rückgängig

    @ViewBuilder
    private var undoBar: some View {
        if let placement = model.planner.lastPlacement[node.id] {
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: "folder.badge.checkmark")
                    .foregroundStyle(.secondary)
                Text(Self.undoText(placement))
                    .font(.system(size: 12))
                Button("Rückgängig") {
                    do { try model.planner.undoLastPlacement(in: node.id, moduleURL: moduleURL) } catch {
                        model.report(error, title: "Rückgängig fehlgeschlagen")
                    }
                    refreshFiles()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                Button { model.planner.dismissUndo(for: node.id) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tertiary)
                    .font(.system(size: 10, weight: .semibold))
            }
            .padding(.horizontal, Theme.Spacing.m).padding(.vertical, Theme.Spacing.xs)
            .glassCapsule()
            .padding(.bottom, Theme.Spacing.l)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    static func undoText(_ placement: PlannerController.Placement) -> String {
        var parts: [String] = []
        if placement.movedCount > 0 { parts.append(placement.movedCount == 1 ? "1 Datei verschoben" : "\(placement.movedCount) Dateien verschoben") }
        if placement.copiedCount > 0 { parts.append(placement.copiedCount == 1 ? "1 Datei kopiert" : "\(placement.copiedCount) Dateien kopiert") }
        return parts.joined(separator: ", ") + " nach „\(placement.eventTitle)“"
    }

    /// Alle Dateien des Moduls (für „Vorhandene Dateien einordnen“).
    private func refreshFiles() {
        guard let moduleURL else { moduleFiles = []; return }
        Task {
            let found = await Task.detached(priority: .userInitiated) { () -> [URL] in
                let access = SecurityScopedAccess(moduleURL)
                defer { withExtendedLifetime(access) {} }
                let keys: [URLResourceKey] = [.isRegularFileKey]
                guard let e = FileManager.default.enumerator(at: moduleURL, includingPropertiesForKeys: keys,
                                                              options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
                var result: [URL] = []
                while let url = e.nextObject() as? URL {
                    guard (try? url.resourceValues(forKeys: Set(keys)).isRegularFile) == true else { continue }
                    result.append(url)
                    if result.count >= 2000 { break }
                }
                return result.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            }.value
            moduleFiles = found
        }
    }
}
