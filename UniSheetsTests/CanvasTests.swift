import CoreGraphics
import Foundation
import Testing
@testable import UniSheets

@Suite("Start-Canvas: Physik")
struct BubblePhysicsTests {
    typealias Physics = BubblePhysics<String>

    private func settle(_ physics: inout Physics, seconds: Double = 6) {
        for _ in 0..<Int(seconds * 60) { physics.step(1.0 / 60.0) }
    }

    @Test func springsToAnchorAndComesToRest() {
        var physics = Physics()
        physics.configure([.init(key: "a", anchor: CGPoint(x: 300, y: 200), halfSize: CGSize(width: 50, height: 20))],
                          edges: []) { _ in CGPoint(x: 100, y: 100) }
        settle(&physics)
        let position = physics.position(of: "a")!
        #expect(abs(position.x - 300) < 0.5 && abs(position.y - 200) < 0.5)
        #expect(physics.isAtRest)
    }

    @Test func droppedBubbleStaysWhereItWasDropped() {
        var physics = Physics()
        physics.configure([.init(key: "timer", anchor: CGPoint(x: 100, y: 70), halfSize: CGSize(width: 60, height: 20))],
                          edges: []) { _ in CGPoint(x: 100, y: 70) }
        physics.beginDrag("timer")
        physics.drag("timer", to: CGPoint(x: 600, y: 400))
        physics.step(1.0 / 60.0)
        let rest = physics.endDrag("timer")
        #expect(rest?.anchor == CGPoint(x: 600, y: 400))
        #expect(rest?.offset == nil)
        settle(&physics)
        let position = physics.position(of: "timer")!
        #expect(abs(position.x - 600) < 0.5 && abs(position.y - 400) < 0.5)
    }

    @Test func childrenFollowDraggedParent() {
        var physics = Physics()
        physics.configure([
            .init(key: "main", anchor: CGPoint(x: 400, y: 200), halfSize: CGSize(width: 80, height: 27)),
            .init(key: "child", anchor: CGPoint(x: 400, y: 380), halfSize: CGSize(width: 50, height: 20),
                  parent: "main", offset: CGVector(dx: 0, dy: 180)),
        ], edges: [.init(from: "main", to: "child")]) { key in key == "main" ? CGPoint(x: 400, y: 200) : CGPoint(x: 400, y: 380) }
        physics.beginDrag("main")
        for step in 1...30 {
            physics.drag("main", to: CGPoint(x: 400 + CGFloat(step) * 5, y: 200))
            physics.step(1.0 / 60.0)
        }
        physics.endDrag("main")
        settle(&physics)
        let child = physics.position(of: "child")!
        #expect(abs(child.x - 550) < 1 && abs(child.y - 380) < 1)
    }

    @Test func childDropStoresOffsetRelativeToParent() {
        var physics = Physics()
        physics.configure([
            .init(key: "main", anchor: CGPoint(x: 400, y: 200), halfSize: CGSize(width: 80, height: 27)),
            .init(key: "child", anchor: CGPoint(x: 400, y: 380), halfSize: CGSize(width: 50, height: 20),
                  parent: "main", offset: CGVector(dx: 0, dy: 180)),
        ], edges: []) { key in key == "main" ? CGPoint(x: 400, y: 200) : CGPoint(x: 400, y: 380) }
        settle(&physics, seconds: 1)
        physics.beginDrag("child")
        physics.drag("child", to: CGPoint(x: 250, y: 330))
        physics.step(1.0 / 60.0)
        let rest = physics.endDrag("child")
        #expect(rest?.offset.map { abs($0.dx + 150) < 0.5 && abs($0.dy - 130) < 0.5 } == true)
    }

    @Test func overlappingBubblesAreGentlySeparated() {
        var physics = Physics()
        let half = CGSize(width: 60, height: 20)
        physics.configure([
            .init(key: "a", anchor: CGPoint(x: 300, y: 300), halfSize: half),
            .init(key: "b", anchor: CGPoint(x: 310, y: 305), halfSize: half),
        ], edges: []) { key in key == "a" ? CGPoint(x: 300, y: 300) : CGPoint(x: 310, y: 305) }
        settle(&physics, seconds: 8)
        let a = physics.body("a")!, b = physics.body("b")!
        // Vertikal getrennt (kleinere Überlappung) – höchstens minimal ineinander.
        let gap = abs(a.position.y - b.position.y) - (a.halfSize.height + b.halfSize.height)
        #expect(gap > 0)
        #expect(physics.isAtRest)
    }

    @Test func roundBubblesCollideAlongTheirCenterLine() {
        var physics = Physics()
        let half = CGSize(width: 50, height: 50)
        physics.configure([
            .init(key: "a", anchor: CGPoint(x: 300, y: 300), halfSize: half),
            .init(key: "b", anchor: CGPoint(x: 340, y: 330), halfSize: half),
        ], edges: []) { key in key == "a" ? CGPoint(x: 300, y: 300) : CGPoint(x: 340, y: 330) }
        settle(&physics, seconds: 8)
        let a = physics.body("a")!, b = physics.body("b")!
        let distance = (b.position - a.position).length
        #expect(distance > 100)
        // Auseinander entlang der Mittelpunktslinie (Richtung 4:3 bleibt erhalten).
        let direction = b.position - a.position
        #expect(abs(direction.dx / direction.dy - 4.0 / 3.0) < 0.05)
    }

    @Test func dragIsClampedToBounds() {
        var physics = Physics()
        physics.bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        physics.configure([.init(key: "a", anchor: CGPoint(x: 300, y: 300), halfSize: CGSize(width: 50, height: 20))],
                          edges: []) { _ in CGPoint(x: 300, y: 300) }
        physics.beginDrag("a")
        physics.drag("a", to: CGPoint(x: 2000, y: -50))
        physics.step(1.0 / 60.0)
        let rest = physics.endDrag("a")
        #expect(rest?.anchor == CGPoint(x: 750, y: 20))
    }

    @Test func edgeControlPointSwingsAndSettlesAtMidpoint() {
        var physics = Physics()
        physics.configure([
            .init(key: "a", anchor: CGPoint(x: 100, y: 100), halfSize: CGSize(width: 40, height: 20)),
            .init(key: "b", anchor: CGPoint(x: 500, y: 100), halfSize: CGSize(width: 40, height: 20)),
        ], edges: [.init(from: "a", to: "b")]) { key in key == "a" ? CGPoint(x: 100, y: 100) : CGPoint(x: 500, y: 100) }
        physics.beginDrag("b")
        physics.drag("b", to: CGPoint(x: 500, y: 400))
        physics.step(1.0 / 60.0)
        physics.endDrag("b")
        // Direkt nach der Bewegung hinkt der Kontrollpunkt hinterher (Linie biegt sich).
        let lagging = physics.controlPoint(of: .init(from: "a", to: "b"))!
        #expect(lagging.y < 240)
        settle(&physics)
        let settled = physics.controlPoint(of: .init(from: "a", to: "b"))!
        #expect(abs(settled.x - 300) < 1 && abs(settled.y - 250) < 1)
    }

    @Test func capsuleBoundaryHitsRimOfPill() {
        let center = CGPoint(x: 0, y: 0)
        let half = CGSize(width: 60, height: 20)
        let down = Physics.capsuleBoundary(center: center, halfSize: half, toward: CGPoint(x: 0, y: 100))
        #expect(abs(down.y - 20) < 0.001 && abs(down.x) < 0.001)
        let right = Physics.capsuleBoundary(center: center, halfSize: half, toward: CGPoint(x: 100, y: 0))
        #expect(abs(right.x - 60) < 0.001)
        let diagonal = Physics.capsuleBoundary(center: center, halfSize: half, toward: CGPoint(x: 100, y: 20))
        // Flacher Strahl trifft den rechten Halbkreis (Mittelpunkt x = 40, Radius 20).
        let distance = ((diagonal.x - 40) * (diagonal.x - 40) + diagonal.y * diagonal.y).squareRoot()
        #expect(abs(distance - 20) < 0.01)
        // Steiler Strahl (45°) trifft die gerade Oberkante.
        let steep = Physics.capsuleBoundary(center: center, halfSize: half, toward: CGPoint(x: 100, y: 100))
        #expect(abs(steep.x - 20) < 0.001 && abs(steep.y - 20) < 0.001)
    }
}

@Suite("Start-Canvas: Auswahl & Layout")
struct CanvasSceneTests {
    /// Köln Studium (= Haupt-Bubble) mit Inhalt → 1./2. Semester, Praxissemester, Sonstiges und losen PDFs.
    private func referenceGraph() throws -> (BubbleGraph, [String: UUID]) {
        var graph = BubbleGraph.makeDefault()
        let docs = try #require(graph.systemNode(.documents)).id
        try graph.rename(docs, to: "Köln Studium")
        var ids: [String: UUID] = [:]
        ids["Inhalt"] = graph.insert(BubbleNode(title: "Inhalt", kind: .folder), under: docs)
        ids["Praxissemester"] = graph.insert(BubbleNode(title: "Praxissemester", kind: .folder), under: docs)
        ids["Sonstiges"] = graph.insert(BubbleNode(title: "Sonstiges", kind: .folder), under: docs)
        ids["Lebenslauf.pdf"] = graph.insert(BubbleNode(title: "Lebenslauf.pdf", kind: .file), under: docs)
        ids["Zeugnis.pdf"] = graph.insert(BubbleNode(title: "Zeugnis.pdf", kind: .file), under: docs)
        ids["1. Semester"] = graph.insert(BubbleNode(title: "1. Semester", kind: .semester), under: ids["Inhalt"]!)
        ids["2. Semester"] = graph.insert(BubbleNode(title: "2. Semester", kind: .semester), under: ids["Inhalt"]!)
        return (graph, ids)
    }

    @Test func foldersInUniFolderAreShownByDefault() throws {
        let (graph, _) = try referenceGraph()
        let scene = CanvasScene.make(graph: graph, showsLooseFiles: false)
        #expect(scene.items.map(\.title)
                == ["Timer Optionen", "Köln Studium", "Inhalt", "Praxissemester", "Sonstiges", "App-Einstellungen"])
        #expect(scene.edges.count == 3)
    }

    @Test func hiddenFoldersAndLooseFilesHangBelowMain() throws {
        var (graph, ids) = try referenceGraph()
        try graph.update(ids["Sonstiges"]!) { $0.showsOnCanvas = false }
        let scene = CanvasScene.make(graph: graph, showsLooseFiles: true)
        let main = try #require(scene.mainKey)
        let children = scene.items.filter { $0.parent == main }
        #expect(children.map(\.title) == ["Inhalt", "Praxissemester", "Dateien"])
        #expect(scene.looseFileIDs == [ids["Lebenslauf.pdf"]!, ids["Zeugnis.pdf"]!])
        #expect(scene.items.first { $0.key == main }?.pillSize == .large)
        #expect(children.allSatisfy { $0.pillSize == .regular })
    }

    @Test func pickedNestedFolderAttachesToNearestVisibleAncestor() throws {
        var (graph, ids) = try referenceGraph()
        try graph.update(ids["Inhalt"]!) { $0.showsOnCanvas = false }
        try graph.update(ids["2. Semester"]!) { $0.showsOnCanvas = true }
        var scene = CanvasScene.make(graph: graph, showsLooseFiles: false)
        #expect(scene.items.first { $0.title == "2. Semester" }?.parent == scene.mainKey)

        try graph.update(ids["Inhalt"]!) { $0.showsOnCanvas = true }
        scene = CanvasScene.make(graph: graph, showsLooseFiles: false)
        let semester = try #require(scene.items.first { $0.title == "2. Semester" })
        #expect(semester.parent == .node(ids["Inhalt"]!))
        #expect(semester.depth == 2)
        #expect(semester.pillSize == .compact)
    }

    @Test func layoutKeepsTimerTopLeftAndNetworkCentered() throws {
        let (graph, ids) = try referenceGraph()
        let scene = CanvasScene.make(graph: graph, showsLooseFiles: true)
        let size = CGSize(width: 1280, height: 820)
        let targets = CanvasLayout.targets(for: scene, in: size, halfSizes: [:])
        let byKey = Dictionary(uniqueKeysWithValues: targets.map { ($0.key, $0) })
        let timer = try #require(byKey[.node(graph.systemNode(.timer)!.id)])
        #expect(timer.anchor.y >= CanvasLayout.titleCenterY && timer.anchor.y < 120)
        #expect(timer.anchor.x < size.width * 0.2)
        let main = try #require(byKey[scene.mainKey!])
        #expect(abs(main.anchor.x - size.width / 2) < 1)
        let inhalt = try #require(byKey[.node(ids["Inhalt"]!)])
        #expect(inhalt.parent == scene.mainKey)
        #expect(inhalt.anchor.y > main.anchor.y)
    }

    @Test func savedPositionsOverrideLayout() throws {
        var (graph, ids) = try referenceGraph()
        let docs = graph.systemNode(.documents)!.id
        try graph.update(docs) { $0.canvasPosition = CanvasPoint(x: 0.25, y: 0.5) }
        try graph.update(ids["Inhalt"]!) { $0.canvasPosition = CanvasPoint(x: -100, y: 40) }
        let scene = CanvasScene.make(graph: graph, showsLooseFiles: false)
        let targets = CanvasLayout.targets(for: scene, in: CGSize(width: 1000, height: 800), halfSizes: [:])
        let main = try #require(targets.first { $0.key == .node(docs) })
        #expect(main.anchor == CGPoint(x: 250, y: 400))
        let inhalt = try #require(targets.first { $0.key == .node(ids["Inhalt"]!) })
        #expect(inhalt.offset == CGVector(dx: -100, dy: 40))
        #expect(inhalt.anchor == CGPoint(x: 150, y: 440))
    }
}

@Suite("Haupt-Bubble & Navigation")
struct MainBubbleTests {
    @Test func soleLinkedRootIsAdoptedAsMainBubble() throws {
        var graph = BubbleGraph.makeDefault()
        let docs = try #require(graph.systemNode(.documents)).id
        let bookmark = UUID()
        let koeln = graph.insert(BubbleNode(title: "Köln Studium", kind: .folder,
                                            link: FinderLink(bookmarkID: bookmark, target: .folder),
                                            autoSyncEnabled: true), under: docs)
        let inhalt = graph.insert(BubbleNode(title: "Inhalt", kind: .folder,
                                             link: FinderLink(bookmarkID: bookmark, relativePath: "Inhalt", target: .folder),
                                             isAutoGenerated: true), under: koeln)
        let adopted = graph.adoptSoleLinkedRootIntoDocuments()
        #expect(adopted)
        let main = try #require(graph.systemNode(.documents))
        #expect(main.id == docs)
        #expect(main.title == "Köln Studium")
        #expect(main.link == FinderLink(bookmarkID: bookmark, target: .folder))
        #expect(main.autoSyncEnabled)
        #expect(main.childIDs == [inhalt])
        #expect(graph[inhalt]?.parentID == docs)
        #expect(graph[koeln] == nil)
        // Zweiter Aufruf ändert nichts mehr.
        let adoptedAgain = graph.adoptSoleLinkedRootIntoDocuments()
        #expect(!adoptedAgain)
    }

    @Test func multipleChildrenAreLeftAlone() throws {
        var graph = BubbleGraph.makeDefault()
        let docs = try #require(graph.systemNode(.documents)).id
        graph.insert(BubbleNode(title: "A", kind: .folder, link: FinderLink(bookmarkID: UUID(), target: .folder)), under: docs)
        graph.insert(BubbleNode(title: "B", kind: .folder), under: docs)
        let adopted = graph.adoptSoleLinkedRootIntoDocuments()
        #expect(!adopted)
    }

    @MainActor
    @Test func zoomDirectionAndOriginFollowNavigation() throws {
        let model = AppModel(paths: AppSupportPaths(base: FileManager.default.temporaryDirectory
            .appending(path: "UniSheetsNav-\(UUID().uuidString)")))
        let docs = try #require(model.graph.systemNode(.documents)).id
        let folder = try #require(model.createVirtualBubble(named: "Inhalt", under: docs))
        let origin = CanvasPoint(x: 0.7, y: 0.4)
        model.open(docs, from: origin)
        #expect(model.lastTransition == NavigationTransition(zoomingIn: true, anchor: origin))
        model.open(folder)
        #expect(model.lastTransition.zoomingIn)
        model.open(model.graph.rootID)
        // Zurück zum Canvas: heraus-zoomen auf die Stelle, aus der man hineingezoomt ist.
        #expect(model.lastTransition == NavigationTransition(zoomingIn: false, anchor: origin))
    }
}
