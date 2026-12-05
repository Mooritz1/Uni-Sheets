import Foundation
import Testing
@testable import UniSheets

@Suite("Ordner-Erkennung & Sync")
struct FolderSyncTests {
    @Test(arguments: [
        ("VL1_Einleitung.pdf", 1), ("VL 02 Sensoren.pdf", 2), ("Vorlesung 3.pdf", 3),
        ("Lecture_04.pdf", 4), ("Kapitel 5 - Regelung.pdf", 5), ("Folien_VL6.pdf", 6),
        ("07 - Aktoren.pdf", 7), ("L08.pdf", 8),
    ])
    func lectureNumbers(name: String, expected: Int) {
        #expect(FolderClassifier.lectureNumber(in: name) == expected)
    }

    @Test(arguments: ["Skript.pdf", "Formelsammlung.pdf", "Altklausur 2023.pdf", "Selection.pdf"])
    func noLectureNumber(name: String) {
        #expect(FolderClassifier.lectureNumber(in: name) == nil)
    }

    @Test func semesterDetection() {
        #expect(FolderClassifier.isSemester("1. Semester"))
        #expect(FolderClassifier.isSemester("Semester 4"))
        #expect(FolderClassifier.isSemester("WS 23/24"))
        #expect(!FolderClassifier.isSemester("Praxissemester"))
        #expect(!FolderClassifier.isSemester("Bescheinigungen"))
    }

    @Test func modeDetection() {
        func file(_ n: String) -> ScannedItem {
            ScannedItem(name: n, relativePath: n, isDirectory: false, fileType: .pdf, children: [])
        }
        #expect(FolderClassifier.detectMode(for: ["VL1.pdf", "VL2.pdf", "VL3.pdf", "Skript.pdf"].map(file)) == .structured)
        #expect(FolderClassifier.detectMode(for: ["Skript.pdf", "Übung.pdf", "Formeln.pdf"].map(file)) == .unstructured)
    }

    /// Baut die Referenzstruktur des Nutzers in einem temporären Ordner nach und prüft Scan + Merge.
    @Test func scanAndMergeReferenceStructure() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "UniSheetsTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        for dir in ["Inhalt/1. Semester/Mathe 1", "Inhalt/5. Semester/Sensorik", "Praxissemester", "Sonstiges", "Bescheinigungen"] {
            try fm.createDirectory(at: root.appending(path: dir), withIntermediateDirectories: true)
        }
        for file in ["Inhalt/5. Semester/Sensorik/VL1.pdf", "Inhalt/5. Semester/Sensorik/VL2.pdf", "Studienplan.pdf", "notes.txt"] {
            try Data("x".utf8).write(to: root.appending(path: file))
        }

        let scan = try FolderScanner().scan(root: root)
        var graph = BubbleGraph.makeDefault()
        let docs = try #require(graph.systemNode(.documents)).id
        let bookmarkID = UUID()
        let unilink = graph.insert(BubbleNode(title: "Uni", kind: .folder,
                                              link: FinderLink(bookmarkID: bookmarkID, target: .folder)), under: docs)

        let report = GraphSynchronizer.merge(scan: scan, into: unilink, bookmarkID: bookmarkID, basePath: "", graph: &graph)
        let top = graph.sortedChildren(of: unilink).map(\.title)
        #expect(top == ["Bescheinigungen", "Inhalt", "Praxissemester", "Sonstiges", "Studienplan.pdf"])

        let inhalt = try #require(graph.children(of: unilink).first { $0.title == "Inhalt" })
        let semesters = graph.sortedChildren(of: inhalt.id)
        #expect(semesters.map(\.kind) == [.semester, .semester])
        let sensorik = try #require(graph.children(of: semesters[1].id).first)
        #expect(sensorik.kind == .module)
        #expect(report.modules[sensorik.id] == .structured)

        // Zweiter Lauf: keine Duplikate, IDs bleiben stabil.
        let second = GraphSynchronizer.merge(scan: scan, into: unilink, bookmarkID: bookmarkID, basePath: "", graph: &graph)
        #expect(second.added.isEmpty)
        #expect(graph.children(of: unilink).count == 5)

        // Ordner verschwindet → als fehlend markiert, nicht gelöscht.
        try fm.removeItem(at: root.appending(path: "Sonstiges"))
        let third = GraphSynchronizer.merge(scan: try FolderScanner().scan(root: root), into: unilink,
                                            bookmarkID: bookmarkID, basePath: "", graph: &graph)
        #expect(third.missing.count == 1)
        #expect(graph.children(of: unilink).first { $0.title == "Sonstiges" }?.isMissing == true)
    }
}
