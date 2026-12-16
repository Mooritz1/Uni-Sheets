import QuickLookUI
import SwiftUI

/// Modul-Viewer (Phase 4).
///
/// Aufbau: Header (Modulname, Klausurtermin-Pill; Timer-Pill oben rechts in der freien Fläche neben den
/// Breadcrumbs), links die Seitenleiste mit Vorlesungen/Themen, rechts der Viewer. Ein Klick auf ein Thema
/// öffnet die Originaldatei an der passenden Seite; per Umschalter erscheint daneben die Stichpunkt-Karte.
/// Beim Scrollen in der PDF folgt die Auswahl (Seitenleiste + Karte) dem sichtbaren Thema.
struct ModuleView: View {
    let node: BubbleNode
    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme

    @State private var moduleURL: URL?
    @State private var loadError: String?
    /// Dateien laut Finder – nur als Rückfall, solange noch keine Analyse vorliegt.
    @State private var scannedFiles: [ScannedItem] = []
    @State private var selectedPath: String?
    @State private var selectedTopicID: UUID?
    @State private var jump: PageJump?
    @State private var jumpCounter = 0
    @State private var currentPage: Int?
    /// Seite des letzten eigenen Sprungs – das daraus folgende Seitenwechsel-Ereignis ist kein Scrollen des Nutzers.
    @State private var pendingJumpPage: Int?
    @State private var filter = ""
    @State private var expanded: Set<String> = []
    @State private var didInitialSelection = false
    /// Live-Werte während des Ziehens der Trenner (erst beim Loslassen gespeichert).
    @State private var sidebarWidthDrag: Double?
    @State private var cardFractionDrag: Double?
    /// Unterlagen (Dateien + PDF) oder Lernzettel (Klausurvorbereitung des ganzen Moduls).
    @State private var pane: ModulePane = .documents

    /// Analyse-Index plus eigene Titel/Abschnitte (nur Anzeige – die Analyse bleibt unberührt).
    private var index: ModuleIndex? {
        model.analysis.index(for: node.id).map { AnnotationLogic.apply(model.annotations.annotations(for: node.id), to: $0) }
    }
    /// Geöffnete Mitschrift neben der PDF.
    @State private var handnoteID: String?
    /// Modul-Chat mit der lokalen KI (schwebendes Fenster).
    @State private var chat: ModuleChatController?
    @State private var chatOpen = false
    @State private var chatDrag: CGSize = .zero
    @AppStorage("moduleChatOffsetX") private var chatOffsetX: Double = 0
    @AppStorage("moduleChatOffsetY") private var chatOffsetY: Double = 0
    private var hasAnalyzedDocuments: Bool { !(index?.documents.isEmpty ?? true) }

    private var selectedDocument: IndexedDocument? {
        guard let selectedPath else { return nil }
        return index?.document(withRelativePath: selectedPath)
    }

    private var selectedTopic: Topic? {
        guard let selectedTopicID else { return nil }
        return index?.topic(withID: selectedTopicID)?.0
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if pane == .studyGuide, let index, hasAnalyzedDocuments {
                StudyGuideView(moduleID: node.id, moduleTitle: node.title, index: index) { documentID, page, topicID in
                    openFromStudyGuide(documentID: documentID, page: page, topicID: topicID)
                }
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.bottom, Theme.Spacing.m)
                .transition(.opacity)
            } else if pane == .bookmarks {
                BookmarksPane(moduleID: node.id, index: index) { path, page, handnote in
                    openFromBookmarks(path: path, page: page, handnoteID: handnote)
                }
                .transition(.opacity)
            } else if pane == .planner {
                PlannerView(node: node, moduleURL: moduleURL)
                    .transition(.opacity)
            } else {
                documentsPane
            }
        }
        .animation(theme.reduceMotion ? nil : .easeInOut(duration: 0.2), value: pane)
        .overlay(alignment: .topTrailing) {
            TimerPill()
                .padding(.trailing, Theme.Spacing.l)
                .padding(.top, Theme.Spacing.m)
        }
        .overlay(alignment: .topTrailing) { chatOverlay }
        .task(id: node.id) { await load() }
        .onChange(of: node.id) { _, _ in chatOpen = false; chat = nil }
        .onChange(of: index?.documents.map(\.id)) { _, _ in ensureSelection() }
    }

    private var documentsPane: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: sidebarWidth)
            ResizeHandle(axisLabel: "Seitenleiste") { delta in
                sidebarWidthDrag = Self.clampSidebar((sidebarWidthDrag ?? model.settings.moduleSidebarWidth) + delta)
            } onEnd: {
                if let width = sidebarWidthDrag { model.settings.moduleSidebarWidth = width }
                sidebarWidthDrag = nil
            }
            viewerColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.bottom, Theme.Spacing.m)
    }

    /// Sprung aus dem Lernzettel in die Originaldatei.
    private func openFromStudyGuide(documentID: UUID, page: Int, topicID: UUID?) {
        guard let index, let document = index.documents.first(where: { $0.id == documentID }) else { return }
        pane = .documents
        if let section = ModuleOutline.sections(for: index).first(where: { $0.documentIDs.contains(documentID) }) {
            expanded.insert(section.id.uuidString)
            expanded.insert("doc-\(documentID.uuidString)")
        }
        let topic = topicID ?? ModuleOutline.topic(containing: page, in: document)?.id
        select(document: document, topicID: topic, page: page)
    }

    /// Sprung aus dem Lesezeichen-Tab in Datei und Seite.
    private func openFromBookmarks(path: String, page: Int, handnoteID: String?) {
        guard let index, let document = index.document(withRelativePath: path) else { return }
        pane = .documents
        if let section = ModuleOutline.sections(for: index).first(where: { $0.documentIDs.contains(document.id) }) {
            expanded.insert(section.id.uuidString)
            expanded.insert("doc-\(document.id.uuidString)")
        }
        select(document: document, topicID: ModuleOutline.topic(containing: page, in: document)?.id, page: page)
        self.handnoteID = handnoteID
    }

    private var sidebarWidth: CGFloat { CGFloat(sidebarWidthDrag ?? model.settings.moduleSidebarWidth) }
    private var cardFraction: Double { cardFractionDrag ?? model.settings.moduleCardFraction }

    static func clampSidebar(_ width: Double) -> Double { min(440, max(220, width)) }
    static func clampCard(_ fraction: Double) -> Double { min(0.65, max(0.25, fraction)) }

    // MARK: Modul-Chat

    private func toggleChat() {
        if chat == nil || chat?.moduleID != node.id { chat = ModuleChatController(moduleID: node.id, model: model) }
        withAnimation(theme.reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85)) { chatOpen.toggle() }
    }

    @ViewBuilder
    private var chatOverlay: some View {
        if chatOpen, let chat {
            GeometryReader { geo in
                let size = CGSize(width: 400, height: 540)
                let maxX = max(0, geo.size.width - size.width - 32)
                let maxY = max(0, geo.size.height - size.height - 120)
                // Versatz von der Startposition oben rechts (unter dem Header), auf das Fenster begrenzt.
                let x = min(0, max(-maxX, chatOffsetX + chatDrag.width))
                let y = min(maxY, max(0, chatOffsetY + chatDrag.height))
                ModuleChatPanel(chat: chat, index: index,
                                focusPath: pane == .documents ? selectedPath : nil,
                                focusPage: pane == .documents ? currentPage : nil,
                                onOpenSource: { openFromBookmarks(path: $0.documentPath, page: $0.page, handnoteID: nil) },
                                onClose: { withAnimation(theme.reduceMotion ? nil : .easeOut(duration: 0.2)) { chatOpen = false } },
                                onDrag: { chatDrag = $0 },
                                onDragEnd: {
                                    chatOffsetX = min(0, max(-maxX, chatOffsetX + chatDrag.width))
                                    chatOffsetY = min(maxY, max(0, chatOffsetY + chatDrag.height))
                                    chatDrag = .zero
                                })
                .offset(x: x, y: y)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.trailing, Theme.Spacing.l)
                .padding(.top, 112)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing)))
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(node.title)
                .font(.system(size: 26, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
                .ambientGlow()
            HStack(spacing: Theme.Spacing.s) {
                ExamDatePill(moduleID: node.id, moduleTitle: node.title)
                if let index, !index.documents.isEmpty {
                    Text(Self.summary(of: index))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: Theme.Spacing.s)
                PaneSwitch(pane: $pane, showsStudyGuide: hasAnalyzedDocuments,
                           refinement: model.analysis.refinement[node.id])
                if ModuleChatController.isAvailable(model.settings.localAI), hasAnalyzedDocuments {
                    ChatToggle(isOn: chatOpen) { toggleChat() }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.top, 62)
        .padding(.bottom, Theme.Spacing.m)
    }

    static func summary(of index: ModuleIndex) -> String {
        let documents = index.documents.count
        let topics = index.documents.reduce(0) { $0 + $1.topics.reduce(0) { $0 + $1.flattened.count } }
        let lectures = index.groups.filter { $0.number != nil }.count
        var parts: [String] = []
        if index.mode == .structured, lectures > 0 { parts.append(lectures == 1 ? "1 Vorlesung" : "\(lectures) Vorlesungen") }
        parts.append(documents == 1 ? "1 Datei" : "\(documents) Dateien")
        parts.append(topics == 1 ? "1 Thema" : "\(topics) Themen")
        return parts.joined(separator: " · ")
    }

    // MARK: Seitenleiste

    @ViewBuilder
    private var sidebar: some View {
        Group {
            if let index, hasAnalyzedDocuments {
                ModuleSidebar(moduleID: node.id,
                              sections: ModuleOutline.decorate(ModuleOutline.sections(for: index, filter: filter), index: index,
                                                               annotations: model.annotations.annotations(for: node.id)),
                              selectedDocumentID: selectedDocument?.id,
                              selectedTopicID: selectedTopicID,
                              filter: $filter,
                              expanded: $expanded,
                              onSelectDocument: { id in
                                  if let document = index.documents.first(where: { $0.id == id }) {
                                      select(document: document, topicID: nil, page: 0)
                                  }
                              },
                              onSelectRow: { row in
                                  guard let document = index.documents.first(where: { $0.id == row.documentID }) else { return }
                                  select(document: document, topicID: row.topicID, page: row.pageIndex ?? 0)
                              },
                              rowMenu: { row in rowMenuActions(for: row, in: index) },
                              onRename: { row in
                                  guard let topicID = row.topicID,
                                        let document = index.documents.first(where: { $0.id == row.documentID }) else { return }
                                  annotationActions.renameTopic(path: document.relativePath, topicID: topicID, shownTitle: row.title)
                              },
                              extraOptions: optionActions(),
                              layoutHandlers: layoutActions(for: index).handlers())
            } else {
                fallbackFileList
            }
        }
        .glassCard(radius: Theme.Radius.card)
    }

    /// Solange die Analyse läuft: einfache Dateiliste aus dem Finder.
    private var fallbackFileList: some View {
        VStack(alignment: .leading, spacing: 0) {
            AnalysisStatusRow(moduleID: node.id)
                .padding(.top, Theme.Spacing.xs)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(scannedFiles, id: \.relativePath) { item in
                        Button { selectFile(item.relativePath) } label: {
                            HStack(spacing: Theme.Spacing.xs) {
                                Image(systemName: item.fileType == .pdf ? "doc.richtext" : "doc")
                                    .foregroundStyle(.secondary)
                                Text(item.relativePath)
                                    .lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .font(.system(size: 12.5))
                            .padding(.horizontal, Theme.Spacing.s)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(selectedPath == item.relativePath ? Color.primary.opacity(0.07) : .clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(Theme.Spacing.s)
            }
        }
    }

    // MARK: Eigene Titel, Abschnitte, Lesezeichen (Seitenleiste)

    private var annotationActions: AnnotationActions { AnnotationActions(model: model, moduleID: node.id) }

    private func layoutActions(for index: ModuleIndex) -> LayoutActions {
        LayoutActions(model: model, moduleID: node.id, index: index)
    }

    private func rowMenuActions(for row: OutlineRow, in index: ModuleIndex) -> [SidebarMenuAction] {
        guard let document = index.documents.first(where: { $0.id == row.documentID }) else { return [] }
        let path = document.relativePath
        let actions = annotationActions
        guard let topicID = row.topicID else {
            var docItems: [SidebarMenuAction] = layoutActions(for: index).documentActions(path: path)
            docItems.append(.divider)
            docItems.append(SidebarMenuAction(title: "Abschnitt auf Seite \((currentPage ?? 0) + 1) anlegen …") {
                actions.addSection(path: path, page: currentPage ?? 0)
            })
            return docItems
        }
        let isCustom = actions.isCustomTopic(path: path, topicID: topicID)
        let start = row.pageIndex ?? 0
        let topic = document.topics.lazy.flatMap(\.flattened).first { $0.id == topicID }
        let end = topic?.endPageIndex ?? start
        var items: [SidebarMenuAction] = [
            SidebarMenuAction(title: "Umbenennen …") { actions.renameTopic(path: path, topicID: topicID, shownTitle: row.title) },
        ]
        if actions.hasCustomTitle(path: path, topicID: topicID) {
            items.append(SidebarMenuAction(title: "Originaltitel wiederherstellen") { actions.restoreTitle(path: path, topicID: topicID) })
        }
        items.append(.divider)
        items.append(SidebarMenuAction(title: "Unterabschnitt anlegen …") {
            actions.addSection(path: path, page: start, parent: .key(actions.topicKeyForParent(path: path, topicID: topicID)))
        })
        items.append(SidebarMenuAction(title: "Abschnitt darunter anlegen …") {
            actions.addSection(path: path, page: min(max(0, document.pageCount - 1), end + 1), parent: .topLevel)
        })
        let marked = actions.hasBookmark(path: path, page: start)
        items.append(SidebarMenuAction(title: marked ? "Lesezeichen entfernen" : "Lesezeichen auf Startseite setzen") {
            actions.toggleBookmark(path: path, page: start, title: row.title)
        })
        items.append(.divider)
        items.append(SidebarMenuAction(title: isCustom ? "Abschnitt löschen" : "Aus der Liste ausblenden", isDestructive: isCustom) {
            actions.removeTopic(path: path, topicID: topicID)
        })
        return items
    }

    private func optionActions() -> [SidebarMenuAction] {
        let layoutItems: [SidebarMenuAction] = index.map { layoutActions(for: $0).optionItems() } ?? []
        guard let path = selectedPath, let document = selectedDocument else { return layoutItems }
        let actions = annotationActions
        let doc = model.annotations.annotations(for: node.id).doc(path)
        var items: [SidebarMenuAction] = layoutItems
        if !layoutItems.isEmpty { items.append(.divider) }
        items.append(SidebarMenuAction(title: "Themen-Abschnitt auf Seite \((currentPage ?? 0) + 1) anlegen …") {
            actions.addSection(path: path, page: min(currentPage ?? 0, max(0, document.pageCount - 1)))
        })
        if !doc.hiddenTopics.isEmpty {
            items.append(SidebarMenuAction(title: "Ausgeblendete Abschnitte zeigen (\(doc.hiddenTopics.count))") { actions.restoreHidden(path: path) })
        }
        if !doc.topicTitles.isEmpty || !doc.customTopics.isEmpty {
            items.append(SidebarMenuAction(title: "Eigene Titel dieser Datei zurücksetzen …", isDestructive: true) { actions.resetTitles(path: path) })
        }
        return items
    }

    // MARK: Viewer

    private var viewerColumn: some View {
        VStack(spacing: Theme.Spacing.s) {
            viewerHeader
            GeometryReader { proxy in
                let showsCard = model.settings.moduleShowsKeyPointCard && selectedDocument != nil
                let cardWidth = proxy.size.width * cardFraction
                HStack(spacing: 0) {
                    documentArea
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                        .glassCard(radius: Theme.Radius.card)
                    if showsCard, let document = selectedDocument {
                        ResizeHandle(axisLabel: "Stichpunkt-Karte") { delta in
                            guard proxy.size.width > 0 else { return }
                            cardFractionDrag = Self.clampCard(cardFraction - delta / proxy.size.width)
                        } onEnd: {
                            if let fraction = cardFractionDrag { model.settings.moduleCardFraction = fraction }
                            cardFractionDrag = nil
                        }
                        KeyPointCard(moduleID: node.id, document: document, topic: selectedTopic,
                                     canJump: document.fileType == .pdf,
                                     onJump: { page in requestJump(to: page) },
                                     onSelectTopic: { topic in
                                         select(document: document, topicID: topic.id, page: topic.pageIndex)
                                     })
                            .frame(width: cardWidth)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .animation(theme.reduceMotion ? nil : Theme.Motion.arrange, value: showsCard)
            }
        }
        .padding(.leading, 2)
    }

    private var viewerHeader: some View {
        HStack(spacing: Theme.Spacing.s) {
            VStack(alignment: .leading, spacing: 1) {
                Text(viewerTitle)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let subtitle = viewerSubtitle {
                    Text(subtitle)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: Theme.Spacing.s)
            if let url = selectedFileURL {
                HeaderIconButton(systemImage: "arrow.up.forward.app", help: "Mit Standard-App öffnen") {
                    NSWorkspace.shared.open(url)
                }
            }
            SplitToggle(isOn: Binding(
                get: { model.settings.moduleShowsKeyPointCard },
                set: { model.settings.moduleShowsKeyPointCard = $0 }))
                .disabled(selectedDocument == nil)
        }
        .padding(.horizontal, Theme.Spacing.xs)
        .frame(height: 38)
    }

    private var viewerTitle: String {
        if let selectedTopic { return selectedTopic.title }
        if let selectedDocument { return ModuleOutline.displayTitle(of: selectedDocument) }
        if let selectedPath { return (selectedPath as NSString).lastPathComponent }
        return node.title
    }

    private var viewerSubtitle: String? {
        guard let selectedPath else { return nil }
        var parts = [(selectedPath as NSString).lastPathComponent]
        if let currentPage, let count = selectedDocument?.pageCount, count > 0, selectedDocument?.fileType == .pdf {
            parts.append("Seite \(currentPage + 1) von \(count)")
        }
        return parts.joined(separator: " · ")
    }

    private var selectedFileURL: URL? {
        guard let selectedPath, let moduleURL else { return nil }
        return moduleURL.appending(path: selectedPath)
    }

    @ViewBuilder
    private var documentArea: some View {
        if let loadError {
            ContentUnavailableView("Modulordner nicht erreichbar", systemImage: "folder.badge.questionmark",
                                   description: Text(loadError))
        } else if let url = selectedFileURL {
            if DocumentFileType.from(url: url) == .pdf {
                AnnotatedPDFArea(moduleID: node.id, relativePath: selectedPath ?? "", url: url, jump: jump,
                                 currentPage: currentPage ?? 0, index: index, handnoteID: $handnoteID,
                                 onPageChange: { page in pageChanged(to: page) },
                                 onJump: { page in requestJump(to: page) })
            } else {
                QuickLookPreview(url: url)
            }
        } else if node.isVirtual {
            ContentUnavailableView("Virtuelles Modul", systemImage: "link.badge.plus",
                                   description: Text("Verknüpfe das Modul per Rechtsklick mit einem Finder-Ordner."))
        } else if scannedFiles.isEmpty && !hasAnalyzedDocuments && moduleURL != nil {
            ContentUnavailableView("Noch keine Unterlagen", systemImage: "tray",
                                   description: Text("Lege PDFs in den Modulordner – sie erscheinen hier automatisch."))
        } else {
            ContentUnavailableView("Thema wählen", systemImage: "text.book.closed",
                                   description: Text("Wähle links eine Vorlesung oder ein Thema."))
        }
    }

    // MARK: Auswahl & Sprung

    private func select(document: IndexedDocument, topicID: UUID?, page: Int) {
        if selectedPath != document.relativePath {
            selectedPath = document.relativePath
            currentPage = nil
            handnoteID = nil
        }
        selectedTopicID = topicID
        requestJump(to: page)
    }

    private func selectFile(_ relativePath: String) {
        selectedPath = relativePath
        selectedTopicID = nil
        currentPage = nil
        handnoteID = nil
        requestJump(to: 0)
    }

    private func requestJump(to page: Int) {
        jumpCounter += 1
        jump = PageJump(pageIndex: page, token: jumpCounter)
        pendingJumpPage = page
    }

    /// Scrollen in der PDF: Auswahl folgt dem Thema der sichtbaren Seite.
    private func pageChanged(to page: Int) {
        currentPage = page
        if let pending = pendingJumpPage {
            pendingJumpPage = nil
            if pending == page { return }
        }
        guard let document = selectedDocument else { return }
        let topic = ModuleOutline.topic(containing: page, in: document, keeping: selectedTopicID)
        if topic?.id != selectedTopicID, topic != nil || selectedTopicID != nil {
            selectedTopicID = topic?.id
        }
    }

    /// Erste Auswahl bzw. Reparatur, wenn die gewählte Datei nach einer Neuanalyse verschwunden ist.
    private func ensureSelection() {
        guard let index, !index.documents.isEmpty else {
            if selectedPath == nil, let first = scannedFiles.first { selectFile(first.relativePath) }
            return
        }
        if let selectedPath, index.document(withRelativePath: selectedPath) != nil {
            if let selectedTopicID, index.topic(withID: selectedTopicID) == nil { self.selectedTopicID = nil }
            return
        }
        // Im Rückfall-Modus gewählte, noch nicht analysierte Datei behalten.
        if let selectedPath, scannedFiles.contains(where: { $0.relativePath == selectedPath }), didInitialSelection { return }
        let sections = ModuleOutline.sections(for: index)
        guard let first = sections.first, let documentID = first.primaryDocumentID,
              let document = index.documents.first(where: { $0.id == documentID }) else { return }
        if !didInitialSelection { expanded.insert(first.id.uuidString) }
        didInitialSelection = true
        select(document: document, topicID: nil, page: 0)
    }

    private func load() async {
        filter = ""
        expanded = []
        selectedPath = nil
        selectedTopicID = nil
        didInitialSelection = false
        loadError = nil
        guard !node.isVirtual else { scannedFiles = []; return }
        guard let url = model.resolveURL(for: node.id) else {
            loadError = "„\(node.title)“ wurde im Finder nicht gefunden."
            return
        }
        moduleURL = url
        await model.study.load(node.id)
        await model.annotations.load(node.id)
        let loaded = await model.analysis.loadIndex(for: node.id)
        if loaded == nil, model.analysis.phases[node.id] == nil { model.analysis.enqueue(node.id) }
        let access = SecurityScopedAccess(url)
        let scanned = await Task.detached(priority: .userInitiated) {
            (try? FolderScanner(maxDepth: 6).scan(root: access.url)) ?? ScannedItem(
                name: "", relativePath: "", isDirectory: true, fileType: nil, children: [])
        }.value
        scannedFiles = Self.flattenFiles(scanned)
        ensureSelection()
    }

    static func flattenFiles(_ item: ScannedItem) -> [ScannedItem] {
        item.children.flatMap { $0.isDirectory ? flattenFiles($0) : [$0] }
    }
}

// MARK: - Bausteine

enum ModulePane: Hashable {
    case documents
    case studyGuide
    case bookmarks
    case planner
}

/// Umschalter „Unterlagen | Lernzettel | Planung“ im Modul-Header (Glas-Kapsel mit gleitender Markierung).
private struct PaneSwitch: View {
    @Binding var pane: ModulePane
    let showsStudyGuide: Bool
    let refinement: (done: Int, total: Int)?
    @Environment(\.themeContext) private var theme
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 2) {
            segment(.documents, title: "Unterlagen", systemImage: "doc.on.doc", key: "1")
            if showsStudyGuide {
                segment(.studyGuide, title: "Lernzettel", systemImage: "list.bullet.rectangle.portrait", key: "2")
            }
            segment(.bookmarks, title: "Lesezeichen", systemImage: "bookmark", key: "3")
            segment(.planner, title: "Planung", systemImage: "calendar.badge.clock", key: "4")
        }
        .padding(3)
        .glassCapsule()
        .overlay(alignment: .bottom) {
            if let refinement, refinement.total > 0 {
                Text("Apple Intelligence verfeinert \(refinement.done)/\(refinement.total)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize()
                    .offset(y: 16)
                    .help("Die Zusammenfassungen werden im Hintergrund auf deinem Mac ausformuliert.")
            }
        }
    }

    private func segment(_ value: ModulePane, title: String, systemImage: String, key: KeyEquivalent) -> some View {
        Button {
            withAnimation(theme.reduceMotion ? nil : Theme.Motion.hover) { pane = value }
        } label: {
            Label(title, systemImage: systemImage)
                .font(.system(size: 12, weight: pane == value ? .semibold : .regular))
                .foregroundStyle(pane == value ? .primary : .secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background {
                    if pane == value {
                        Capsule().fill(.primary.opacity(0.08)).matchedGeometryEffect(id: "pane", in: selection)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(key, modifiers: [.command])
        .help("\(title) (⌘\(String(key.character)))")
    }
}

/// Symbol neben „Unterlagen | Lernzettel | …“: öffnet den Modul-Chat mit der lokalen KI.
private struct ChatToggle: View {
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("KI fragen", systemImage: isOn ? "bubble.left.and.text.bubble.right.fill" : "bubble.left.and.text.bubble.right")
                .labelStyle(.iconOnly)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isOn ? .primary : .secondary)
                .frame(width: 32, height: 28)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassCapsule()
        .keyboardShortcut("j", modifiers: [.command])
        .help("KI zu diesem Modul fragen (⌘J)")
    }
}

/// Umschalter für den Split-Screen mit der Stichpunkt-Karte.
private struct SplitToggle: View {
    @Binding var isOn: Bool
    @Environment(\.themeContext) private var theme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: isOn ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
                Text("Stichpunkte")
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(isOn ? .primary : .secondary)
            .padding(.horizontal, Theme.Spacing.s)
            .padding(.vertical, 6)
            .background(Capsule().fill(.primary.opacity(isOn ? 0.07 : 0)))
            .glassCapsule()
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .keyboardShortcut("k", modifiers: [.command])
        .help(isOn ? "Stichpunkt-Karte ausblenden (⌘K)" : "Stichpunkt-Karte einblenden (⌘K)")
        .accessibilityLabel("Stichpunkt-Karte")
        .accessibilityValue(isOn ? "eingeblendet" : "ausgeblendet")
    }
}

private struct HeaderIconButton: View {
    let systemImage: String
    let help: String
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(.primary.opacity(hovering ? 0.06 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// Schmaler, unsichtbarer Trenner mit Hairline beim Überfahren; ziehen ändert die Breite.
struct ResizeHandle: View {
    let axisLabel: String
    var onDrag: (Double) -> Void
    var onEnd: () -> Void
    @Environment(\.themeContext) private var theme
    @State private var hovering = false
    @State private var lastX: CGFloat?

    var body: some View {
        Rectangle()
            .fill(.clear)
            .frame(width: 10)
            .overlay(
                Capsule()
                    .fill(.primary.opacity(hovering || lastX != nil ? theme.hairline * 2.2 : 0))
                    .frame(width: 2, height: 36))
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let previous = lastX ?? value.startLocation.x
                        onDrag(Double(value.location.x - previous))
                        lastX = value.location.x
                    }
                    .onEnded { _ in
                        lastX = nil
                        onEnd()
                    })
            .accessibilityLabel("Breite \(axisLabel) ändern")
    }
}

/// Quick-Look-Vorschau für Nicht-PDF-Formate (PPTX, DOCX, Bilder).
struct QuickLookPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view: QLPreviewView = QLPreviewView(frame: .zero, style: .normal)
        view.autostarts = true
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if view.previewItem?.previewItemURL != url {
            view.previewItem = url as NSURL
        }
    }
}

/// Einzelne Datei-Bubble: zeigt die Datei direkt an.
struct DocumentPreviewView: View {
    let node: BubbleNode
    @Environment(AppModel.self) private var model
    @State private var url: URL?
    @State private var resolved = false

    var body: some View {
        Group {
            if let url {
                if DocumentFileType.from(url: url) == .pdf {
                    PDFKitView(url: url)
                } else {
                    QuickLookPreview(url: url)
                }
            } else if resolved {
                ContentUnavailableView("Datei nicht gefunden", systemImage: "doc.badge.ellipsis")
            }
        }
        .padding(.top, 60)
        .task(id: node.id) {
            url = model.resolveURL(for: node.id)
            resolved = true
        }
    }
}
