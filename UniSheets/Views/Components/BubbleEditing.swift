import SwiftUI

/// Was der Nutzer per Rechtsklick ausgelöst hat und einen Dialog braucht.
enum BubbleEditRequest: Identifiable, Equatable {
    case createVirtual(parentID: UUID)
    case rename(nodeID: UUID)
    case confirmRemove(nodeID: UUID)
    case confirmDetach(nodeID: UUID)

    var id: String {
        switch self {
        case .createVirtual(let id): "create-\(id)"
        case .rename(let id): "rename-\(id)"
        case .confirmRemove(let id): "remove-\(id)"
        case .confirmDetach(let id): "detach-\(id)"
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
            Button("Aus Uni-Sheets entfernen…", role: .destructive) {
                editor.request = .confirmRemove(nodeID: node.id)
            }
        }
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
            .confirmationDialog(
                removeTitle,
                isPresented: Binding(
                    get: { if case .confirmRemove = editor.request { true } else { false } },
                    set: { if !$0 { editor.request = nil } }),
                titleVisibility: .visible
            ) {
                Button("Entfernen", role: .destructive) {
                    if case .confirmRemove(let id) = editor.request { model.remove(id) }
                    editor.request = nil
                }
            } message: {
                Text("Die Bubble und ihre Unter-Bubbles werden aus der App entfernt. Deine Dateien im Finder bleiben unverändert.")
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

    private var removeTitle: String {
        if case .confirmRemove(let id) = editor.request, let node = model.graph[id] {
            return "„\(node.title)“ entfernen?"
        }
        return "Bubble entfernen?"
    }
}

private extension Optional where Wrapped == BubbleEditRequest {
    /// Nur Anfragen, die ein Texteingabe-Sheet brauchen.
    var textInputOnly: BubbleEditRequest? {
        get {
            switch self {
            case .createVirtual, .rename: self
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
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(Theme.Spacing.l)
        .frame(width: 360)
        .onAppear {
            if case .rename(let id) = request { text = model.graph[id]?.title ?? "" }
        }
    }

    private var title: String {
        switch request {
        case .rename: "Bubble umbenennen"
        default: "Neue virtuelle Bubble"
        }
    }

    private var confirmLabel: String {
        if case .rename = request { "Umbenennen" } else { "Erstellen" }
    }

    private func commit() {
        switch request {
        case .createVirtual(let parentID): model.createVirtualBubble(named: text, kind: kind, under: parentID)
        case .rename(let id): model.rename(id, to: text)
        case .confirmRemove, .confirmDetach: break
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
