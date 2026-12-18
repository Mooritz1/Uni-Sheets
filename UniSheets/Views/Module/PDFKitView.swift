import PDFKit
import SwiftUI

/// Sprungauftrag an den PDF-Viewer. `token` ändert sich bei jedem Klick, damit auch ein zweiter Klick
/// auf dasselbe Thema (nach eigenem Scrollen) wieder zur Seite springt.
struct PageJump: Equatable, Sendable {
    var pageIndex: Int
    var token: Int
}

/// SwiftUI-Wrapper um `PDFView`. Springt bei jedem neuen `jump` zur Seite und meldet die
/// sichtbare Seite beim Scrollen über `onPageChange` zurück. Mit `config` bietet er zusätzlich
/// Zoom, Pfeiltasten-Blättern, Textmarker, Stift, Radierer, Kommentare, Lesezeichen und Mitschrift-Pins
/// (siehe `PDFAnnotationSupport.swift`).
struct PDFKitView: NSViewRepresentable {
    let url: URL
    var jump: PageJump?
    var config: ViewerAnnotationConfig?
    var onPageChange: ((Int) -> Void)?

    func makeNSView(context: Context) -> AnnotatingPDFView {
        let view = AnnotatingPDFView(frame: .zero)
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = .clear
        context.coordinator.attach(view)
        return view
    }

    func updateNSView(_ view: AnnotatingPDFView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onPageChange = onPageChange
        coordinator.config = config
        if view.document?.documentURL != url {
            coordinator.isLoading = true
            view.document = PDFDocument(url: url)
            coordinator.lastToken = nil
            coordinator.documentDidChange(view)
            coordinator.isLoading = false
        }
        if let jump, jump.token != coordinator.lastToken {
            coordinator.lastToken = jump.token
            if let document = view.document, document.pageCount > 0 {
                let index = min(max(0, jump.pageIndex), document.pageCount - 1)
                if let page = document.page(at: index) {
                    // Nach dem Laden eines neuen Dokuments ist das Layout erst im nächsten Runloop fertig.
                    DispatchQueue.main.async { view.go(to: page) }
                }
            }
        }
        coordinator.sync(view)
    }

    static func dismantleNSView(_ view: AnnotatingPDFView, coordinator: Coordinator) {
        coordinator.detach()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator: NSObject, NSPopoverDelegate {
        var lastToken: Int?
        var isLoading = false
        var onPageChange: ((Int) -> Void)?
        var config: ViewerAnnotationConfig?

        private weak var view: AnnotatingPDFView?
        private var observers: [NSObjectProtocol] = []
        private var keyMonitor: Any?
        private var appliedData: DocAnnotations?
        private var appliedDocument: PDFDocument?
        private var applied: [(page: PDFPage, annotation: PDFAnnotation)] = []
        private var isApplyingZoom = false
        private var appliedFit: ViewerFit?
        private var lastNewCommentToken: Int?
        private var popover: NSPopover?
        private var editorSession: CommentEditorSession?

        // MARK: Anbindung

        func attach(_ view: AnnotatingPDFView) {
            self.view = view
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self, weak view] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.isLoading, let view,
                          let page = view.currentPage, let document = view.document else { return }
                    self.onPageChange?(document.index(for: page))
                }
            })
            observers.append(center.addObserver(forName: .PDFViewScaleChanged, object: view, queue: .main) { [weak self, weak view] _ in
                MainActor.assumeIsolated {
                    guard let self, let view else { return }
                    self.scaleChanged(view)
                }
            })
            observers.append(center.addObserver(forName: .PDFViewAnnotationHit, object: view, queue: .main) { [weak self] note in
                nonisolated(unsafe) let info = note.userInfo
                MainActor.assumeIsolated {
                    if let annotation = info?["PDFAnnotationHit"] as? PDFAnnotation { self?.annotationHit(annotation) }
                }
            })
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                // Nur Sendable-Werte in den Main Actor geben (Monitore laufen auf dem Main Thread).
                let keyCode = event.keyCode, flags = event.modifierFlags, windowNumber = event.windowNumber
                let consumed = MainActor.assumeIsolated {
                    self?.handleKey(keyCode: keyCode, flags: flags, windowNumber: windowNumber) ?? false
                }
                return consumed ? nil : event
            }
            view.hitMark = { [weak self] page, x, y in self?.markID(onPage: page, x: x, y: y) }
            view.onStroke = { [weak self] page, points in self?.finishStroke(page: page, points: points) }
            view.onErase = { [weak self] id in self?.config?.onRemoveMark(id) }
            view.onSelectionFinished = { [weak self] in self?.finishSelection() }
            view.onPlainClick = { [weak self] page, x, y in self?.openEditor(CommentDraft(pageIndex: page, x: x, y: y), text: "") }
            view.contextMenuProvider = { [weak self] context in self?.contextMenu(for: context) }
            view.onDropFiles = { [weak self] urls, page in self?.config?.onFiles(urls, page) }
        }

        func detach() {
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
            observers = []
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
            popover?.close()
        }

        func documentDidChange(_ view: AnnotatingPDFView) {
            appliedData = nil
            appliedDocument = nil
            applied = []
            popover?.close()
            let count = view.document?.pageCount ?? 0
            let report = config?.onPageCount
            DispatchQueue.main.async { report?(count) }
        }

        // MARK: Abgleich mit der SwiftUI-Konfiguration

        func sync(_ view: AnnotatingPDFView) {
            guard let config else {
                view.tool = .select
                return
            }
            view.tool = config.tool
            view.penColor = config.color.nsColor
            view.penWidth = 0.0034
            applyFit(view, config.fit)
            applyZoom(view, config.zoom)
            if appliedData != config.data || appliedDocument !== view.document {
                rebuildAnnotations(view, data: config.data)
            }
            if let request = config.newComment, request.token != lastNewCommentToken {
                lastNewCommentToken = request.token
                openEditor(CommentDraft(pageIndex: request.pageIndex, x: request.x, y: request.y), text: "")
            }
        }

        // MARK: Anzeigemodus (Füllen / Ganze Seite)

        /// „Ganze Seite“ = PDFKit-Einzelseitenmodus (`autoScales` passt dort die ganze Seite in den Rahmen ein),
        /// „Füllen“ = fortlaufend, Seitenbreite. Die aktuelle Seite bleibt beim Wechsel stehen.
        private func applyFit(_ view: AnnotatingPDFView, _ fit: ViewerFit) {
            guard appliedFit != fit else { return }
            appliedFit = fit
            let page = view.currentPage
            isApplyingZoom = true
            view.displayMode = fit == .page ? .singlePage : .singlePageContinuous
            view.autoScales = true
            isApplyingZoom = false
            if let page { view.go(to: page) }
        }

        // MARK: Zoom (1 = Einpassung des Modus)

        private func applyZoom(_ view: AnnotatingPDFView, _ zoom: Double) {
            guard view.document != nil else { return }
            let fit = view.scaleFactorForSizeToFit
            guard fit > 0 else { return }
            view.minScaleFactor = fit * ViewerZoom.min
            view.maxScaleFactor = fit * ViewerZoom.max
            let current = view.scaleFactor / fit
            if abs(zoom - 1) < 0.005 {
                if !view.autoScales { isApplyingZoom = true; view.autoScales = true; isApplyingZoom = false }
            } else if view.autoScales || abs(current - zoom) > 0.005 {
                isApplyingZoom = true
                view.autoScales = false
                view.scaleFactor = fit * zoom
                isApplyingZoom = false
            }
        }

        private func scaleChanged(_ view: AnnotatingPDFView) {
            guard !isApplyingZoom, let config, view.document != nil else { return }
            let fit = view.scaleFactorForSizeToFit
            guard fit > 0 else { return }
            let zoom = view.autoScales ? 1 : ViewerZoom.clamp(view.scaleFactor / fit)
            if abs(zoom - config.zoom) > 0.005 { config.onZoom(zoom) }
        }

        // MARK: Tastatur: Pfeile blättern

        /// `true` = Taste verbraucht.
        private func handleKey(keyCode: UInt16, flags: NSEvent.ModifierFlags, windowNumber: Int) -> Bool {
            guard let config, let view, let window = view.window, window.windowNumber == windowNumber, window.isKeyWindow,
                  !(window.firstResponder is NSText), view.document != nil else { return false }
            // ⌘Z nimmt die letzte Markierung/Änderung zurück (Textfelder behalten ihr eigenes Rückgängig).
            if keyCode == 6, flags.contains(.command), flags.intersection([.control, .option, .shift]).isEmpty { return config.onUndo() }
            guard flags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
            switch keyCode {
            case 53: // Esc
                return config.onEscape()
            case 123: // ←
                if view.canGoToPreviousPage { view.goToPreviousPage(nil) }
                return true
            case 124: // →
                if view.canGoToNextPage { view.goToNextPage(nil) }
                return true
            default:
                return false
            }
        }

        // MARK: Annotationen zeichnen

        private func rebuildAnnotations(_ view: AnnotatingPDFView, data: DocAnnotations) {
            var touched: [PDFPage] = []
            var seen: Set<ObjectIdentifier> = []
            for entry in applied {
                entry.page.removeAnnotation(entry.annotation)
                if seen.insert(ObjectIdentifier(entry.page)).inserted { touched.append(entry.page) }
            }
            applied = []
            if let document = view.document {
                for item in PDFAnnotationBuilder.build(data, in: document) {
                    item.page.addAnnotation(item.annotation)
                    applied.append(item)
                    if seen.insert(ObjectIdentifier(item.page)).inserted { touched.append(item.page) }
                }
            }
            appliedData = data
            appliedDocument = view.document
            for page in touched { view.annotationsChanged(on: page) }
        }

        private func annotationHit(_ annotation: PDFAnnotation) {
            guard let pin = annotation as? PinAnnotation, let view else { return }
            switch pin.kind {
            case .comment:
                guard let comment = config?.data.comments.first(where: { $0.id == pin.itemID }) else { return }
                openEditor(CommentDraft(id: comment.id, pageIndex: comment.pageIndex, x: comment.x, y: comment.y,
                                        rects: comment.rects, markID: comment.markID), text: comment.text)
            case .handnote:
                config?.onOpenHandnote(pin.itemID)
            case .bookmark:
                guard let page = annotation.page else { return }
                let rect = view.convert(annotation.bounds, from: page)
                config?.onBookmarkClick(pin.itemID, view, rect)
            }
        }

        // MARK: Auswahl, Striche, Treffer

        private func markID(onPage page: Int, x: Double, y: Double) -> String? {
            config?.data.marks.last { $0.pageIndex == page && AnnotationLogic.hit($0, x: x, y: y) }?.id
        }

        private func finishStroke(page: Int, points: [[Double]]) {
            guard let config, points.count >= 1 else { return }
            let simplified = AnnotationLogic.simplify(points)
            config.onAddMark(AnnotationMark(id: AnnotationLogic.newID(), pageIndex: page, kind: .pen, color: config.color,
                                            rects: nil, points: simplified, width: 0.0034, text: nil,
                                            createdAt: AnnotationLogic.nowISO()))
        }

        private func finishSelection() {
            guard let view, let config, let document = view.document, let selection = view.currentSelection else { return }
            var perPage: [Int: [NRect]] = [:]
            for line in selection.selectionsByLine() {
                for page in line.pages {
                    let rect = line.bounds(for: page)
                    guard rect.width > 0.5, rect.height > 0.5 else { continue }
                    perPage[document.index(for: page), default: []].append(PDFGeometry.normalize(rect, on: page))
                }
            }
            let text = (selection.string ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let pages = perPage.keys.sorted()
            defer { view.clearSelection() }
            guard !pages.isEmpty else { return }
            if config.tool == .highlight {
                for (i, page) in pages.enumerated() {
                    config.onAddMark(AnnotationMark(id: AnnotationLogic.newID(), pageIndex: page, kind: .highlight, color: config.color,
                                                    rects: AnnotationLogic.mergeRects(perPage[page] ?? []), points: nil, width: nil,
                                                    text: i == 0 && !text.isEmpty ? String(text.prefix(400)) : nil,
                                                    createdAt: AnnotationLogic.nowISO()))
                }
            } else if config.tool == .comment, let page = pages.first {
                let rects = AnnotationLogic.mergeRects(perPage[page] ?? [])
                guard let first = rects.first else { return }
                openEditor(CommentDraft(pageIndex: page, x: min(0.97, first.x + first.w), y: first.y, rects: rects), text: "")
            }
        }

        // MARK: Kontextmenü

        private func contextMenu(for context: ViewerContext) -> NSMenu? {
            guard let config else { return nil }
            let menu = NSMenu()
            for entry in config.menuEntries(context) {
                if entry.isSeparator { menu.addItem(.separator()); continue }
                menu.addItem(ClosureMenuItem(title: entry.title, action: entry.action))
            }
            return menu.items.isEmpty ? nil : menu
        }

        // MARK: Kommentar-Editor (Popover)

        private func openEditor(_ draft: CommentDraft, text: String) {
            guard let view, let document = view.document, let page = document.page(at: draft.pageIndex) else { return }
            popover?.close()
            let session = CommentEditorSession(draft: draft, text: text)
            session.onFinish = { [weak self] draft, text in self?.commitComment(draft, text: text) }
            let pagePoint = PDFGeometry.point(x: draft.x, y: draft.y, on: page)
            let rect = view.convert(CGRect(x: pagePoint.x - 10, y: pagePoint.y - 10, width: 20, height: 20), from: page)
            let popover = NSPopover()
            popover.behavior = .transient
            popover.delegate = self
            popover.contentViewController = NSHostingController(rootView: CommentEditorView(session: session) { [weak popover] in popover?.close() })
            editorSession = session
            self.popover = popover
            popover.show(relativeTo: rect, of: view, preferredEdge: .maxX)
        }

        func popoverDidClose(_ notification: Notification) {
            // Schließen per Klick daneben speichert den Text (wie Esc/Speichern).
            editorSession?.finish()
            editorSession = nil
            popover = nil
        }

        private func commitComment(_ draft: CommentDraft, text: String) {
            guard let config else { return }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                if let id = draft.id { config.onDeleteComment(id) }
            } else {
                config.onSaveComment(draft, trimmed)
            }
        }
    }
}

/// Popover-Zustand: sorgt dafür, dass Speichern/Schließen genau einmal auslöst.
@MainActor
final class CommentEditorSession: ObservableObject {
    let draft: CommentDraft
    @Published var text: String
    var onFinish: ((CommentDraft, String) -> Void)?
    private var finished = false
    /// `true` nach „Löschen“: der Text zählt dann als leer.
    var deleteRequested = false

    init(draft: CommentDraft, text: String) {
        self.draft = draft
        self.text = text
    }

    func finish() {
        guard !finished else { return }
        finished = true
        onFinish?(draft, deleteRequested ? "" : text)
    }
}

private struct CommentEditorView: View {
    @ObservedObject var session: CommentEditorSession
    var close: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $session.text)
                .font(.system(size: 13))
                .focused($focused)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(width: 260, height: 84)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(0.05)))
                .overlay(alignment: .topLeading) {
                    if session.text.isEmpty {
                        Text("Kommentar …")
                            .font(.system(size: 13))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 11)
                            .padding(.top, 14)
                            .allowsHitTesting(false)
                    }
                }
            HStack {
                if session.draft.id != nil {
                    Button("Löschen", role: .destructive) { session.deleteRequested = true; close() }
                }
                Spacer()
                Button("Speichern") { close() }
                    .keyboardShortcut(.return, modifiers: [.command])
                    .buttonStyle(.accentProminent)
                    .controlSize(.small)
            }
            .controlSize(.small)
        }
        .padding(12)
        .onAppear { focused = true }
    }
}

/// Einzelner Menüpunkt mit Closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, action: @escaping () -> Void) {
        handler = action
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) wird nicht verwendet") }

    @objc private func run() { handler() }
}
