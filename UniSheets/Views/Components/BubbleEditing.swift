import SwiftUI

/// Was der Nutzer per Rechtsklick ausgelöst hat und einen Dialog braucht.
enum BubbleEditRequest: Identifiable, Equatable {
    case createVirtual(parentID: UUID)
    case rename(nodeID: UUID)
    case confirmRemove(nodeID: UUID)
    case confirmDetach(nodeID: UUID)
    case setTag(nodeID: UUID)
    case organize(nodeID: UUID)

    var id: String {
        switch self {
        case .createVirtual(let id): "create-\(id)"
        case .rename(let id): "rename-\(id)"
        case .confirmRemove(let id): "remove-\(id)"
        case .confirmDetach(let id): "detach-\(id)"
        case .setTag(let id): "tag-\(id)"
        case .organize(let id): "organize-\(id)"
        }
    }
}

@MainActor
@Observable
final class BubbleEditCoordinator {
    var request: BubbleEditRequest?
}

/// Kontextmenü jeder Bubble (Rechtsklick).
struct BubbleContextMenu: View {
    let node: BubbleNode
    @Environment(AppModel.self) private var model
    @Environment(BubbleEditCoordinator.self) private var editor

    var body: some View {
        if acceptsChildren {
            Menu("Neue Bubble") {
                Button("Virtuelle Bubble…") { editor.request = .createVirtual(parentID: node.id) }
                Button("Mit Finder-Ordner verknüpfen…") { createLinked(.folder) }
                Button("Mit Datei verknüpfen…") { createLinked(.file) }
            }
        }

        if acceptsChildren {
            sortAndRestoreMenu
        }

        if node.link?.target == .folder, node.kind != .module {
            Button("Neuen Ordner auf der Festplatte anlegen…") {
                guard let name = TextPrompt.ask(title: "Neuer Ordner", message: "Name (wird in „\(node.title)“ angelegt)", confirm: "Anlegen"),
                      !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                Task { await model.createFolder(under: node.id, name: name, kind: node.kind == .semester ? .module : .folder) }
            }
        }
        if node.link?.target == .folder {
            Button("Dateien in diesen Ordner einspielen…") { Task { await model.importFiles(into: node.id) } }
        }
        if acceptsChildren {
            Button("Organisieren / Struktur anlegen…") { editor.request = .organize(nodeID: node.id) }
        }

        if node.kind == .documents {
            // Haupt-Bubble: umbenennbar und direkt mit dem Uni-Ordner verknüpfbar.
            Button("Umbenennen…") { editor.request = .rename(nodeID: node.id) }
            Button(node.isVirtual ? "Uni-Ordner verknüpfen…" : "Anderen Uni-Ordner wählen…") { relink(.folder) }
            if !model.graph.detachableBookmarks(node.id).isEmpty {
                Button("Uni-Ordner trennen …") { editor.request = .confirmDetach(nodeID: node.id) }
            } else if !node.isVirtual {
                Button("Verknüpfung entfernen") { model.unlink(node.id) }
            }
        }

        if !node.kind.isSystem {
            Button("Umbenennen…") { editor.request = .rename(nodeID: node.id) }
            if node.kind != .file, model.isInsideDocuments(node.id) {
                Toggle("Auf dem Start-Canvas zeigen", isOn: Binding(
                    get: { model.isShownOnCanvas(node.id) },
                    set: { model.setShownOnCanvas(node.id, $0) }))
            }
            Menu(node.isVirtual ? "Mit Finder verknüpfen" : "Verknüpfung ändern") {
                Button("Ordner wählen…") { relink(.folder) }
                Button("Datei wählen…") { relink(.file) }
            }
            if !node.isVirtual {
                Button("Verknüpfung entfernen") { model.unlink(node.id) }
            }
            Menu("Tag unter dem Namen") {
                Button("Automatisch (\(autoTag.isEmpty ? "keiner" : autoTag))") { model.setTag(node.id, nil) }
                    .disabled(node.tag == nil)
                Button("Tag ausblenden") { model.setTag(node.id, "") }
                    .disabled(node.tag == "")
                Button("Eigener Tag…") { editor.request = .setTag(nodeID: node.id) }
            }
            if node.kind != .file {
                Menu("Ebene") {
                    Picker("Ebene", selection: Binding(get: { node.kind }, set: { model.setKind(node.id, to: $0) })) {
                        Text("Ordner").tag(BubbleKind.folder)
                        Text("Semester").tag(BubbleKind.semester)
                        Text("Modul").tag(BubbleKind.module)
                    }
                    .pickerStyle(.inline)
                }
            }
        }

        if node.link?.target == .folder, node.kind != .module {
            Divider()
            Button("Jetzt synchronisieren") { Task { await model.synchronize(nodeID: node.id) } }
        }
        if !node.isVirtual {
            Button("Im Finder zeigen") { model.revealInFinder(node.id) }
        }

        if !node.kind.isSystem {
            Divider()
            Button("Nur diese Bubble in dieser Ebene zeigen") { model.showOnly(node.id) }
            Button("Aus Uni-Sheets entfernen…", role: .destructive) {
                if model.settings.confirmBubbleRemoval {
                    editor.request = .confirmRemove(nodeID: node.id)
                } else {
                    model.hide(node.id)
                }
            }
            if node.isVirtual {
                Button("Endgültig löschen…", role: .destructive) { model.remove(node.id) }
            }
        }
    }

    private var autoTag: String {
        var copy = node
        copy.tag = nil
        return copy.tagLabel
    }

    /// Sortierung der Ebene und entfernte Bubbles wiederholen (Rechtsklick auf freie Fläche oder auf den Ordner).
    @ViewBuilder
    private var sortAndRestoreMenu: some View {
        let hidden = model.graph.hiddenChildren(of: node.id)
        Menu("Sortieren") {
            Picker("Sortieren", selection: Binding(
                get: { node.sortMode ?? .name },
                set: { model.setSortMode(node.id, $0) })
            ) {
                ForEach(ChildSortMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.inline)
        }
        if !hidden.isEmpty {
            Menu("Entfernte Bubbles wiederholen (\(hidden.count))") {
                ForEach(hidden.prefix(12)) { item in
                    Button(item.title) { model.restore(item.id) }
                }
                if hidden.count > 1 {
                    Divider()
                    Button("Alle wiederholen") { hidden.forEach { model.restore($0.id) } }
                }
            }
        }
        Divider()
    }

    private var acceptsChildren: Bool {
        switch node.kind {
        case .documents, .folder, .semester: true
        case .root, .timer, .settings, .flashcards, .module, .file: false
        }
    }

    private func createLinked(_ mode: FinderPicker.Mode) {
        Task {
            guard let url = await FinderPicker.pick(mode, message: "Was soll mit „\(node.title)“ verknüpft werden?") else { return }
            await model.createLinkedBubble(for: url, under: node.id, autoScan: mode == .folder)
        }
    }

    private func relink(_ mode: FinderPicker.Mode) {
        Task {
            guard let url = await FinderPicker.pick(mode, message: "Neues Ziel für „\(node.title)“") else { return }
            await model.link(node.id, to: url, autoScan: mode == .folder && node.kind != .module)
        }
    }
}

/// Dialoge zu den Kontextmenü-Aktionen. Einmal an der Wurzel anhängen.
struct BubbleEditingDialogs: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(BubbleEditCoordinator.self) private var editor

    func body(content: Content) -> some View {
        @Bindable var editor = editor
        content
            .sheet(item: $editor.request.textInputOnly) { request in
                TextInputSheet(request: request)
            }
            .sheet(isPresented: Binding(
                get: { if case .confirmRemove = editor.request { true } else { false } },
                set: { if !$0, case .confirmRemove = editor.request { editor.request = nil } })
            ) {
                if case .confirmRemove(let id) = editor.request, let node = model.graph[id] {
                    RemoveConfirmSheet(node: node)
                }
            }
            .sheet(isPresented: Binding(
                get: { if case .organize = editor.request { true } else { false } },
                set: { if !$0, case .organize = editor.request { editor.request = nil } })
            ) {
                if case .organize(let id) = editor.request, model.graph[id] != nil {
                    OrganizeSheet(rootID: id)
                }
            }
            .confirmationDialog(
                ResetTexts.detachTitle,
                isPresented: Binding(
                    get: { if case .confirmDetach = editor.request { true } else { false } },
                    set: { if !$0 { editor.request = nil } }),
                titleVisibility: .visible
            ) {
                Button(ResetTexts.detachButton) {
                    if case .confirmDetach(let id) = editor.request { model.detachFolder(id) }
                    editor.request = nil
                }
            } message: {
                Text(detachMessage)
            }
    }

    private var detachMessage: String {
        if case .confirmDetach(let id) = editor.request, let node = model.graph[id] {
            return ResetTexts.detachMessage(node.title)
        }
        return ResetTexts.detachMessage("Uni-Ordner")
    }
}

private extension Optional where Wrapped == BubbleEditRequest {
    /// Nur Anfragen, die ein Texteingabe-Sheet brauchen.
    var textInputOnly: BubbleEditRequest? {
        get {
            switch self {
            case .createVirtual, .rename, .setTag: self
            default: nil
            }
        }
        set { self = newValue }
    }
}

private struct TextInputSheet: View {
    let request: BubbleEditRequest
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var kind: BubbleKind = .folder

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text(title).font(.headline)
            TextField("Name", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit(commit)
            if case .createVirtual = request {
                Picker("Ebene", selection: $kind) {
                    Text("Ordner").tag(BubbleKind.folder)
                    Text("Semester").tag(BubbleKind.semester)
                    Text("Modul").tag(BubbleKind.module)
                }
                .pickerStyle(.segmented)
            }
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(confirmLabel, action: commit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isTagRequest && text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(Theme.Spacing.l)
        .frame(width: 360)
        .onAppear {
            if case .rename(let id) = request { text = model.graph[id]?.title ?? "" }
            if case .setTag(let id) = request { text = model.graph[id]?.tag ?? "" }
        }
    }

    private var isTagRequest: Bool { if case .setTag = request { true } else { false } }

    private var title: String {
        switch request {
        case .rename: "Bubble umbenennen"
        case .setTag: "Tag unter dem Namen"
        default: "Neue virtuelle Bubble"
        }
    }

    private var confirmLabel: String {
        switch request {
        case .rename: "Umbenennen"
        case .setTag: "Speichern"
        default: "Erstellen"
        }
    }

    private func commit() {
        switch request {
        case .createVirtual(let parentID): model.createVirtualBubble(named: text, kind: kind, under: parentID)
        case .rename(let id): model.rename(id, to: text)
        case .setTag(let id): model.setTag(id, text)
        case .confirmRemove, .confirmDetach, .organize: break
        }
        dismiss()
    }
}

/// Texte der Rückfragen zu „Uni-Ordner trennen“ und „App komplett zurücksetzen“.
/// Gleiche Texte wie unter Windows (`windows/src/renderer/lib/reset.ts`).
enum ResetTexts {
    static let detachTitle = "Uni-Ordner trennen?"
    static let detachButton = "Trennen"
    static func detachMessage(_ title: String) -> String {
        "Die Verknüpfung mit „\(title)“ wird gelöst und die automatisch erzeugten Bubbles verschwinden vom Canvas. "
            + "Analysen, Lernkarten-Stand und Planung bleiben gespeichert: Verknüpfst du denselben Ordner später wieder, ist alles wieder da. "
            + "Deine Dateien im Ordner bleiben unverändert."
    }

    static let resetTitle = "Uni-Sheets komplett zurücksetzen?"
    static let resetButton = "Alles löschen"
    static let resetMessage = "Alle Bubbles, Verknüpfungen, Analysen, Lernkarten-Stand, Termine, Notizen und Einstellungen werden gelöscht. "
        + "Das lässt sich nicht rückgängig machen. Deine Dateien in den Uni-Ordnern bleiben unverändert. Die App startet danach neu."
}

/// Rückfrage „Aus Uni-Sheets entfernen“ mit „Nicht wieder anzeigen“ (gleicher Text wie unter Windows, `lib/bubbleOps.ts`).
private struct RemoveConfirmSheet: View {
    let node: BubbleNode
    @Environment(AppModel.self) private var model
    @Environment(BubbleEditCoordinator.self) private var editor
    @State private var dontAskAgain = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text("Aus Uni-Sheets entfernen?").font(.headline)
            Text("„\(node.title)“ wird in Uni-Sheets ausgeblendet. Die Datei bzw. der Ordner im Finder bleibt unberührt, Analysen und Notizen bleiben erhalten. Per Rechtsklick auf freie Fläche lässt sich die Bubble wieder holen.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Nicht wieder anzeigen", isOn: $dontAskAgain)
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { editor.request = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Entfernen", role: .destructive) {
                    if dontAskAgain { model.settings.confirmBubbleRemoval = false }
                    model.hide(node.id)
                    editor.request = nil
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Theme.Spacing.l)
        .frame(width: 400)
    }
}
