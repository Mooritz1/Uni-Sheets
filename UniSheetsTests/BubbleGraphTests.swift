import Foundation
import Testing
@testable import UniSheets

@Suite("BubbleGraph")
struct BubbleGraphTests {
    @Test func defaultGraphHasSystemBubbles() {
        let graph = BubbleGraph.makeDefault()
        #expect(graph.root.title == "Uni-Sheets")
        #expect(graph.systemNode(.timer)?.title == "Timer Optionen")
        #expect(graph.systemNode(.documents)?.title == "Unterlagen")
        #expect(graph.systemNode(.settings)?.title == "App-Einstellungen")
    }

    @Test func naturalSortAndBreadcrumbPath() throws {
        var graph = BubbleGraph.makeDefault()
        let docs = try #require(graph.systemNode(.documents)).id
        let inhalt = graph.insert(BubbleNode(title: "Inhalt", kind: .folder), under: docs)
        for title in ["10. Semester", "2. Semester", "1. Semester"] {
            graph.insert(BubbleNode(title: title, kind: .semester), under: inhalt)
        }
        #expect(graph.sortedChildren(of: inhalt).map(\.title) == ["1. Semester", "2. Semester", "10. Semester"])
        let sem = graph.sortedChildren(of: inhalt)[0].id
        let module = graph.insert(BubbleNode(title: "Modul A", kind: .module), under: sem)
        #expect(graph.path(to: module).map(\.title) == ["Uni-Sheets", "Unterlagen", "Inhalt", "1. Semester", "Modul A"])
    }

    @Test func systemBubblesAreProtected() throws {
        var graph = BubbleGraph.makeDefault()
        let timer = try #require(graph.systemNode(.timer)).id
        #expect(throws: BubbleGraphError.systemNodeImmutable) { try graph.remove(timer) }
    }

    @Test func removeDeletesSubtreeAndPreventsCycles() throws {
        var graph = BubbleGraph.makeDefault()
        let docs = try #require(graph.systemNode(.documents)).id
        let a = graph.insert(BubbleNode(title: "A", kind: .folder), under: docs)
        let b = graph.insert(BubbleNode(title: "B", kind: .folder), under: a)
        #expect(throws: BubbleGraphError.cycle) { try graph.move(a, to: b) }
        try graph.remove(a)
        #expect(graph[a] == nil)
        #expect(graph[b] == nil)
        #expect(graph.children(of: docs).isEmpty)
    }

    @Test func codableRoundTripAndRepair() throws {
        var graph = BubbleGraph.makeDefault()
        let docs = try #require(graph.systemNode(.documents)).id
        graph.insert(BubbleNode(title: "Inhalt", kind: .folder), under: docs)
        let data = try JSONEncoder().encode(graph)
        var decoded = try JSONDecoder().decode(BubbleGraph.self, from: data)
        decoded.repair()
        #expect(decoded == graph)
    }
}
