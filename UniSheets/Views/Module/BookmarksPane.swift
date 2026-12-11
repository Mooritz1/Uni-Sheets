import SwiftUI

/// Lesezeichen-Tab: alle Lesezeichen, Markierungen, Kommentare und Mitschriften eines Moduls an einem Ort.
struct BookmarksPane: View {
    let moduleID: UUID
    let index: ModuleIndex?
    /// Öffnet Datei + Seite (und ggf. die Mitschrift).
    var onOpen: (_ path: String, _ page: Int, _ handnoteID: String?) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme
    @State private var filter: AnnotationLogic.CollectionKind?

    private var annotations: ModuleAnnotations { model.annotations.annotations(for: moduleID) }
    private var actions: AnnotationActions { AnnotationActions(model: model, moduleID: moduleID) }

    private var items: [AnnotationLogic.CollectionItem] {
        AnnotationLogic.collect(annotations, order: index?.documents.map(\.relativePath) ?? [])
    }

    private var groups: [(path: String, items: [AnnotationLogic.CollectionItem])] {
        var result: [(path: String, items: [AnnotationLogic.CollectionItem])] = []
        for item in items where filter == nil || item.kind == filter {
            if let last = result.last, last.path == item.documentPath {
                result[result.count - 1].items.append(item)
            } else {
                result.append((item.documentPath, [item]))
            }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            chips
            if items.isEmpty {
                ContentUnavailableView("Noch nichts markiert", systemImage: "bookmark",
                                       description: Text("Setze in den Unterlagen Lesezeichen, markiere Text, schreibe Kommentare oder verknüpfe Mitschriften – alles erscheint hier."))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(groups, id: \.path) { group in
                            Text(title(of: group.path))
                                .font(.system(size: 12.5, weight: .semibold))
                                .padding(.top, Theme.Spacing.m)
                                .padding(.bottom, 4)
                                .padding(.horizontal, Theme.Spacing.s)
                            ForEach(group.items) { item in row(item) }
                        }
                    }
                    .padding(Theme.Spacing.m)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glassCard(radius: Theme.Radius.card)
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.bottom, Theme.Spacing.m)
        .task { await model.annotations.load(moduleID) }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(nil, label: "Alle", count: items.count)
                ForEach(AnnotationLogic.CollectionKind.allCases, id: \.self) { kind in
                    chip(kind, label: kind.label, count: items.filter { $0.kind == kind }.count)
                }
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.top, Theme.Spacing.s)
        }
    }

    private func chip(_ kind: AnnotationLogic.CollectionKind?, label: String, count: Int) -> some View {
        let on = filter == kind
        return Button { filter = kind } label: {
            Text("\(label) · \(count)")
                .font(.system(size: 11.5, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? .primary : .secondary)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(.primary.opacity(on ? 0.1 : 0.04)))
        }
        .buttonStyle(.plain)
    }

    private func row(_ item: AnnotationLogic.CollectionItem) -> some View {
        Button {
            onOpen(item.documentPath, item.pageIndex, item.kind == .handnote ? item.id : nil)
        } label: {
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: item.kind.systemImage)
                    .font(.system(size: 12))
                    .foregroundStyle(item.color.map { Color(nsColor: $0.nsColor) } ?? .secondary)
                    .frame(width: 20)
                Text(item.title)
                    .font(.system(size: 12.5))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("S. \(item.pageIndex + 1)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, Theme.Spacing.s)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(0.0001)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Öffnen") { onOpen(item.documentPath, item.pageIndex, item.kind == .handnote ? item.id : nil) }
            if item.kind == .bookmark {
                Button("Umbenennen …") { actions.renameBookmark(path: item.documentPath, id: item.id) }
            }
            if item.kind == .comment {
                Button("Bearbeiten …") { editComment(item) }
            }
            if item.kind == .handnote, let note = handnote(item) {
                Button("Umbenennen …") { actions.renameHandnote(path: item.documentPath, note: note) }
            }
            Divider()
            Button("Entfernen", role: .destructive) { remove(item) }
        }
    }

    private func title(of path: String) -> String {
        if let document = index?.document(withRelativePath: path) { return ModuleOutline.displayTitle(of: document) }
        return ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    private func handnote(_ item: AnnotationLogic.CollectionItem) -> Handnote? {
        annotations.doc(item.documentPath).handnotes.first { $0.id == item.id }
    }

    private func editComment(_ item: AnnotationLogic.CollectionItem) {
        guard let text = TextPrompt.ask(title: "Kommentar bearbeiten", initial: item.title) else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        model.annotations.change(moduleID, path: item.documentPath, undoable: false) { d in
            for i in d.comments.indices where d.comments[i].id == item.id { d.comments[i].text = value }
        }
    }

    private func remove(_ item: AnnotationLogic.CollectionItem) {
        switch item.kind {
        case .handnote:
            if let note = handnote(item) { _ = actions.removeHandnote(path: item.documentPath, note: note) }
        case .bookmark:
            actions.removeBookmark(path: item.documentPath, id: item.id)
        case .highlight, .comment:
            model.annotations.change(moduleID, path: item.documentPath) { d in
                d.marks.removeAll { $0.id == item.id }
                d.comments.removeAll { $0.id == item.id }
            }
        }
    }
}
