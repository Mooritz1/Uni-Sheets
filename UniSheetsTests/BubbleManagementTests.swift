import Foundation
import Testing
@testable import UniSheets

/// Spiegelt `windows/tests/bubbles.test.ts` (Sortierung, Entfernen/Wiederholen, Verschieben, Tags, Sync).
@Suite("Bubble-Verwaltung")
struct BubbleManagementTests {
    private func setup() throws -> (graph: BubbleGraph, docs: UUID) {
        let graph = BubbleGraph.makeDefault()
        return (graph, try #require(graph.systemNode(.documents)).id)
    }

    @Test func sortModes() throws {
        var (graph, docs) = try setup()
        let t0 = Date(timeIntervalSince1970: 1_000)
        for (title, kind, offset) in [("10. Semester", BubbleKind.semester, 0.0), ("2. Semester", .semester, 200),
                                      ("a.pdf", .file, 400), ("Sonstiges", .folder, 100)] {
            graph.insert(BubbleNode(title: title, kind: kind, createdAt: t0.addingTimeInterval(offset)), under: docs)
        }
        #expect(graph.sortedChildren(of: docs).map(\.title) == ["2. Semester", "10. Semester", "Sonstiges", "a.pdf"])
        try graph.update(docs) { $0.sortMode = .nameDescending }
        #expect(graph.sortedChildren(of: docs).map(\.title) == ["Sonstiges", "10. Semester", "2. Semester", "a.pdf"])
        try graph.update(docs) { $0.sortMode = .kind }
        #expect(graph.sortedChildren(of: docs).map(\.title) == ["2. Semester", "10. Semester", "Sonstiges", "a.pdf"])
        try graph.update(docs) { $0.sortMode = .newest }
        #expect(graph.sortedChildren(of: docs).map(\.title) == ["2. Semester", "Sonstiges", "10. Semester", "a.pdf"])
    }

    @Test func manualReorderSwitchesToManual() throws {
        var (graph, docs) = try setup()
        let a = graph.insert(BubbleNode(title: "A", kind: .folder), under: docs)
        let b = graph.insert(BubbleNode(title: "B", kind: .folder), under: docs)
        let c = graph.insert(BubbleNode(title: "C", kind: .folder), under: docs)
        graph.reorder(c, relativeTo: a, after: false)
        #expect(graph[docs]?.sortMode == .manual)
        #expect(graph.sortedChildren(of: docs).map(\.title) == ["C", "A", "B"])
        graph.reorder(a, relativeTo: b, after: true)
        #expect(graph.sortedChildren(of: docs).map(\.title) == ["C", "B", "A"])
    }

    @Test func hideRestoreAndDropRules() throws {
        var (graph, docs) = try setup()
        let a = graph.insert(BubbleNode(title: "A", kind: .folder), under: docs)
        let m = graph.insert(BubbleNode(title: "M", kind: .module), under: docs)
        let f = graph.insert(BubbleNode(title: "x.pdf", kind: .file), under: docs)
        let sub = graph.insert(BubbleNode(title: "Sub", kind: .folder), under: a)
        graph.setHidden(a, true)
        #expect(graph.sortedChildren(of: docs).map(\.title) == ["M", "x.pdf"])
        #expect(graph.hiddenChildren(of: docs).map(\.title) == ["A"])
        graph.setHidden(a, false)
        #expect(graph.hiddenChildren(of: docs).isEmpty)
        graph.setHidden(docs, true)
        #expect(graph[docs]?.isHidden == nil)
        #expect(graph.canDropInto(f, target: a))
        #expect(!graph.canDropInto(f, target: m))
        #expect(!graph.canDropInto(a, target: sub))
        #expect(!graph.canDropInto(sub, target: a))
    }

    @Test func syncKeepsMovedAndHiddenBubbles() throws {
        var (graph, docs) = try setup()
        let bookmark = UUID()
        func item(_ name: String, dir: Bool = false) -> ScannedItem {
            ScannedItem(name: name, relativePath: name, isDirectory: dir, fileType: dir ? nil : .pdf, children: [])
        }
        let scan = ScannedItem(name: "", relativePath: "", isDirectory: true, fileType: nil,
                               children: [item("Sonstiges", dir: true), item("a.pdf"), item("b.pdf")])
        _ = GraphSynchronizer.merge(scan: scan, into: docs, bookmarkID: bookmark, basePath: "", graph: &graph)
        func find(_ t: String) -> BubbleNode { graph.nodes.values.first { $0.title == t }! }
        let sonst = find("Sonstiges"), a = find("a.pdf"), b = find("b.pdf")
        try graph.move(a.id, to: sonst.id)
        graph.setHidden(b.id, true)
        let report = GraphSynchronizer.merge(scan: scan, into: docs, bookmarkID: bookmark, basePath: "", graph: &graph)
        #expect(report.added.isEmpty)
        #expect(graph.nodes.values.filter { $0.title == "a.pdf" }.count == 1)
        #expect(graph[a.id]?.parentID == sonst.id)
        #expect(graph[b.id]?.isHidden == true)
    }

    @Test func showOnlyHidesSiblings() throws {
        var (graph, docs) = try setup()
        let a = graph.insert(BubbleNode(title: "Mercedes", kind: .folder), under: docs)
        graph.insert(BubbleNode(title: "Rest 1", kind: .folder), under: docs)
        graph.insert(BubbleNode(title: "Rest 2", kind: .file), under: docs)
        let hidden = graph.showOnly(a)
        #expect(hidden.count == 2)
        #expect(graph.sortedChildren(of: docs).map(\.title) == ["Mercedes"])
        for id in hidden { graph.setHidden(id, false) }
        #expect(graph.sortedChildren(of: docs).count == 3)
    }

    @Test func tagLabels() {
        var module = BubbleNode(title: "M", kind: .module)
        #expect(module.tagLabel == "Modul")
        module.tag = ""
        #expect(module.tagLabel.isEmpty)
        module.tag = "Pflicht"
        #expect(module.tagLabel == "Pflicht")
    }
}
