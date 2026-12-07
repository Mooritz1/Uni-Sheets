import AppKit
import SwiftUI

/// Karte eines Termins: Titel, Datum + Countdown, Notiz, Ordner mit Dateien, Kalender.
struct EventCard: View {
    let event: ModuleEvent
    let moduleID: UUID
    let moduleTitle: String
    let moduleURL: URL?
    let moduleFiles: [URL]
    var onEdit: () -> Void
    var onFilesChanged: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme
    @State private var folderFiles: [URL] = []
    @State private var dropTargeted = false
    @State private var showsPicker = false
    @State private var exporting = false

    private var folderURL: URL? { model.planner.folderURL(for: event, moduleURL: moduleURL) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            header
            if !event.note.isEmpty {
                Text(event.note)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            filesSection
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card)
            .stroke(theme.accent.opacity(dropTargeted ? 0.6 : 0), lineWidth: 1.4))
        .dropDestination(for: URL.self) { urls, _ in
            place(urls.filter(\.isFileURL))
            return true
        } isTargeted: { dropTargeted = $0 }
        .task(id: "\(event.folderName ?? "")|\(moduleFiles.count)") { refreshFolder() }
    }

    // MARK: Kopf

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(.system(size: 15, weight: .semibold))
                dateLine
            }
            Spacer(minLength: Theme.Spacing.s)
            if event.date != nil {
                Button { Task { await export() } } label: {
                    Image(systemName: event.calendarEventIdentifier == nil ? "calendar.badge.plus" : "calendar.badge.checkmark")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(exporting)
                .help(event.calendarEventIdentifier == nil ? "In den Apple Kalender eintragen" : "Kalendereintrag aktualisieren")
            }
            Button(action: onEdit) { Image(systemName: "ellipsis.circle") }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Termin bearbeiten")
        }
    }

    @ViewBuilder
    private var dateLine: some View {
        if let date = event.date {
            let exam = asExamDate(date)
            TimelineView(.periodic(from: .now, by: 60)) { context in
                HStack(spacing: 6) {
                    Text(ExamCountdown.dateText(for: exam, now: context.date)).fontWeight(.medium)
                    Text("·").foregroundStyle(.tertiary)
                    Text(ExamCountdown.relativeText(to: exam, now: context.date))
                        .foregroundStyle(ExamCountdown.urgency(of: exam, now: context.date) == .past ? .tertiary : .secondary)
                    if let place = event.location, !place.isEmpty {
                        Text("·").foregroundStyle(.tertiary)
                        Text(place).foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 12))
                .monospacedDigit()
            }
        } else {
            Text("Kein Datum")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
        }
    }

    private func asExamDate(_ date: Date) -> ExamDate {
        ExamDate(date: date, hasTime: event.hasTime, durationMinutes: event.durationMinutes,
                 location: event.location, source: .manual, calendarEventIdentifier: nil)
    }

    // MARK: Dateien

    private var filesSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text(event.folderName ?? "Noch kein Ordner")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(event.folderName == nil ? .tertiary : .secondary)
                Spacer()
                if moduleURL != nil {
                    Button { showsPicker = true } label: {
                        Label("Dateien einordnen", systemImage: "plus.rectangle.on.folder")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .popover(isPresented: $showsPicker, arrowEdge: .bottom) {
                        FilePicker(files: moduleFiles.filter { !isInside($0, folder: folderURL) }, moduleURL: moduleURL) { chosen in
                            showsPicker = false
                            place(chosen)
                        }
                    }
                    if let folderURL, FileManager.default.fileExists(atPath: folderURL.path(percentEncoded: false)) {
                        Button { NSWorkspace.shared.activateFileViewerSelecting([folderURL]) } label: {
                            Image(systemName: "arrow.up.forward.square")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Ordner im Finder zeigen")
                    }
                }
            }
            if folderFiles.isEmpty {
                Text(moduleURL == nil ? "Dieses Modul ist nicht mit einem Finder-Ordner verknüpft."
                                      : "Dateien hierher ziehen oder „Dateien einordnen“ wählen.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Spacing.xs)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.control)
                        .strokeBorder(.primary.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(folderFiles, id: \.self) { url in
                        Button { NSWorkspace.shared.open(url) } label: {
                            HStack(spacing: Theme.Spacing.xs) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path(percentEncoded: false)))
                                    .resizable().frame(width: 16, height: 16)
                                Text(url.lastPathComponent)
                                    .font(.system(size: 12))
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer()
                            }
                            .padding(.vertical, 3).padding(.horizontal, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        }
                    }
                }
            }
        }
    }

    private func isInside(_ url: URL, folder: URL?) -> Bool {
        guard let folder else { return false }
        var base = folder.standardizedFileURL.path(percentEncoded: false)
        while base.count > 1, base.hasSuffix("/") { base.removeLast() }
        return url.standardizedFileURL.path(percentEncoded: false).hasPrefix(base + "/")
    }

    private func refreshFolder() {
        guard let folderURL else { folderFiles = []; return }
        let moduleURL = moduleURL
        Task {
            let found = await Task.detached { () -> [URL] in
                let access = moduleURL.map(SecurityScopedAccess.init)
                defer { withExtendedLifetime(access) {} }
                return EventFolderManager.files(inFolder: folderURL)
            }.value
            folderFiles = found
        }
    }

    private func place(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard let moduleURL else {
            model.alert = UserAlert(title: "Kein Ordner verknüpft",
                                    message: "Verknüpfe das Modul mit einem Finder-Ordner, damit Dateien dem Termin zugeordnet werden können.")
            return
        }
        do {
            try model.planner.place(urls, into: event.id, in: moduleID, moduleURL: moduleURL)
        } catch {
            model.report(error, title: "Dateien konnten nicht zugeordnet werden")
        }
        refreshFolder()
        onFilesChanged()
    }

    private func export() async {
        exporting = true
        defer { exporting = false }
        do { try await model.planner.exportToCalendar(event.id, in: moduleID, moduleName: moduleTitle) } catch {
            model.report(error, title: "Kalender-Export fehlgeschlagen")
        }
    }
}

/// Auswahl vorhandener Modul-Dateien, die in den Termin-Ordner verschoben werden.
private struct FilePicker: View {
    let files: [URL]
    let moduleURL: URL?
    var onChoose: ([URL]) -> Void
    @State private var selection: Set<URL> = []
    @State private var query = ""

    private var visible: [URL] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? files : files.filter { relative($0).localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("Dateien einordnen").font(.system(size: 13, weight: .semibold))
            Text("Ausgewählte Dateien werden in den Termin-Ordner verschoben (rückgängig möglich).")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            TextField("Suchen", text: $query).textFieldStyle(.roundedBorder)
            List(visible, id: \.self, selection: $selection) { url in
                Text(relative(url)).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            }
            .frame(width: 380, height: 260)
            HStack {
                Text(selection.isEmpty ? "" : "\(selection.count) ausgewählt")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("Verschieben") { onChoose(Array(selection)) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection.isEmpty)
            }
        }
        .padding(Theme.Spacing.m)
    }

    private func relative(_ url: URL) -> String {
        guard let moduleURL else { return url.lastPathComponent }
        let base = moduleURL.standardizedFileURL.path(percentEncoded: false)
        let path = url.standardizedFileURL.path(percentEncoded: false)
        return path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : url.lastPathComponent
    }
}
