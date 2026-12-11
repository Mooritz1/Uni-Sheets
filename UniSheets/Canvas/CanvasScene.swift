import CoreGraphics
import Foundation

/// Schlüssel eines Elements auf dem Start-Canvas.
enum CanvasKey: Hashable, Sendable {
    case node(UUID)
    /// Sammel-Bubble „Dateien“ für lose Dateien direkt im Uni-Ordner.
    case looseFiles
}

/// Was auf dem Start-Canvas zu sehen ist – rein aus dem Graphen abgeleitet (testbar, ohne UI).
///
/// Regeln (Moritz, 2026-12-05):
/// - Die Haupt-Bubble ist „Unterlagen“ bzw. – sobald verknüpft – der Uni-Ordner selbst (z. B. „Köln Studium“).
/// - Darunter erscheinen die Ordner direkt im Uni-Ordner (z. B. Inhalt, Praxissemester) standardmäßig;
///   per Rechtsklick lassen sie sich ausblenden (`showsOnCanvas == false`) und tiefere Ordner manuell
///   dazuholen (`showsOnCanvas == true`). Keine Dateien. Ein tieferer Ordner hängt am nächsten sichtbaren Vorfahren.
/// - Lose Dateien direkt im Uni-Ordner bündelt eine Sammel-Bubble „Dateien“ (abschaltbar).
struct CanvasScene: Equatable, Sendable {
    enum Role: Equatable, Sendable {
        case timer, main, child, looseFiles, settings, flashcards
    }

    struct Item: Identifiable, Equatable, Sendable {
        var key: CanvasKey
        var title: String
        var role: Role
        var kind: BubbleKind?
        /// 0 = Haupt-Bubble, 1 = direkt darunter, …
        var depth: Int
        var parent: CanvasKey?
        /// Vom Nutzer abgelegte Position: ohne Eltern normalisiert (0…1) im Fenster,
        /// mit Eltern als Versatz in Punkten zur Eltern-Bubble (damit Kinder mitwandern).
        var savedPosition: CanvasPoint?
        var id: CanvasKey { key }

        var nodeID: UUID? {
            if case .node(let id) = key { id } else { nil }
        }

        var pillSize: PillSize {
            switch role {
            case .main: .large
            case .timer, .settings, .flashcards: .compact
            case .looseFiles, .child: depth <= 1 ? .regular : .compact
            }
        }
    }

    struct Edge: Hashable, Sendable {
        var from: CanvasKey
        var to: CanvasKey
    }

    var items: [Item] = []
    var edges: [Edge] = []
    var looseFileIDs: [UUID] = []
    var mainKey: CanvasKey?

    static func make(graph: BubbleGraph, showsLooseFiles: Bool, looseFilesPosition: CanvasPoint? = nil) -> CanvasScene {
        var scene = CanvasScene()
        if let timer = graph.systemNode(.timer) {
            scene.items.append(Item(key: .node(timer.id), title: timer.title, role: .timer, kind: .timer, depth: 0,
                                    savedPosition: timer.canvasPosition))
        }
        if let documents = graph.systemNode(.documents) {
            let mainKey = CanvasKey.node(documents.id)
            scene.mainKey = mainKey
            scene.items.append(Item(key: mainKey, title: documents.title, role: .main, kind: .documents, depth: 0,
                                    savedPosition: documents.canvasPosition))
            collectPinned(in: graph, under: documents.id, attachTo: mainKey, depth: 1, graphDepth: 1, into: &scene)

            let files = graph.sortedChildren(of: documents.id).filter { $0.kind == .file }
            scene.looseFileIDs = files.map(\.id)
            if showsLooseFiles && !files.isEmpty {
                scene.items.append(Item(key: .looseFiles, title: "Dateien", role: .looseFiles, kind: nil,
                                        depth: 1, parent: mainKey, savedPosition: looseFilesPosition))
                scene.edges.append(Edge(from: mainKey, to: .looseFiles))
            }
        }
        if let cards = graph.systemNode(.flashcards) {
            scene.items.append(Item(key: .node(cards.id), title: cards.title, role: .flashcards,
                                    kind: .flashcards, depth: 0, savedPosition: cards.canvasPosition))
        }
        if let settings = graph.systemNode(.settings) {
            scene.items.append(Item(key: .node(settings.id), title: settings.title, role: .settings,
                                    kind: .settings, depth: 0, savedPosition: settings.canvasPosition))
        }
        return scene
    }

    /// Ob eine Bubble auf dem Canvas erscheint. Ordner/Semester direkt im Uni-Ordner sind standardmäßig
    /// sichtbar (Feedback Moritz), alles Tiefere nur nach manueller Auswahl.
    static func isShown(_ node: BubbleNode, isDirectChildOfMain: Bool) -> Bool {
        guard node.kind != .file else { return false }
        return node.showsOnCanvas ?? (isDirectChildOfMain && (node.kind == .folder || node.kind == .semester))
    }

    private static func collectPinned(in graph: BubbleGraph, under parentID: UUID, attachTo anchor: CanvasKey,
                                      depth: Int, graphDepth: Int, into scene: inout CanvasScene) {
        for child in graph.sortedChildren(of: parentID) where child.kind != .file {
            if isShown(child, isDirectChildOfMain: graphDepth == 1) {
                let key = CanvasKey.node(child.id)
                scene.items.append(Item(key: key, title: child.title, role: .child, kind: child.kind,
                                        depth: depth, parent: anchor, savedPosition: child.canvasPosition))
                scene.edges.append(Edge(from: anchor, to: key))
                collectPinned(in: graph, under: child.id, attachTo: key, depth: depth + 1,
                              graphDepth: graphDepth + 1, into: &scene)
            } else {
                collectPinned(in: graph, under: child.id, attachTo: anchor, depth: depth,
                              graphDepth: graphDepth + 1, into: &scene)
            }
        }
    }
}

/// Ruhelagen (Anker) der Bubbles. Die Physik schiebt überlappende Bubbles danach sanft auseinander.
enum CanvasLayout {
    static let titleBand: CGFloat = 128
    /// Vertikale Mitte des App-Titels (der Timer sitzt oben links auf derselben Höhe).
    static let titleCenterY: CGFloat = 72
    static let margin: CGFloat = 20

    /// Physik-Ziele: Standard-Layout, überschrieben von abgelegten Positionen. Kinder werden relativ
    /// zu ihrer Eltern-Bubble verankert, damit sie beim Verschieben der Eltern mitwandern.
    static func targets(for scene: CanvasScene, in size: CGSize,
                        halfSizes: [CanvasKey: CGSize]) -> [BubblePhysics<CanvasKey>.Target] {
        let defaults = anchors(for: scene, in: size, halfSizes: halfSizes)
        var final: [CanvasKey: CGPoint] = [:]
        var targets: [BubblePhysics<CanvasKey>.Target] = []
        for item in scene.items {
            guard let fallback = defaults[item.key] else { continue }
            let half = halfSizes[item.key] ?? CGSize(width: 70, height: 20)
            if let parent = item.parent, let parentDefault = defaults[parent], let parentFinal = final[parent] {
                let offset = item.savedPosition.map { CGVector(dx: $0.x, dy: $0.y) } ?? (fallback - parentDefault)
                let anchor = parentFinal + offset
                final[item.key] = anchor
                targets.append(.init(key: item.key, anchor: anchor, halfSize: half, parent: parent, offset: offset))
            } else {
                let anchor = item.savedPosition.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) } ?? fallback
                final[item.key] = anchor
                targets.append(.init(key: item.key, anchor: anchor, halfSize: half))
            }
        }
        return targets
    }

    static func anchors(for scene: CanvasScene, in size: CGSize,
                        halfSizes: [CanvasKey: CGSize]) -> [CanvasKey: CGPoint] {
        guard size.width > 0, size.height > 0 else { return [:] }
        var result: [CanvasKey: CGPoint] = [:]
        let w = size.width, h = size.height
        let main = CGPoint(x: w * 0.5, y: titleBand + (h - titleBand) * 0.26)

        for item in scene.items {
            switch item.role {
            case .timer:
                // Oben links auf Höhe des Titels (Feedback Moritz).
                // Knapp unter der Breadcrumb-Leiste (≈ 50 pt), damit sich beide nicht überdecken.
                let half = halfSizes[item.key] ?? CGSize(width: 42, height: 42)
                result[item.key] = CGPoint(x: margin + 12 + half.width, y: max(titleCenterY, 52 + half.height))
            case .main: result[item.key] = main
            case .settings:
                let half = halfSizes[item.key] ?? CGSize(width: 80, height: 18)
                result[item.key] = CGPoint(x: margin + 8 + half.width, y: h - margin - 8 - half.height)
            case .flashcards:
                // Rechts neben „App-Einstellungen“ unten links.
                let half = halfSizes[item.key] ?? CGSize(width: 50, height: 18)
                result[item.key] = CGPoint(x: margin + 8 + 190 + half.width, y: h - margin - 8 - half.height)
            case .child, .looseFiles: break
            }
        }

        // Kinder je Eltern-Bubble gruppieren (Reihenfolge der Szene = natürliche Sortierung).
        var childrenOf: [CanvasKey: [CanvasScene.Item]] = [:]
        for item in scene.items where item.role == .child || item.role == .looseFiles {
            if let parent = item.parent { childrenOf[parent, default: []].append(item) }
        }
        let parentOf = Dictionary(uniqueKeysWithValues: scene.items.compactMap { item in
            item.parent.map { (item.key, $0) }
        })

        // Breitensuche ab der Haupt-Bubble, damit Eltern vor Kindern platziert sind.
        var queue: [CanvasKey] = scene.mainKey.map { [$0] } ?? []
        while !queue.isEmpty {
            let parentKey = queue.removeFirst()
            guard let parentPoint = result[parentKey], let children = childrenOf[parentKey] else { continue }
            let isMain = parentKey == scene.mainKey
            let n = children.count
            let baseAngle: CGFloat
            let step: CGFloat
            let radiusX: CGFloat
            let radiusY: CGFloat
            if isMain {
                // Fächer unterhalb der Haupt-Bubble; bei vielen Ordnern rundum.
                baseAngle = .pi / 2
                step = n > 1 ? min(0.62, (2 * .pi * 0.82) / CGFloat(n - 1)) : 0
                radiusX = min(w * 0.24, 280)
                radiusY = min((h - titleBand) * 0.42, 230)
            } else {
                let grand = parentOf[parentKey].flatMap { result[$0] } ?? main
                let away = parentPoint - grand
                baseAngle = away.length > 1 ? atan2(away.dy, away.dx) : .pi / 2
                step = 0.62
                radiusX = 140
                radiusY = 120
            }
            for (index, child) in children.enumerated() {
                let offset = (CGFloat(index) - CGFloat(n - 1) / 2) * step
                let angle = baseAngle + offset
                let point = CGPoint(x: parentPoint.x + cos(angle) * radiusX,
                                    y: parentPoint.y + sin(angle) * radiusY)
                result[child.key] = point
                queue.append(child.key)
            }
        }

        // Alles innerhalb des Fensters halten (Netzwerk unterhalb des Titels).
        for (key, point) in result where key != scene.items.first(where: { $0.role == .timer })?.key {
            let half = halfSizes[key] ?? CGSize(width: 70, height: 20)
            let minX = margin + half.width, maxX = max(minX, w - margin - half.width)
            let minY = titleBand * 0.75 + half.height, maxY = max(minY, h - margin - half.height)
            result[key] = CGPoint(x: min(max(point.x, minX), maxX), y: min(max(point.y, minY), maxY))
        }
        return result
    }

    /// Startpunkt beim Öffnen des Tabs: Unter-Bubbles quellen aus ihrer Eltern-Bubble,
    /// System-Bubbles gleiten aus Richtung Fenstermitte an ihren Platz.
    static func spawnPoint(for key: CanvasKey, scene: CanvasScene, anchors: [CanvasKey: CGPoint],
                           size: CGSize) -> CGPoint {
        let anchor = anchors[key] ?? CGPoint(x: size.width / 2, y: size.height / 2)
        if let item = scene.items.first(where: { $0.key == key }), let parent = item.parent,
           let parentAnchor = anchors[parent] {
            return CGPoint(x: parentAnchor.x + (anchor.x - parentAnchor.x) * 0.15,
                           y: parentAnchor.y + (anchor.y - parentAnchor.y) * 0.15)
        }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        return CGPoint(x: anchor.x + (center.x - anchor.x) * 0.16, y: anchor.y + (center.y - anchor.y) * 0.16)
    }

    /// Größe einer runden Canvas-Bubble, bis die echte Größe gemessen ist.
    static func estimatedHalfSize(title: String, size: PillSize) -> CGSize {
        CGSize(width: size.orbDiameter / 2, height: size.orbDiameter / 2)
    }
}
