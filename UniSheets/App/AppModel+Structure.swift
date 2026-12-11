import AppKit
import Foundation

/// Ergebnis von „Struktur anlegen“.
struct StructureResult: Sendable {
    var created = 0
    var existing = 0
    var skipped = 0
    var firstID: UUID?
}

/// Struktur von null: Ordner auf der Festplatte + Bubbles anlegen, Dateien einspielen. Spiegel der Windows-Funktionen
/// `createStructure`/`createFolder`/`importFiles` (windows/src/main/app-service.ts).
extension AppModel {
    /// Bubble, deren Finder-Verknüpfung auf `bookmarkID` + `relativePath` zeigt.
    private func nodeByLink(bookmarkID: UUID, relativePath: String) -> BubbleNode? {
        let want = relativePath.lowercased()
        return graph.allNodes.first { $0.link?.bookmarkID == bookmarkID && ($0.link?.relativePath ?? "").lowercased() == want }
    }

    /// Entwurf (eingerückte Liste) in echte Ordner + Bubbles verwandeln. Vorhandene Ordner bleiben unberührt.
    @discardableResult
    func createStructure(under parentID: UUID, text: String) async -> StructureResult? {
        guard let parent = graph[parentID], let link = parent.link, link.target == .folder,
              let url = resolveURL(for: parentID) else {
            alert = UserAlert(title: "Kein Ordner verknüpft",
                              message: "Neue Ordner lassen sich nur in einer Bubble anlegen, die mit einem Ordner verknüpft ist (Rechtsklick › „Mit Finder-Ordner verknüpfen …“).")
            return nil
        }
        let plan = StructurePlan.parse(text)
        var result = StructureResult(skipped: plan.skipped)
        let access = SecurityScopedAccess(url)
        let fm = FileManager.default
        for n in plan.nodes {
            var target = access.url
            for part in n.path { target.appendPathComponent(part, isDirectory: true) }
            if fm.fileExists(atPath: target.path) { result.existing += 1; continue }
            do {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                result.created += 1
            } catch {
                report(error, title: "Ordner „\(n.name)“ konnte nicht angelegt werden")
            }
        }
        if !parent.autoSyncEnabled { try? graph.update(parentID) { $0.autoSyncEnabled = true } }
        await synchronize(nodeID: parentID)

        // Ausdrücklich gewählte Arten setzen und die Reihenfolge des Entwurfs übernehmen.
        let base = link.relativePath
        func id(of path: [String]) -> UUID? {
            let rel = ([base].filter { !$0.isEmpty } + path).joined(separator: "/")
            return nodeByLink(bookmarkID: link.bookmarkID, relativePath: rel)?.id
        }
        for n in plan.nodes {
            guard let nid = id(of: n.path), let cur = graph[nid], let want = n.explicit else { continue }
            let target: BubbleKind = want == .module ? .module : want == .semester ? .semester : .folder
            if cur.kind != target, [.folder, .semester, .module].contains(cur.kind) {
                setKind(nid, to: target)
                if target == .module { analysis.enqueue(nid) }
            }
        }
        var groups: [String: [UUID]] = [:]
        for n in plan.nodes {
            if let nid = id(of: n.path) { groups[n.path.dropLast().joined(separator: "/"), default: []].append(nid) }
        }
        for (key, ids) in groups where ids.count >= 2 {
            _ = key
            for i in 1..<ids.count { reorder(ids[i], relativeTo: ids[i - 1], after: true) }
        }
        restartWatchers()
        result.firstID = plan.nodes.first.flatMap { id(of: $0.path) }
        return result
    }

    /// Einen einzelnen Ordner in der Bubble `parentID` anlegen.
    @discardableResult
    func createFolder(under parentID: UUID, name: String, kind: PlanKind) async -> UUID? {
        let clean = StructurePlan.sanitizeFolderName(name)
        guard !clean.isEmpty else { return nil }
        let marker = kind == .folder ? "" : kind == .module ? " (Modul)" : " (Semester)"
        return await createStructure(under: parentID, text: clean + marker)?.firstID
    }

    /// Dateien in den Ordner einer Bubble kopieren (Originale bleiben, nichts wird überschrieben).
    /// Ohne `urls` öffnet sich die Dateiauswahl. Gibt die Anzahl kopierter Dateien zurück.
    @discardableResult
    func importFiles(into nodeID: UUID, urls: [URL]? = nil) async -> Int {
        guard let node = graph[nodeID], node.link?.target == .folder, let dest = resolveURL(for: nodeID) else {
            alert = UserAlert(title: "Kein Ordner verknüpft",
                              message: "Dateien lassen sich nur in eine Bubble einspielen, die mit einem Ordner verknüpft ist.")
            return 0
        }
        var files = urls ?? []
        if urls == nil {
            let panel = NSOpenPanel()
            panel.title = "Dateien in „\(node.title)“ einspielen"
            panel.message = "Die gewählten Dateien werden kopiert, die Originale bleiben liegen."
            panel.prompt = "Einspielen"
            panel.allowsMultipleSelection = true
            panel.canChooseDirectories = false
            guard panel.runModal() == .OK else { return 0 }
            files = panel.urls
        }
        let access = SecurityScopedAccess(dest)
        let fm = FileManager.default
        var copied = 0
        for f in files {
            let name = StructurePlan.uniqueName(StructurePlan.sanitizeFolderName(f.lastPathComponent).nonEmpty ?? f.lastPathComponent) {
                fm.fileExists(atPath: access.url.appendingPathComponent($0).path)
            }
            do {
                try fm.copyItem(at: f, to: access.url.appendingPathComponent(name))
                copied += 1
            } catch {
                report(error, title: "„\(f.lastPathComponent)“ konnte nicht kopiert werden")
            }
        }
        if copied > 0 {
            await synchronize(nodeID: nodeID)
            if node.kind == .module { analysis.enqueue(nodeID) }
        }
        return copied
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
