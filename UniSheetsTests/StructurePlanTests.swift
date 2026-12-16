import Foundation
import Testing
@testable import UniSheets

@Suite("Struktur anlegen (Entwurf → Ordner)")
struct StructurePlanTests {
    @Test("Einrückung = Ebene, auch mit Aufzählungszeichen")
    func indentation() {
        let r = StructurePlan.parse("Inhalt\n  1. Semester\n    Mathe\n    - Physik\n  2. Semester\nPraxissemester\n  Mercedes")
        #expect(r.nodes.map { $0.path.joined(separator: "/") } == [
            "Inhalt", "Inhalt/1. Semester", "Inhalt/1. Semester/Mathe", "Inhalt/1. Semester/Physik",
            "Inhalt/2. Semester", "Praxissemester", "Praxissemester/Mercedes"])
        #expect(r.nodes.map(\.depth) == [0, 1, 2, 2, 1, 0, 1])
    }

    @Test("Art: Semester nach Namen, Kind eines Semesters = Modul, Markierung gewinnt")
    func kinds() {
        let r = StructurePlan.parse("Inhalt\n  3. Semester\n    Regelungstechnik\n    Labor (Ordner)\n  Sonstiges (Modul)\nWS 24/25\n  Fach")
        #expect(StructurePlan.kinds(r.nodes) == [.folder, .semester, .module, .folder, .module, .semester, .module])
        #expect(r.nodes.first { $0.name == "Labor" }?.explicit == .folder)
    }

    @Test("Namen bereinigen, Dubletten und Leeres überspringen")
    func sanitize() {
        #expect(StructurePlan.sanitizeFolderName("A/B: \"C\"? ") == "A-B- -C--")
        #expect(StructurePlan.sanitizeFolderName("..") == "")
        let r = StructurePlan.parse("A\nA\n  \n..\nB")
        #expect(r.nodes.map(\.name) == ["A", "B"])
        #expect(r.skipped == 2)
    }

    @Test("Freie Dateinamen ohne Überschreiben")
    func unique() {
        let taken: Set<String> = ["Skript.pdf", "Skript (2).pdf"]
        #expect(StructurePlan.uniqueName("Skript.pdf") { taken.contains($0) } == "Skript (3).pdf")
        #expect(StructurePlan.uniqueName("Neu.pdf") { taken.contains($0) } == "Neu.pdf")
    }
}

@Suite("Dateiendungen ausblenden")
struct FileExtensionTitleTests {
    @Test("Nur echte Endungen werden entfernt")
    func titles() {
        #expect(GraphSynchronizer.fileTitle("Skript.pdf", hide: true) == "Skript")
        #expect(GraphSynchronizer.fileTitle("Skript.pdf", hide: false) == "Skript.pdf")
        #expect(GraphSynchronizer.fileTitle("Vorlesung 1.2 Teil.pptx", hide: true) == "Vorlesung 1.2 Teil")
        #expect(GraphSynchronizer.fileTitle(".gitignore", hide: true) == ".gitignore")
        #expect(GraphSynchronizer.fileTitle("Notiz", hide: true) == "Notiz")
    }
}
