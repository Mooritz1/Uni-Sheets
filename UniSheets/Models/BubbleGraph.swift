import Foundation

enum BubbleGraphError: Error, Equatable, LocalizedError {
    case nodeNotFound(UUID)
    case systemNodeImmutable
    case cycle

    var errorDescription: String? {
        switch self {
        case .nodeNotFound: "Die Bubble existiert nicht mehr."
        case .systemNodeImmutable: "System-Bubbles können nicht gelöscht oder verschoben werden."
        case .cycle: "Eine Bubble kann nicht in sich selbst verschoben werden."
        }
    }
}

/// Der vollständige virtuelle Graph. Wertetyp – Änderungen laufen über `AppModel`.
struct BubbleGraph: Codable, Sendable, Equatable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    private(set) var nodes: [UUID: BubbleNode]
    let rootID: UUID

    // MARK: Initialisierung

    /// Standard-Graph beim ersten Start: Wurzel mit den drei System-Bubbles.
    static func makeDefault() -> BubbleGraph {
        let root = BubbleNode(title: "Uni-Sheets", kind: .root)
        var graph = BubbleGraph(schemaVersion: currentSchemaVersion, nodes: [root.id: root], rootID: root.id)
        graph.insert(BubbleNode(title: "Timer Optionen", kind: .timer), under: root.id)
        graph.insert(BubbleNode(title: "Unterlagen", kind: .documents), under: root.id)
        graph.insert(BubbleNode(title: "App-Einstellungen", kind: .settings), under: root.id)
        return graph
    }

    /// Graph aus importierten Knoten (Übertragungsdatei). `nil`, wenn die Wurzel fehlt.
    static func imported(nodes: [BubbleNode], rootID: UUID) -> BubbleGraph? {
        guard nodes.contains(where: { $0.id == rootID }) else { return nil }
        var graph = BubbleGraph(schemaVersion: currentSchemaVersion,
                                nodes: Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
                                rootID: rootID)
        graph.repair()
        return graph
    }

    private init(schemaVersion: Int, nodes: [UUID: BubbleNode], rootID: UUID) {
        self.schemaVersion = schemaVersion
        self.nodes = nodes
        self.rootID = rootID
    }

    // MARK: Lesen

    var root: BubbleNode { nodes[rootID]! }

    subscript(id: UUID) -> BubbleNode? { nodes[id] }

    func systemNode(_ kind: BubbleKind) -> BubbleNode? {
        root.childIDs.lazy.compactMap { nodes[$0] }.first { $0.kind == kind }
    }

    /// Lernkarten-Bubble ein- oder ausschalten (optionale Systembubble unter der Wurzel).
    mutating func setFlashcardsEnabled(_ enabled: Bool) {
        let existing = systemNode(.flashcards)
        if enabled, existing == nil {
            insert(BubbleNode(title: "Lernkarten", kind: .flashcards), under: rootID)
        } else if !enabled, let node = existing {
            nodes[rootID]?.childIDs.removeAll { $0 == node.id }
            nodes[node.id] = nil
        }
    }

    /// Kinder in gespeicherter Reihenfolge.
    func children(of id: UUID) -> [BubbleNode] {
        nodes[id]?.childIDs.compactMap { nodes[$0] } ?? []
    }

    /// Kinder alphabetisch „natürlich“ sortiert (1., 2., … 10. Semester; VL2 vor VL10).
    func sortedChildren(of id: UUID) -> [BubbleNode] {
        children(of: id).sorted {
            $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    /// Pfad von der Wurzel bis inklusive `id` – Grundlage der Breadcrumbs.
    func path(to id: UUID) -> [BubbleNode] {
        var result: [BubbleNode] = []
        var cursor: UUID? = id
        var guardCount = 0
        while let current = cursor, let node = nodes[current], guardCount <= nodes.count {
            result.append(node)
            cursor = node.parentID
            guardCount += 1
        }
        return result.reversed()
    }

    func descendants(of id: UUID) -> [BubbleNode] {
        var result: [BubbleNode] = []
        var stack = nodes[id]?.childIDs ?? []
        while let next = stack.popLast() {
            guard let node = nodes[next] else { continue }
            result.append(node)
            stack.append(contentsOf: node.childIDs)
        }
        return result
    }

    func isAncestor(_ candidate: UUID, of id: UUID) -> Bool {
        path(to: id).dropLast().contains { $0.id == candidate }
    }

    /// Alle Bubbles, die über eine bestimmte Bookmark-ID verknüpft sind.
    func nodes(linkedTo bookmarkID: UUID) -> [BubbleNode] {
        nodes.values.filter { $0.link?.bookmarkID == bookmarkID }
    }

    // MARK: Schreiben

    @discardableResult
    mutating func insert(_ node: BubbleNode, under parentID: UUID, at index: Int? = nil) -> UUID {
        var node = node
        node.parentID = parentID
        nodes[node.id] = node
        if var parent = nodes[parentID] {
            if let index, index >= 0, index <= parent.childIDs.count {
                parent.childIDs.insert(node.id, at: index)
            } else {
                parent.childIDs.append(node.id)
            }
            nodes[parentID] = parent
        }
        return node.id
    }

    mutating func update(_ id: UUID, _ mutate: (inout BubbleNode) -> Void) throws {
        guard var node = nodes[id] else { throw BubbleGraphError.nodeNotFound(id) }
        let originalParent = node.parentID, originalChildren = node.childIDs
        mutate(&node)
        // Strukturfelder werden ausschließlich über insert/move/remove geändert.
        node.parentID = originalParent
        node.childIDs = originalChildren
        nodes[id] = node
    }

    mutating func rename(_ id: UUID, to title: String) throws {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try update(id) { $0.title = trimmed }
    }

    mutating func setLink(_ id: UUID, to link: FinderLink?) throws {
        try update(id) {
            $0.link = link
            $0.isMissing = false
        }
    }

    mutating func move(_ id: UUID, to newParentID: UUID, at index: Int? = nil) throws {
        guard let node = nodes[id] else { throw BubbleGraphError.nodeNotFound(id) }
        guard nodes[newParentID] != nil else { throw BubbleGraphError.nodeNotFound(newParentID) }
        guard !node.kind.isSystem else { throw BubbleGraphError.systemNodeImmutable }
        guard id != newParentID, !isAncestor(id, of: newParentID) else { throw BubbleGraphError.cycle }
        if let oldParent = node.parentID {
            nodes[oldParent]?.childIDs.removeAll { $0 == id }
        }
        insert(node, under: newParentID, at: index)
    }

    /// Entfernt eine Bubble samt Unterbaum aus dem Graphen. Finder-Dateien bleiben unberührt.
    mutating func remove(_ id: UUID) throws {
        guard let node = nodes[id] else { throw BubbleGraphError.nodeNotFound(id) }
        guard !node.kind.isSystem else { throw BubbleGraphError.systemNodeImmutable }
        for descendant in descendants(of: id) { nodes[descendant.id] = nil }
        if let parent = node.parentID { nodes[parent]?.childIDs.removeAll { $0 == id } }
        nodes[id] = nil
    }

    /// Repariert inkonsistente Daten nach dem Laden (z. B. nach manueller Bearbeitung der JSON-Datei).
    mutating func repair() {
        for (id, node) in nodes {
            let validChildren = node.childIDs.filter { nodes[$0] != nil }
            if validChildren.count != node.childIDs.count { nodes[id]?.childIDs = validChildren }
        }
        // Verwaiste Knoten entfernen, bis der Graph stabil ist.
        var removedOrphan = true
        while removedOrphan {
            removedOrphan = false
            for (id, node) in nodes where id != rootID {
                if node.parentID.map({ nodes[$0] == nil }) ?? true {
                    nodes[id] = nil
                    removedOrphan = true
                }
            }
        }
        for kind in [BubbleKind.timer, .documents, .settings] where systemNode(kind) == nil {
            let title = switch kind {
            case .timer: "Timer Optionen"
            case .documents: "Unterlagen"
            default: "App-Einstellungen"
            }
            insert(BubbleNode(title: title, kind: kind), under: rootID)
        }
    }

    /// Macht einen einzeln unter „Unterlagen“ verknüpften Uni-Ordner zur Haupt-Bubble selbst
    /// (Feedback Moritz, 2026-12-05): „Unterlagen“ übernimmt Verknüpfung, Titel und Unter-Bubbles des
    /// Ordners, die Zwischenebene entfällt. IDs der Unter-Bubbles bleiben erhalten; ihre relativen Pfade
    /// gelten weiter, weil die Verknüpfung (Bookmark + leerer Pfad) identisch ist.
    /// - Returns: `true`, wenn umgestellt wurde.
    @discardableResult
    mutating func adoptSoleLinkedRootIntoDocuments() -> Bool {
        guard let documents = systemNode(.documents), documents.isVirtual,
              documents.childIDs.count == 1,
              let child = nodes[documents.childIDs[0]],
              let link = child.link, link.target == .folder, link.relativePath.isEmpty,
              child.kind == .folder || child.kind == .documents
        else { return false }
        let grandchildren = child.childIDs
        for id in grandchildren { try? move(id, to: documents.id) }
        nodes[documents.id]?.childIDs.removeAll { $0 == child.id }
        nodes[child.id] = nil
        nodes[documents.id]?.link = link
        nodes[documents.id]?.title = child.title
        nodes[documents.id]?.autoSyncEnabled = child.autoSyncEnabled
        nodes[documents.id]?.isMissing = child.isMissing
        return true
    }
}
