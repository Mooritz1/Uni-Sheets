import AppKit
import Foundation
import Observation
import OSLog

/// Persistierbarer Teil des Zustands, der gemeinsam gespeichert wird.
struct UserAlert: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var message: String
    /// Gesetzt, wenn zu diesem Fehler ein anonymer Bericht angeboten werden darf (Einstellung „Bei Fehlern nachfragen“).
    var reportable: String? = nil
}

/// Richtung und Ursprung eines Ebenenwechsels.
struct NavigationTransition: Equatable, Sendable {
    var zoomingIn: Bool
    /// Normalisierter Fensterpunkt (0…1), um den gezoomt wird.
    var anchor: CanvasPoint
}

/// Zentrale Zustandsverwaltung (Main Actor). Views lesen hieraus und rufen nur Methoden auf.
@MainActor
@Observable
final class AppModel {
    // MARK: Zustand

    private(set) var graph: BubbleGraph
    private(set) var bookmarks: BookmarkRegistry
    /// IDs getrennter Uni-Ordner, damit beim erneuten Verknüpfen alles wieder zusammenpasst.
    private(set) var detached = DetachedFolders()
    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            timer.apply(settings.timer)
            scheduleSave(.settings)
            if settings.liveSyncEnabled != oldValue.liveSyncEnabled { restartWatchers() }
            if settings.hideFileExtensions != oldValue.hideFileExtensions { applyExtensionSetting() }
            let ai = settings.localAI, old = oldValue.localAI
            if ai.provider != old.provider || ai.model != old.model || ai.notes != old.notes || ai.vision != old.vision {
                analysis.scheduleAllRefinements()
            }
            if ai.schedule != old.schedule {
                scheduler?.tick()
                // „Nur im Zeitraum“ wieder aus: offene Dateien gleich weiter auswerten.
                if old.schedule.onlyInWindow && !(ai.schedule.enabled && ai.schedule.onlyInWindow) { analysis.scheduleAllRefinements() }
            }
        }
    }

    /// Aktuell geöffnete Bubble. Die Breadcrumbs ergeben sich aus dem Pfad zur Wurzel.
    private(set) var currentNodeID: UUID
    private var history: [UUID] = []
    /// Art des letzten Ebenenwechsels (für den Zoom-Übergang in `RootView`).
    private(set) var lastTransition = NavigationTransition(zoomingIn: true, anchor: CanvasPoint(x: 0.5, y: 0.5))
    @ObservationIgnored private var zoomOrigins: [UUID: CanvasPoint] = [:]

    /// Gerade laufende Auto-Scans (für Fortschrittsanzeige).
    private(set) var scanningNodeIDs: Set<UUID> = []
    /// Module, deren Inhalt sich geändert hat und die (neu) analysiert werden müssen.
    /// Phase 2 (Analyse-Engine) konsumiert diese Menge.
    private(set) var pendingAnalysis: [UUID: ModuleMode] = [:]

    var alert: UserAlert?
    let timer: LearningTimer
    /// Offline-Analyse aller Module (Phase 2). Views lesen Indizes und Status hieraus.
    let analysis: AnalysisCoordinator
    /// Geplanter KI-Durchlauf (z. B. nachts).
    @ObservationIgnored private var scheduler: AIScheduler?
    /// Speicher-Freimachen für den Nachtlauf (Protokoll und beendete Apps), erst nach `load()` vorhanden.
    var memoryRelief: MemoryReliefRunner? { scheduler?.relief }
    /// Stromschutz: Die lokale KI läuft nur bei offenem Fenster und am Netzteil.
    let aiPower = AIPowerGuard()
    /// Der Systemdienst des früheren „Mac zum Nachtlauf wecken“ ist noch eingerichtet.
    private(set) var legacyWakeInstalled = false
    /// Lernfortschritt (Themenstatus, Lernkarten, erledigte Aufgaben) je Modul.
    let study: StudyController
    /// Eigene Titel, Lesezeichen, Markierungen, Kommentare und Mitschriften je Modul.
    let annotations: AnnotationsController
    /// Eigene Notizen und freie Termine (mit Ordnern) je Modul.
    let planner: PlannerController
    /// Lernkarten (Stapel, Karten, Wiederholungen, Erinnerungen).
    let flashcards: FlashcardsController

    // MARK: Infrastruktur

    let paths: AppSupportPaths
    let files: JSONFileStore
    let indexStore: ModuleIndexStore
    private let logger = Logger(subsystem: "de.unisheets.app", category: "AppModel")

    private enum SaveTarget: Hashable { case graph, bookmarks, settings, detached }
    @ObservationIgnored private var pendingSaves: Set<SaveTarget> = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var watchers: [UUID: (watcher: FileWatcher, task: Task<Void, Never>, access: SecurityScopedAccess)] = [:]
    @ObservationIgnored private var rescanTasks: [UUID: Task<Void, Never>] = [:]
    /// Gesetzt, sobald „App komplett zurücksetzen“ läuft: Ab dann wird nichts mehr gespeichert.
    @ObservationIgnored private(set) var isResetting = false

    // MARK: Lebenszyklus

    init(paths: AppSupportPaths = .standard) {
        self.paths = paths
        self.files = JSONFileStore()
        self.indexStore = ModuleIndexStore(paths: paths, files: files)
        let defaultGraph = BubbleGraph.makeDefault()
        self.graph = defaultGraph
        self.bookmarks = BookmarkRegistry()
        self.settings = AppSettings()
        self.currentNodeID = defaultGraph.rootID
        self.timer = LearningTimer(settings: AppSettings().timer)
        self.analysis = AnalysisCoordinator()
        self.study = StudyController(paths: paths, files: files)
        self.annotations = AnnotationsController(paths: paths, files: files)
        self.planner = PlannerController(paths: paths, files: files)
        self.flashcards = FlashcardsController(paths: paths, files: files)
    }

    /// Dateiendungen in Bubble-Titeln ein-/ausblenden (Einstellung und Start).
    private func applyExtensionSetting() {
        if !GraphSynchronizer.applyExtensionVisibility(&graph, hide: settings.hideFileExtensions).isEmpty { scheduleSave(.graph) }
    }

    /// Lädt alle Nutzerdaten von der Platte. Einmal beim Start aufrufen.
    func load() async {
        do { try paths.prepare() } catch {
            report(error, title: "Datenordner konnte nicht angelegt werden")
        }
        if var loaded = await files.load(BubbleGraph.self, from: paths.graphFile) {
            loaded.repair()
            if loaded.adoptSoleLinkedRootIntoDocuments() { scheduleSave(.graph) }
            graph = loaded
        } else {
            scheduleSave(.graph)
        }
        if let loaded = await files.load(BookmarkRegistry.self, from: paths.bookmarksFile) {
            bookmarks = loaded
        }
        if let loaded = await files.load(AppSettings.self, from: paths.settingsFile) {
            settings = loaded
        }
        applyExtensionSetting()
        if let loaded = await files.load(DetachedFolders.self, from: paths.detachedFile) {
            detached = loaded
        }
        timer.apply(settings.timer)
        await flashcards.load()
        currentNodeID = initialNodeID()
        restartWatchers()
        analysis.attach(self)
        if scheduler == nil { scheduler = AIScheduler(model: self) }
        aiPower.start()
        aiPower.onChange = { [weak self] in self?.powerChanged() }
        scheduler?.start()
        powerChanged()
        legacyWakeInstalled = NightWakeCleanup().guardInstalled
        planner.onModuleFilesChanged = { [weak self] id in self?.analysis.enqueue(id) }
        // Alle verknüpften Module inkrementell prüfen (unveränderte Dateien werden übersprungen).
        analysis.enqueueAllModules()
    }

    /// Netzteil, Akkustand oder offene Fenster geprüft (`AIPowerGuard`): erst der Nachtlauf, dann die übrige Auswertung.
    private func powerChanged() {
        scheduler?.tick()
        analysis.powerChanged(resume: scheduler?.isInWindow != true)
    }

    /// Vor dem Beenden: laufende KI-Anfragen abbrechen und Modelle entladen.
    func stopAI() async {
        scheduler?.stop()
        LocalAISetup.shared.cancelBenchmark()
        await analysis.shutDownAI()
    }

    /// Entfernt den alten Weck-Dienst (macOS fragt nach dem Passwort).
    func removeLegacyWake() {
        do { try NightWakeCleanup().removeGuard() } catch {
            alert = UserAlert(title: "Nächtliches Wecken nicht entfernt", message: error.localizedDescription)
        }
        legacyWakeInstalled = NightWakeCleanup().guardInstalled
    }

    private func initialNodeID() -> UUID {
        switch settings.startScreen {
        case .canvas: graph.rootID
        case .lastOpened: settings.lastOpenedNodeID.flatMap { graph[$0]?.id } ?? graph.rootID
        case .node(let id): graph[id]?.id ?? graph.rootID
        }
    }

    /// Schreibt ausstehende Änderungen sofort (z. B. beim Beenden).
    func flush() async {
        saveTask?.cancel()
        guard !isResetting else { return }
        await performPendingSaves()
        await study.flush()
        await annotations.flush()
        await planner.flush()
        await flashcards.flush()
    }

    // MARK: Navigation

    var currentNode: BubbleNode { graph[currentNodeID] ?? graph.root }
    var breadcrumb: [BubbleNode] { graph.path(to: currentNodeID) }
    var canGoBack: Bool { !history.isEmpty }

    /// Öffnet eine Ebene. `origin` ist der normalisierte Fensterpunkt (0…1) der angeklickten Bubble,
    /// in den die Ansicht hineinzoomt.
    func open(_ id: UUID, from origin: CanvasPoint? = nil) {
        guard id != currentNodeID, graph[id] != nil else { return }
        prepareTransition(to: id, origin: origin)
        history.append(currentNodeID)
        if history.count > 50 { history.removeFirst(history.count - 50) }
        currentNodeID = id
        settings.lastOpenedNodeID = id
    }

    func goBack() {
        while let previous = history.popLast() {
            if graph[previous] != nil {
                prepareTransition(to: previous, origin: nil)
                currentNodeID = previous
                settings.lastOpenedNodeID = previous
                return
            }
        }
    }

    /// Zoom-Richtung und -Ursprung für den nächsten Ebenenwechsel (Design-Entscheidung 3).
    /// Hinein: Zoom in die angeklickte Bubble. Heraus (zu einem Vorfahren): Zoom zurück auf die Stelle,
    /// aus der man zuvor hineingezoomt ist.
    private func prepareTransition(to target: UUID, origin: CanvasPoint?) {
        let center = CanvasPoint(x: 0.5, y: 0.5)
        if graph.isAncestor(target, of: currentNodeID) {
            let path = graph.path(to: currentNodeID)
            var anchor = center
            if let index = path.firstIndex(where: { $0.id == target }), index + 1 < path.count {
                anchor = zoomOrigins[path[index + 1].id] ?? center
            }
            lastTransition = NavigationTransition(zoomingIn: false, anchor: anchor)
        } else {
            if let origin { zoomOrigins[target] = origin }
            lastTransition = NavigationTransition(zoomingIn: true, anchor: origin ?? center)
        }
    }

    func goHome() { open(graph.rootID) }

    // MARK: Bubbles bearbeiten

    @discardableResult
    func createVirtualBubble(named title: String, kind: BubbleKind = .folder, under parentID: UUID) -> UUID? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, graph[parentID] != nil else { return nil }
        let id = graph.insert(BubbleNode(title: trimmed, kind: kind), under: parentID)
        scheduleSave(.graph)
        return id
    }

    /// Erstellt eine neue Bubble, die mit einem Finder-Ordner oder einer Datei verknüpft ist.
    @discardableResult
    func createLinkedBubble(for url: URL, under parentID: UUID, kind: BubbleKind? = nil, autoScan: Bool) async -> UUID? {
        guard graph[parentID] != nil else { return nil }
        do {
            let bookmarkID = try bookmarks.register(url)
            let isDirectory = bookmarks.records[bookmarkID]?.isDirectory ?? false
            let resolvedKind = kind ?? Self.suggestedKind(for: url, isDirectory: isDirectory,
                                                          parentKind: graph[parentID]?.kind)
            let link = FinderLink(bookmarkID: bookmarkID, target: isDirectory ? .folder : .file)
            let id = graph.insert(
                BubbleNode(title: url.lastPathComponent, kind: resolvedKind, link: link, autoSyncEnabled: isDirectory && autoScan),
                under: parentID)
            scheduleSave(.graph, .bookmarks)
            if isDirectory && autoScan { await synchronize(nodeID: id) }
            restartWatchers()
            return id
        } catch {
            report(error, title: "Verknüpfung fehlgeschlagen")
            return nil
        }
    }

    /// Verknüpft eine bestehende (z. B. virtuelle) Bubble mit einem Finder-Ziel bzw. ändert die Verknüpfung.
    func link(_ nodeID: UUID, to url: URL, autoScan: Bool) async {
        do {
            let bookmarkID = try bookmarks.register(url)
            let isDirectory = bookmarks.records[bookmarkID]?.isDirectory ?? false
            try graph.setLink(nodeID, to: FinderLink(bookmarkID: bookmarkID, target: isDirectory ? .folder : .file))
            try graph.update(nodeID) { node in
                node.autoSyncEnabled = isDirectory && autoScan
                // Die Haupt-Bubble trägt den Namen des verknüpften Uni-Ordners (z. B. „Köln Studium“).
                if node.kind == .documents && isDirectory { node.title = url.lastPathComponent }
            }
            scheduleSave(.graph, .bookmarks)
            if isDirectory && autoScan { await synchronize(nodeID: nodeID) }
            restartWatchers()
        } catch {
            report(error, title: "Verknüpfung fehlgeschlagen")
        }
    }

    /// Hebt die Finder-Verknüpfung auf – die Bubble bleibt als virtuelle Bubble erhalten.
    func unlink(_ nodeID: UUID) {
        do {
            try graph.setLink(nodeID, to: nil)
            try graph.update(nodeID) { $0.autoSyncEnabled = false }
            pruneUnusedBookmarks()
            scheduleSave(.graph, .bookmarks)
            restartWatchers()
        } catch {
            report(error, title: "Verknüpfung konnte nicht entfernt werden")
        }
    }

    /// „Uni-Ordner trennen“: Verknüpfung lösen, automatisch erzeugte Bubbles entfernen, ihre IDs merken.
    /// Index-, Lernstand- und Plan-Dateien bleiben liegen. Wird derselbe Ordner wieder verknüpft,
    /// gehören sie wieder zu denselben Bubbles. Dateien im Finder bleiben unverändert.
    func detachFolder(_ nodeID: UUID) {
        // Pfade vor dem Trennen holen: danach werden ungenutzte Bookmarks entfernt.
        let rootPaths = Dictionary(uniqueKeysWithValues: graph.detachableBookmarks(nodeID).compactMap { id in
            bookmarks.displayPath(for: id).map { (id, $0) }
        })
        guard let result = graph.detachFolder(nodeID) else { return }
        for (bookmarkID, ids) in result.remembered {
            if let rootPath = rootPaths[bookmarkID] { detached.remember(ids, rootPath: rootPath) }
        }
        if graph[currentNodeID] == nil { currentNodeID = nodeID }
        history.removeAll { graph[$0] == nil }
        for id in result.removed {
            pendingAnalysis[id] = nil
            // Nur Cache und Warteschlange leeren; `study.forget`/`planner.forget` würden die Dateien löschen.
            analysis.forget(id)
        }
        pruneUnusedBookmarks()
        scheduleSave(.graph, .bookmarks, .detached)
        restartWatchers()
        let rememberedCount = result.remembered.values.reduce(0) { $0 + $1.count }
        ErrorReporter.shared.log("INFO", "Uni-Ordner getrennt: \(result.removed.count) Bubbles entfernt, \(rememberedCount) IDs gemerkt")
    }

    /// Legt ein Bookmark für einen gewählten Ordner/eine Datei an (Übertragungsdatei-Import).
    func registerBookmark(_ url: URL) throws -> UUID {
        let id = try bookmarks.register(url)
        scheduleSave(.bookmarks)
        return id
    }

    /// Ersetzt Graph und Einstellungen durch den Inhalt einer Übertragungsdatei.
    /// Die Datei-Stände (Index, Lernstand, Planung) liegen je Modul-ID und passen weiter.
    func replaceStructure(with newGraph: BubbleGraph, settings newSettings: AppSettings) {
        graph = newGraph
        settings = newSettings
        currentNodeID = graph.rootID
        history.removeAll()
        pendingAnalysis = [:]
        pruneUnusedBookmarks()
        scheduleSave(.graph, .bookmarks, .settings)
        restartWatchers()
    }

    /// „App komplett zurücksetzen“: löscht alles in `~/Library/Application Support/UniSheets`
    /// und startet die App neu. Dateien in den Uni-Ordnern bleiben unverändert.
    func resetApp() {
        isResetting = true
        saveTask?.cancel()
        pendingSaves.removeAll()
        for entry in watchers.values {
            entry.task.cancel()
            entry.watcher.stop()
        }
        watchers.removeAll()
        for task in rescanTasks.values { task.cancel() }
        rescanTasks.removeAll()
        // Vor dem Löschen: Der Merker für „zugeklappt wach“ liegt im Datenordner.
        scheduler?.stop()
        analysis.stopAll()
        flashcards.reset()
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(at: paths.base, includingPropertiesForKeys: nil) {
            for item in items { try? fm.removeItem(at: item) }
        }
        // Neustart: kleines Shell-Skript wartet, bis diese Instanz beendet ist, leert den Datenordner
        // noch einmal (falls beim Beenden doch etwas geschrieben wurde) und öffnet die App wieder.
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c",
                              "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; " +
                              "[ -d \"$2\" ] && /usr/bin/find \"$2\" -mindepth 1 -delete; /usr/bin/open \"$0\"",
                              Bundle.main.bundlePath,
                              String(ProcessInfo.processInfo.processIdentifier),
                              paths.base.path(percentEncoded: false)]
        try? relaunch.run()
        NSApplication.shared.terminate(nil)
    }

    /// Lernkarten-Bubble auf dem Start-Canvas ein- oder ausschalten (Rechtsklick auf die freie Fläche).
    func setFlashcardsEnabled(_ enabled: Bool) {
        if !enabled, let node = graph.systemNode(.flashcards), currentNodeID == node.id { goHome() }
        graph.setFlashcardsEnabled(enabled)
        scheduleSave(.graph)
    }

    func rename(_ nodeID: UUID, to title: String) {
        do {
            try graph.rename(nodeID, to: title)
            // Manuell umbenannte Bubbles werden vom Auto-Scan nicht mehr überschrieben.
            try graph.update(nodeID) { $0.isAutoGenerated = false }
            scheduleSave(.graph)
        } catch {
            report(error, title: "Umbenennen fehlgeschlagen")
        }
    }

    func setKind(_ nodeID: UUID, to kind: BubbleKind) {
        guard let node = graph[nodeID], !node.kind.isSystem, !kind.isSystem else { return }
        try? graph.update(nodeID) { $0.kind = kind }
        scheduleSave(.graph)
    }

    /// Blendet eine Bubble auf dem Start-Canvas ein oder aus (Rechtsklick „Auf Start-Canvas zeigen“).
    func setShownOnCanvas(_ nodeID: UUID, _ shown: Bool) {
        guard let node = graph[nodeID], !node.kind.isSystem else { return }
        try? graph.update(nodeID) { $0.showsOnCanvas = shown }
        scheduleSave(.graph)
    }

    /// Ob die Bubble aktuell auf dem Start-Canvas erscheint (inkl. Standard für Ordner direkt im Uni-Ordner).
    func isShownOnCanvas(_ nodeID: UUID) -> Bool {
        guard let node = graph[nodeID], let documents = graph.systemNode(.documents) else { return false }
        return CanvasScene.isShown(node, isDirectChildOfMain: node.parentID == documents.id)
    }

    /// `true`, wenn die Bubble unterhalb der Haupt-Bubble („Unterlagen“/Uni-Ordner) liegt.
    func isInsideDocuments(_ nodeID: UUID) -> Bool {
        guard let documents = graph.systemNode(.documents) else { return false }
        return graph.isAncestor(documents.id, of: nodeID)
    }

    /// Setzt alle auf dem Start-Canvas abgelegten Positionen auf das automatische Layout zurück.
    func resetCanvasLayout() {
        for node in graph.allNodes where node.canvasPosition != nil {
            try? graph.update(node.id) { $0.canvasPosition = nil }
        }
        settings.canvasLooseFilesOffset = nil
        scheduleSave(.graph)
    }

    func setCanvasPosition(_ nodeID: UUID, to point: CanvasPoint?) {
        try? graph.update(nodeID) { $0.canvasPosition = point }
        scheduleSave(.graph)
    }

    /// „Aus Uni-Sheets entfernen“: blendet die Bubble samt Unterbaum aus (wiederholbar per Rechtsklick auf freie
    /// Fläche). Analysen, Notizen und Dateien bleiben erhalten.
    func hide(_ nodeID: UUID) {
        guard let node = graph[nodeID], !node.kind.isSystem else { return }
        if path(contains: nodeID) { currentNodeID = node.parentID ?? graph.rootID }
        graph.setHidden(nodeID, true)
        scheduleSave(.graph)
    }

    func showOnly(_ nodeID: UUID) {
        graph.showOnly(nodeID)
        scheduleSave(.graph)
    }

    func restore(_ nodeID: UUID) {
        graph.setHidden(nodeID, false)
        scheduleSave(.graph)
    }

    /// Schaltet den Auto-Scan einer Bubble ein (nötig, damit neue Unterordner als Bubbles erscheinen).
    func enableAutoSync(_ nodeID: UUID) {
        try? graph.update(nodeID) { $0.autoSyncEnabled = true }
        scheduleSave(.graph)
    }

    func setSortMode(_ nodeID: UUID, _ mode: ChildSortMode) {
        try? graph.update(nodeID) { $0.sortMode = mode }
        scheduleSave(.graph)
    }

    /// `id` vor/hinter `targetID` setzen (schaltet die Ebene auf „manuell“).
    func reorder(_ id: UUID, relativeTo targetID: UUID, after: Bool) {
        graph.reorder(id, relativeTo: targetID, after: after)
        scheduleSave(.graph)
    }

    /// In einen Ordner/ein Semester ziehen (nur im Uni-Sheets-Graphen; der Sync erkennt die Bubble graph-weit wieder).
    @discardableResult
    func moveBubble(_ id: UUID, into targetID: UUID) -> Bool {
        guard graph.canDropInto(id, target: targetID), (try? graph.move(id, to: targetID)) != nil else { return false }
        scheduleSave(.graph)
        return true
    }

    /// `nil` = automatisch, leer = kein Tag, sonst eigener Text.
    func setTag(_ nodeID: UUID, _ tag: String?) {
        try? graph.update(nodeID) { $0.tag = tag?.trimmingCharacters(in: .whitespacesAndNewlines) }
        scheduleSave(.graph)
    }

    /// Entfernt die Bubble endgültig aus der App. Dateien im Finder werden niemals gelöscht.
    func remove(_ nodeID: UUID) {
        guard let node = graph[nodeID] else { return }
        let removedModules = ([node] + graph.descendants(of: nodeID)).filter { $0.kind == .module }.map(\.id)
        do {
            if path(contains: nodeID) { currentNodeID = node.parentID ?? graph.rootID }
            try graph.remove(nodeID)
            history.removeAll { graph[$0] == nil }
            for id in removedModules {
                pendingAnalysis[id] = nil
                analysis.forget(id)
                study.forget(id)
                annotations.forget(id)
                planner.forget(id)
            }
            pruneUnusedBookmarks()
            scheduleSave(.graph, .bookmarks)
            restartWatchers()
            Task { for id in removedModules { try? await indexStore.delete(moduleNodeID: id) } }
            let chatStore = ModuleChatStore(base: paths.base)
            for id in removedModules { chatStore.removeAll(for: id) }
        } catch {
            report(error, title: "Entfernen fehlgeschlagen")
        }
    }

    private func path(contains id: UUID) -> Bool {
        graph.path(to: currentNodeID).contains { $0.id == id }
    }

    // MARK: Finder-Zugriff

    /// Löst die Finder-URL einer Bubble auf (oder `nil` bei virtuellen Bubbles).
    func resolveURL(for nodeID: UUID) -> URL? {
        guard let link = graph[nodeID]?.link else { return nil }
        do {
            let root = try bookmarks.resolve(link.bookmarkID)
            scheduleSave(.bookmarks)
            return link.resolve(against: root)
        } catch {
            try? graph.update(nodeID) { $0.isMissing = true }
            scheduleSave(.graph)
            return nil
        }
    }

    func revealInFinder(_ nodeID: UUID) {
        guard let url = resolveURL(for: nodeID) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func displayPath(for nodeID: UUID) -> String? {
        guard let link = graph[nodeID]?.link, let root = bookmarks.displayPath(for: link.bookmarkID) else { return nil }
        return link.relativePath.isEmpty ? root : "\(root)/\(link.relativePath)"
    }

    // MARK: Auto-Scan & Live-Sync

    /// Scannt den verknüpften Ordner einer Bubble und gleicht die Unter-Bubbles ab.
    func synchronize(nodeID: UUID) async {
        guard let node = graph[nodeID], let link = node.link, link.target == .folder,
              !scanningNodeIDs.contains(nodeID) else { return }
        guard let url = resolveURL(for: nodeID) else {
            alert = UserAlert(title: "Ordner nicht gefunden",
                              message: "„\(node.title)“ ist nicht mehr erreichbar. Verknüpfung über Rechtsklick ändern.")
            return
        }
        scanningNodeIDs.insert(nodeID)
        defer { scanningNodeIDs.remove(nodeID) }
        let access = SecurityScopedAccess(url)
        do {
            let scan = try await Task.detached(priority: .utility) {
                try FolderScanner().scan(root: access.url)
            }.value
            let rootPath = bookmarks.displayPath(for: link.bookmarkID)
            let reuse = rootPath.map { detached.ids(for: $0) } ?? [:]
            let report = GraphSynchronizer.merge(scan: scan, into: nodeID, bookmarkID: link.bookmarkID,
                                                 basePath: link.relativePath, graph: &graph, reuse: reuse,
                                                 hideExtensions: settings.hideFileExtensions)
            if let rootPath, !reuse.isEmpty,
               detached.dropReused(rootPath: rootPath, isInGraph: { graph[$0] != nil }) {
                scheduleSave(.detached)
            }
            // Wegen versteckter Einträge entfernte Bubbles: Analysen und Lernstand bleiben als Dateien liegen
            // (wie beim Trennen), nur Warteschlange und Cache werden geleert.
            if !report.removed.isEmpty {
                for id in report.removed {
                    pendingAnalysis[id] = nil
                    analysis.forget(id)
                }
                if graph[currentNodeID] == nil { currentNodeID = nodeID }
                history.removeAll { graph[$0] == nil }
            }
            for (moduleID, mode) in report.modules { pendingAnalysis[moduleID] = mode }
            analysis.drainPending()
            if !report.isEmpty || !report.modules.isEmpty { scheduleSave(.graph) }
            logger.info("Sync \(node.title, privacy: .private): +\(report.added.count) ~\(report.updated.count) -\(report.missing.count) x\(report.removed.count)")
        } catch {
            self.report(error, title: "Ordner konnte nicht gelesen werden")
        }
    }

    func markAnalyzed(moduleID: UUID) {
        pendingAnalysis[moduleID] = nil
    }

    /// Startet FSEvents-Watcher für alle Auto-Sync-Wurzeln neu.
    func restartWatchers() {
        for entry in watchers.values {
            entry.task.cancel()
            entry.watcher.stop()
        }
        watchers.removeAll()
        guard settings.liveSyncEnabled else { return }

        let roots = graph.nodesWithAutoSync()
        let bookmarkIDs = Set(roots.compactMap { $0.link?.bookmarkID })
        for bookmarkID in bookmarkIDs {
            guard let url = try? bookmarks.resolve(bookmarkID) else { continue }
            let access = SecurityScopedAccess(url)
            let watcher = FileWatcher(urls: [url])
            let task = Task { [weak self] in
                for await batch in watcher.events {
                    guard let self else { return }
                    self.handleFileEvents(batch, bookmarkID: bookmarkID)
                }
            }
            watcher.start()
            watchers[bookmarkID] = (watcher, task, access)
        }
    }

    private func handleFileEvents(_ batch: [FileChangeEvent], bookmarkID: UUID) {
        let relevant = batch.contains { $0.isDirectory || DocumentFileType.from(url: $0.url) != nil }
        guard relevant else { return }
        // Module markieren, in deren Ordner sich etwas geändert hat (inkrementelle Analyse in Phase 2).
        if let rootPath = bookmarks.displayPath(for: bookmarkID) {
            let modules = graph.nodes(linkedTo: bookmarkID).filter { $0.kind == .module }
            for event in batch {
                let path = event.url.path(percentEncoded: false)
                for module in modules {
                    guard let rel = module.link?.relativePath else { continue }
                    let modulePath = rel.isEmpty ? rootPath : "\(rootPath)/\(rel)"
                    if path.hasPrefix(modulePath + "/") || path == modulePath {
                        // Der Modus ist nur ein Hinweis – die Analyse bestimmt ihn selbst (FolderClassifier).
                        pendingAnalysis[module.id] = pendingAnalysis[module.id] ?? .unstructured
                    }
                }
            }
            analysis.drainPending()
        }
        // Strukturänderungen (neue Ordner/Dateien) → betroffene Wurzeln gebündelt neu scannen.
        rescanTasks[bookmarkID]?.cancel()
        rescanTasks[bookmarkID] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled else { return }
            for root in self.graph.nodesWithAutoSync() where root.link?.bookmarkID == bookmarkID {
                await self.synchronize(nodeID: root.id)
            }
            self.rescanTasks[bookmarkID] = nil
        }
    }

    private func pruneUnusedBookmarks() {
        let used = Set(graph.allNodes.compactMap { $0.link?.bookmarkID })
        for id in bookmarks.records.keys where !used.contains(id) {
            bookmarks.remove(id)
        }
    }

    // MARK: Hilfsfunktionen

    static func suggestedKind(for url: URL, isDirectory: Bool, parentKind: BubbleKind?) -> BubbleKind {
        guard isDirectory else { return .file }
        let name = url.lastPathComponent
        if FolderClassifier.isSemester(name) { return .semester }
        if parentKind == .semester { return .module }
        return .folder
    }

    func report(_ error: Error, title: String) {
        logger.error("\(title, privacy: .public): \(error.localizedDescription, privacy: .public)")
        ErrorReporter.shared.log("ERROR", "\(title): \(error.localizedDescription)")
        alert = UserAlert(title: title, message: error.localizedDescription,
                          reportable: settings.askToReportErrors ? error.localizedDescription : nil)
    }

    /// Bietet nach dem Hinweisfenster (nur auf Nachfrage) einen anonymen Fehlerbericht an.
    func offerErrorReport(for alert: UserAlert) {
        guard settings.askToReportErrors, let detail = alert.reportable else { return }
        // Namen, die nicht in den Bericht gehören: Benutzername, Modul-/Ordnernamen.
        let secrets = [NSUserName(), NSFullUserName()] + graph.allNodes.map(\.title).filter { $0.count >= 4 }
        ErrorReporter.shared.offerReport(title: alert.title, message: detail, secrets: secrets)
    }

    // MARK: Speichern (gebündelt)

    private func scheduleSave(_ targets: SaveTarget...) {
        guard !isResetting else { return }
        pendingSaves.formUnion(targets)
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, !Task.isCancelled else { return }
            await self.performPendingSaves()
        }
    }

    private func performPendingSaves() async {
        guard !isResetting else { pendingSaves.removeAll(); return }
        let targets = pendingSaves
        pendingSaves.removeAll()
        do {
            if targets.contains(.graph) { try await files.save(graph, to: paths.graphFile) }
            if targets.contains(.bookmarks) { try await files.save(bookmarks, to: paths.bookmarksFile) }
            if targets.contains(.settings) { try await files.save(settings, to: paths.settingsFile) }
            if targets.contains(.detached) { try await files.save(detached, to: paths.detachedFile) }
        } catch {
            pendingSaves.formUnion(targets)
            report(error, title: "Speichern fehlgeschlagen")
        }
    }
}

extension BubbleGraph {
    var allNodes: [BubbleNode] { [root] + descendants(of: rootID) }

    func nodesWithAutoSync() -> [BubbleNode] {
        allNodes.filter { $0.autoSyncEnabled && $0.link?.target == .folder }
    }
}
