import SwiftUI

/// PDF mit Werkzeugleiste, Markierungen, Kommentaren, Lesezeichen und Mitschrift-Panel.
struct AnnotatedPDFArea: View {
    let moduleID: UUID
    /// Pfad der Datei relativ zum Modulordner (Schlüssel der Ergänzungen).
    let relativePath: String
    let url: URL
    let jump: PageJump?
    /// Zuletzt sichtbare Seite (0-basiert).
    let currentPage: Int
    /// Anzeige-Index (mit eigenen Abschnitten) für sinnvolle Lesezeichen-Titel.
    let index: ModuleIndex?
    @Binding var handnoteID: String?
    var onPageChange: (Int) -> Void
    var onJump: (Int) -> Void

    @Environment(AppModel.self) private var model
    @State private var tool: ViewerTool = .select
    @State private var color: MarkColor = .yellow
    @State private var zoom = 1.0
    /// Gemerkter Anzeigemodus (Füllen / Ganze Seite), gilt für alle PDFs.
    @AppStorage("viewerFit") private var fitRaw = ViewerFit.width.rawValue
    @State private var pageCount = 0
    @State private var commentRequest: CommentRequest?
    @State private var requestCounter = 0

    private var actions: AnnotationActions { AnnotationActions(model: model, moduleID: moduleID) }
    private var data: DocAnnotations { model.annotations.annotations(for: moduleID).doc(relativePath) }
    private var document: IndexedDocument? { index?.document(withRelativePath: relativePath) }

    var body: some View {
        VStack(spacing: 0) {
            ViewerToolbar(tool: $tool, color: $color, zoom: $zoom, fit: fitBinding, page: currentPage, pageCount: pageCount,
                          bookmarked: data.bookmarks.contains { $0.pageIndex == currentPage },
                          canUndo: model.annotations.canUndo,
                          onGoto: { page in onJump(min(max(0, page), max(0, pageCount - 1))) },
                          onBookmark: { actions.toggleBookmark(path: relativePath, page: currentPage, title: bookmarkTitle(for: currentPage)) },
                          onHandnote: { openNew(actions.addHandnotes(path: relativePath, page: currentPage)) },
                          onUndo: { model.annotations.undo(in: moduleID) })
            Divider().opacity(0.4)
            ZStack(alignment: .topTrailing) {
                PDFKitView(url: url, jump: jump, config: config, onPageChange: onPageChange)
                if let handnoteID, !data.handnotes.isEmpty {
                    HandnotePanel(moduleID: moduleID, notes: data.handnotes, activeID: handnoteID, currentPage: currentPage,
                                  setActive: { self.handnoteID = $0 },
                                  onClose: { self.handnoteID = nil },
                                  onRename: { actions.renameHandnote(path: relativePath, note: $0) },
                                  onRelink: { actions.relinkHandnote(path: relativePath, note: $0, to: currentPage) },
                                  onDelete: { note in if actions.removeHandnote(path: relativePath, note: note) { self.handnoteID = nil } })
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .onChange(of: url) { _, _ in
            tool = .select
            pageCount = 0
        }
    }

    /// Moduswechsel setzt den Zoom auf die Einpassung des neuen Modus zurück.
    private var fitBinding: Binding<ViewerFit> {
        Binding(get: { ViewerFit.stored(fitRaw) },
                set: { fitRaw = $0.rawValue; zoom = 1 })
    }

    private func openNew(_ id: String?) { if let id { handnoteID = id } }

    private func bookmarkTitle(for page: Int) -> String {
        if let document, let topic = ModuleOutline.topic(containing: page, in: document) { return "\(topic.title) (S. \(page + 1))" }
        return "Seite \(page + 1)"
    }

    // MARK: Konfiguration für den Viewer

    private var config: ViewerAnnotationConfig {
        let path = relativePath
        let id = moduleID
        let controller = model.annotations
        return ViewerAnnotationConfig(
            tool: tool, color: color, data: data, zoom: zoom, fit: ViewerFit.stored(fitRaw),
            onZoom: { zoom = $0 },
            onPageCount: { pageCount = $0 },
            onAddMark: { mark in controller.change(id, path: path) { $0.marks.append(mark) } },
            onRemoveMark: { markID in
                controller.change(id, path: path) { d in
                    d.marks.removeAll { $0.id == markID }
                    for i in d.handnotes.indices where d.handnotes[i].markID == markID { d.handnotes[i].markID = nil }
                }
            },
            onSaveComment: { draft, text in
                controller.change(id, path: path) { d in
                    if let commentID = draft.id {
                        for i in d.comments.indices where d.comments[i].id == commentID { d.comments[i].text = text }
                    } else {
                        d.comments.append(AnnotationComment(id: AnnotationLogic.newID(), pageIndex: draft.pageIndex, x: draft.x, y: draft.y,
                                                            text: text, rects: draft.rects, markID: draft.markID, createdAt: AnnotationLogic.nowISO()))
                    }
                }
            },
            onDeleteComment: { commentID in controller.change(id, path: path) { $0.comments.removeAll { $0.id == commentID } } },
            onOpenHandnote: { handnoteID = $0 },
            onBookmarkClick: { bookmarkID, view, rect in showBookmarkMenu(bookmarkID, in: view, at: rect) },
            menuEntries: { context in menuEntries(for: context) },
            onFiles: { urls, page in openNew(actions.addHandnotes(path: path, page: page, urls: urls)) },
            newComment: commentRequest,
            onUndo: { model.annotations.undo(in: id) },
            onEscape: {
                guard tool != .select else { return false }
                tool = .select
                return true
            })
    }

    private func menuEntries(for c: ViewerContext) -> [ViewerMenuEntry] {
        let path = relativePath
        var entries: [ViewerMenuEntry] = []
        if let markID = c.markID {
            entries.append(ViewerMenuEntry(title: "Markierung entfernen") {
                model.annotations.change(moduleID, path: path) { d in
                    d.marks.removeAll { $0.id == markID }
                    for i in d.handnotes.indices where d.handnotes[i].markID == markID { d.handnotes[i].markID = nil }
                }
            })
            entries.append(ViewerMenuEntry(title: "Mitschrift mit Markierung verknüpfen …") {
                openNew(actions.addHandnotes(path: path, page: c.pageIndex, markID: markID))
            })
            entries.append(.separator)
        }
        entries.append(ViewerMenuEntry(title: "Kommentar hier einfügen") {
            requestCounter += 1
            commentRequest = CommentRequest(pageIndex: c.pageIndex, x: c.x, y: c.y, token: requestCounter)
        })
        let has = actions.hasBookmark(path: path, page: c.pageIndex)
        entries.append(ViewerMenuEntry(title: has ? "Lesezeichen von Seite \(c.pageIndex + 1) entfernen" : "Lesezeichen auf Seite \(c.pageIndex + 1) setzen") {
            actions.toggleBookmark(path: path, page: c.pageIndex, title: bookmarkTitle(for: c.pageIndex))
        })
        entries.append(ViewerMenuEntry(title: "Mitschrift zu dieser Seite hinzufügen …") {
            openNew(actions.addHandnotes(path: path, page: c.pageIndex))
        })
        entries.append(.separator)
        entries.append(ViewerMenuEntry(title: "Abschnitt ab Seite \(c.pageIndex + 1) anlegen …") {
            actions.addSection(path: path, page: c.pageIndex)
        })
        return entries
    }

    private func showBookmarkMenu(_ bookmarkID: String, in view: NSView, at rect: NSRect) {
        let path = relativePath
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: "Lesezeichen umbenennen …") { actions.renameBookmark(path: path, id: bookmarkID) })
        menu.addItem(ClosureMenuItem(title: "Lesezeichen entfernen") { actions.removeBookmark(path: path, id: bookmarkID) })
        menu.popUp(positioning: nil, at: NSPoint(x: rect.minX, y: rect.minY), in: view)
    }
}
