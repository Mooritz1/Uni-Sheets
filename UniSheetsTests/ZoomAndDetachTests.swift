import CoreGraphics
import Foundation
import Testing
@testable import UniSheets

@Suite("Start-Canvas: Zoom")
struct CanvasViewportTests {
    @Test func clampsZoom() {
        #expect(CanvasViewport.clamp(10) == CanvasViewport.maxZoom)
        #expect(CanvasViewport.clamp(0.01) == CanvasViewport.minZoom)
        #expect(CanvasViewport.clamp(.nan) == 1)
    }

    @Test func keepsPointUnderCursor() {
        let at = CGPoint(x: 300, y: 200)
        let before = CanvasViewport.identity.toWorld(at)
        let v = CanvasViewport.identity.zoomed(by: 1.5, at: at)
        let after = v.toScreen(before)
        #expect(abs(v.zoom - 1.5) < 0.0001)
        #expect(abs(after.x - at.x) < 0.0001 && abs(after.y - at.y) < 0.0001)
    }

    @Test func fitNeverExceeds100Percent() {
        let size = CGSize(width: 1000, height: 700)
        let wide = CanvasViewport.fit(CGRect(x: -500, y: 0, width: 2000, height: 600), in: size)
        #expect(wide.zoom < 1)
        #expect(wide.toScreen(CGPoint(x: -500, y: 0)).x >= 0)
        #expect(wide.toScreen(CGPoint(x: 1500, y: 600)).x <= size.width)
        #expect(CanvasViewport.fit(CGRect(x: 400, y: 300, width: 100, height: 100), in: size).zoom == 1)
    }

    @Test func storedViewSurvivesWindowSize() {
        let v = CanvasViewport(zoom: 1.3, pan: CGVector(dx: 100, dy: -70))
        let stored = v.stored(in: CGSize(width: 1000, height: 700))
        let same = CanvasViewport(restoring: stored, in: CGSize(width: 1000, height: 700))
        #expect(abs(same.pan.dx - 100) < 0.0001 && abs(same.pan.dy + 70) < 0.0001)
        #expect(abs(CanvasViewport(restoring: stored, in: CGSize(width: 2000, height: 1400)).pan.dx - 200) < 0.0001)
        #expect(CanvasViewport(restoring: nil, in: CGSize(width: 1000, height: 700)) == .identity)
    }
}

@Suite("Uni-Ordner trennen")
struct DetachTests {
    private func scan() -> ScannedItem {
        func dir(_ n: String, _ rel: String, _ c: [ScannedItem] = []) -> ScannedItem {
            ScannedItem(name: n, relativePath: rel, isDirectory: true, fileType: nil, children: c)
        }
        func pdf(_ n: String, _ rel: String) -> ScannedItem {
            ScannedItem(name: n, relativePath: rel, isDirectory: false, fileType: .pdf, children: [])
        }
        return dir("Studium", "", [
            dir("1. Semester", "1. Semester", [dir("Mathe 1", "1. Semester/Mathe 1", [pdf("VL1.pdf", "1. Semester/Mathe 1/VL1.pdf")])]),
            dir("Regelungstechnik", "Regelungstechnik", [pdf("Skript.pdf", "Regelungstechnik/Skript.pdf")]),
        ])
    }

    private func linked() throws -> (BubbleGraph, UUID, UUID) {
        var graph = BubbleGraph.makeDefault()
        let docs = try #require(graph.systemNode(.documents)).id
        let bookmarkID = UUID()
        try graph.setLink(docs, to: FinderLink(bookmarkID: bookmarkID, target: .folder))
        try graph.update(docs) { $0.title = "Studium"; $0.autoSyncEnabled = true }
        _ = GraphSynchronizer.merge(scan: scan(), into: docs, bookmarkID: bookmarkID, basePath: "", graph: &graph)
        return (graph, docs, bookmarkID)
    }

    @Test func removesGeneratedKeepsOwnAndUnlinks() throws {
        var (graph, docs, _) = try linked()
        graph.insert(BubbleNode(title: "Eigene Notizen", kind: .folder), under: docs)
        let detached = graph.detachFolder(docs)
        let result = try #require(detached)
        #expect(!result.removed.isEmpty)
        #expect(graph.children(of: docs).map(\.title) == ["Eigene Notizen"])
        let node = try #require(graph[docs])
        #expect(node.link == nil)
        #expect(node.title == "Unterlagen")
        #expect(!node.autoSyncEnabled)
    }

    @Test func relinkRestoresOldIDs() throws {
        var (graph, docs, _) = try linked()
        let mathe = try #require(graph.allNodes.first { $0.title == "Mathe 1" })
        let detached = graph.detachFolder(docs)
        let result = try #require(detached)
        #expect(graph[mathe.id] == nil)
        var store = DetachedFolders()
        store.remember(try #require(result.remembered.values.first), rootPath: "/Users/x/Studium")
        // Neues Bookmark, Pfad mit anderer Schreibweise und abschließendem „/“.
        let newBookmark = UUID()
        try graph.setLink(docs, to: FinderLink(bookmarkID: newBookmark, target: .folder))
        _ = GraphSynchronizer.merge(scan: scan(), into: docs, bookmarkID: newBookmark, basePath: "", graph: &graph,
                                    reuse: store.ids(for: "/users/x/Studium/"))
        #expect(graph[mathe.id]?.title == "Mathe 1")
        #expect(graph[mathe.id]?.kind == .module)
        let current = graph
        let changed = store.dropReused(rootPath: "/Users/x/Studium") { current[$0] != nil }
        #expect(changed)
        #expect(store.folders.isEmpty)
    }

    @Test func neverReusesAnIDTwice() throws {
        var (graph, docs, bookmarkID) = try linked()
        _ = docs
        let mathe = try #require(graph.allNodes.first { $0.title == "Mathe 1" })
        let before = graph.allNodes.count
        _ = GraphSynchronizer.merge(scan: scan(), into: docs, bookmarkID: bookmarkID, basePath: "", graph: &graph,
                                    reuse: ["1. Semester/Mathe 1": mathe.id, "Neu": mathe.id])
        #expect(graph.allNodes.count == before)
    }

    /// Alter Stand: Haupt-Bubble schon entknüpft, die erzeugten Bubbles hängen noch am Ordner.
    @Test func detachesOrphanedGeneratedBubbles() throws {
        var (graph, docs, bookmarkID) = try linked()
        let mathe = try #require(graph.allNodes.first { $0.title == "Mathe 1" })
        try graph.setLink(docs, to: nil)
        #expect(graph.detachableBookmarks(docs) == [bookmarkID])
        let detached = graph.detachFolder(docs)
        let result = try #require(detached)
        #expect(graph.children(of: docs).isEmpty)
        #expect(result.remembered[bookmarkID]?["1. Semester/Mathe 1"] == mathe.id)
    }

    @Test func ignoresVirtualBubbles() throws {
        var graph = BubbleGraph.makeDefault()
        let docs = try #require(graph.systemNode(.documents)).id
        let result = graph.detachFolder(docs)
        #expect(result == nil)
    }
}
