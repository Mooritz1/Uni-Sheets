import AppKit
import Foundation
import UniformTypeIdentifiers

/// Export und Import der Übertragungsdatei (`.unisheets`) für den Wechsel macOS ⇄ Windows.
/// Format: `TransferFile`, Spezifikation in docs/transfer-format.md.
extension AppModel {
    static let transferType = UTType(filenameExtension: TransferFile.fileExtension) ?? .data

    /// „Aufbau exportieren“: speichert Struktur, Lernstand, Planung, Termine und Einstellungen in einer kompakten Datei.
    func exportTransfer() async {
        await flush()
        var indexes: [UUID: ModuleIndex] = [:]
        var progress: [UUID: StudyProgress] = [:]
        var plans: [UUID: ModulePlan] = [:]
        for node in graph.allNodes where node.kind == .module {
            if let index = await analysis.loadIndex(for: node.id) { indexes[node.id] = index }
            await study.load(node.id)
            progress[node.id] = study.progress(for: node.id)
            await planner.load(node.id)
            plans[node.id] = planner.plan(for: node.id)
        }
        var rootNames: [UUID: String] = [:]
        for node in graph.allNodes {
            if let link = node.link, rootNames[link.bookmarkID] == nil, let path = bookmarks.displayPath(for: link.bookmarkID) {
                rootNames[link.bookmarkID] = URL(fileURLWithPath: path).lastPathComponent
            }
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        var file = TransferFile.build(graph: graph, settings: settings, rootNames: rootNames, indexes: indexes,
                                      progress: progress, plans: plans, appVersion: version)
        file.flashcards = flashcards.transferable()
        let panel = NSSavePanel()
        panel.title = "Uni-Sheets-Übertragungsdatei speichern"
        panel.nameFieldStringValue = "Uni-Sheets.\(TransferFile.fileExtension)"
        panel.allowedContentTypes = [Self.transferType]
        panel.message = "Enthält Aufbau, Lernstand, Planung und Einstellungen, aber keine Pfade und keine Dateiinhalte. Die Datei nennt deine Modulnamen: nur selbst weitergeben."
        guard await Self.run(panel) == .OK, let url = panel.url else { return }
        do {
            try file.encoded().write(to: url, options: .atomic)
            ErrorReporter.shared.log("INFO", "Übertragungsdatei exportiert: \(file.nodes.count) Bubbles, \(file.modules.count) Module")
        } catch {
            report(error, title: "Export fehlgeschlagen")
        }
    }

    /// „Aufbau importieren“: liest eine `.unisheets`-Datei (macOS oder Windows) und übernimmt den Aufbau.
    func importTransfer() async {
        let open = NSOpenPanel()
        open.title = "Uni-Sheets-Übertragungsdatei öffnen"
        open.allowedContentTypes = [Self.transferType, .data]
        open.allowsMultipleSelection = false
        guard await Self.run(open) == .OK, let fileURL = open.url else { return }
        let file: TransferFile
        do { file = try TransferFile.decode(Data(contentsOf: fileURL)) } catch {
            alert = UserAlert(title: "Import nicht möglich", message: error.localizedDescription)
            return
        }
        let bubbles = file.nodes.filter { ![BubbleKind.root.rawValue, BubbleKind.timer.rawValue, BubbleKind.settings.rawValue, BubbleKind.documents.rawValue].contains($0.kind) }.count
        let confirm = NSAlert()
        confirm.messageText = "Übertragungsdatei importieren?"
        confirm.informativeText = "Aufbau mit \(bubbles) Bubbles aus der \(file.source.platform)-Version \(file.source.appVersion).\n\nDie aktuelle Bubble-Struktur sowie Lernstand und Planung der enthaltenen Module werden ersetzt. Vorher wird eine Sicherung im Datenordner (Backups) angelegt. Deine Dateien werden nicht verändert.\n\nAls Nächstes wählst du für jeden verknüpften Ordner den passenden Ordner auf diesem Mac (Abbrechen = ohne Verknüpfung importieren)."
        confirm.addButton(withTitle: "Importieren")
        confirm.addButton(withTitle: "Abbrechen")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }

        var bookmarkIDs: [String: UUID] = [:]
        for root in file.roots {
            let panel = NSOpenPanel()
            let isFile = root.target == "file"
            panel.message = isFile ? "Datei für „\(root.name)“ wählen" : "Ordner für „\(root.name)“ wählen"
            panel.prompt = "Verknüpfen"
            panel.canChooseDirectories = !isFile
            panel.canChooseFiles = isFile
            panel.allowsMultipleSelection = false
            guard await Self.run(panel) == .OK, let url = panel.url else { continue }
            do { bookmarkIDs[root.id] = try registerBookmark(url) } catch { report(error, title: "Verknüpfung fehlgeschlagen") }
        }

        await flush()
        backUpBeforeImport()

        guard let rootID = UUID(uuidString: file.rootID),
              let newGraph = BubbleGraph.imported(nodes: file.makeNodes(bookmarks: bookmarkIDs), rootID: rootID) else {
            alert = UserAlert(title: "Import nicht möglich", message: TransferFile.TransferError.incomplete.localizedDescription)
            return
        }
        replaceStructure(with: newGraph, settings: file.applying(to: settings))
        for (key, module) in file.modules {
            guard let id = UUID(uuidString: key) else { continue }
            if let progress = module.studyProgress(moduleID: id) { study.replace(progress) }
            if let plan = module.modulePlan(moduleID: id) { planner.replace(plan) }
            if let mode = module.mode.flatMap(ModuleMode.init(rawValue:)) { await analysis.setMode(mode, for: id) }
            if let exam = module.examDate { await analysis.setExamDate(exam, for: id) }
        }
        if let cards = file.flashcards { flashcards.replace(cards) }
        ErrorReporter.shared.log("INFO", "Übertragungsdatei importiert: \(file.nodes.count) Bubbles, \(file.modules.count) Module")
        await flush()
        for node in graph.allNodes where node.autoSyncEnabled && node.link?.target == .folder {
            await synchronize(nodeID: node.id)
        }
        analysis.enqueueAllModules()
    }

    /// Kopiert Graph, Einstellungen, Lernstand, Planung und Indizes nach `Backups/vor-import-<Zeit>`.
    private func backUpBeforeImport() {
        let fm = FileManager.default
        let stamp = ISO8601DateFormatter().string(from: .now).replacingOccurrences(of: ":", with: "-")
        let target = paths.base.appending(path: "Backups/vor-import-\(stamp)", directoryHint: .isDirectory)
        try? fm.createDirectory(at: target, withIntermediateDirectories: true)
        for url in [paths.graphFile, paths.settingsFile, paths.flashcardsFile, paths.detachedFile, paths.plansDirectory, paths.progressDirectory, paths.indexesDirectory]
        where fm.fileExists(atPath: url.path(percentEncoded: false)) {
            try? fm.copyItem(at: url, to: target.appending(path: url.lastPathComponent))
        }
    }

    private static func run(_ panel: NSSavePanel) async -> NSApplication.ModalResponse {
        await withCheckedContinuation { continuation in
            panel.begin { continuation.resume(returning: $0) }
        }
    }
}
