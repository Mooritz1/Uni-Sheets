import Foundation
import Testing
@testable import UniSheets

@Suite("Anordnung der Modul-Seitenleiste (verschieben, umbenennen, entfernen)")
struct ModuleLayoutTests {
    private let g1 = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    private let g2 = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!

    private func doc(_ path: String) -> IndexedDocument {
        IndexedDocument(id: UUID(), relativePath: path, fileType: .pdf,
                        fingerprint: FileFingerprint(size: 1, modifiedAt: Date(timeIntervalSince1970: 0)),
                        pageCount: 4, title: path, usedOCR: false, keywords: [], topics: [],
                        analyzedAt: Date(timeIntervalSince1970: 0))
    }

    private func index() -> ModuleIndex {
        var value = ModuleIndex(moduleNodeID: UUID(), mode: .structured)
        let d = ["VL1.pdf", "VL2.pdf", "VL2b.pdf", "lose.pdf"].map(doc)
        value.documents = d
        value.groups = [
            LectureGroup(id: g1, number: 1, title: "Einführung", documentIDs: [d[0].id]),
            LectureGroup(id: g2, number: 2, title: "Sensorik", documentIDs: [d[1].id, d[2].id]),
        ]
        return value
    }

    private func paths(_ index: ModuleIndex) -> [[String]] {
        ModuleLayoutLogic.resolvedSections(index).map { [$0.title] + $0.paths }
    }

    @Test("Ohne Anordnung bleibt der Index unverändert")
    func untouched() {
        let value = index()
        #expect(ModuleLayoutLogic.apply(nil, to: value) == value)
        #expect(ModuleLayoutLogic.apply(ModuleLayout(), to: value) == value)
    }

    @Test("Datei verschieben und vor eine andere setzen")
    func moveDocument() {
        let value = index()
        var layout = ModuleLayout()
        layout.moveDocument("VL1.pdf", to: g2.uuidString, before: "VL2b.pdf", in: value)
        let applied = ModuleLayoutLogic.apply(layout, to: value)
        #expect(paths(applied) == [["Sensorik", "VL2.pdf", "VL1.pdf", "VL2b.pdf"], ["Weitere Dateien", "lose.pdf"]])
    }

    @Test("Eigener Abschnitt darf leer sein und nimmt Dateien auf")
    func customSection() {
        let value = index()
        var layout = ModuleLayout()
        let id = layout.addCustomSection("Praktikum", in: value)
        var applied = ModuleLayoutLogic.apply(layout, to: value)
        #expect(ModuleLayoutLogic.resolvedSections(applied).first { $0.id == id }?.paths == [])
        #expect(ModuleOutline.sections(for: applied).contains { $0.title == "Praktikum" && $0.isCustom })
        layout.moveDocument("lose.pdf", to: id, before: nil, in: applied)
        applied = ModuleLayoutLogic.apply(layout, to: value)
        #expect(paths(applied).contains(["Praktikum", "lose.pdf"]))
        #expect(!paths(applied).contains { $0.first == "Weitere Dateien" })
    }

    @Test("Abschnitte und Dateien umordnen")
    func reorder() {
        let value = index()
        var layout = ModuleLayout()
        layout.moveSection(g2.uuidString, before: g1.uuidString, in: value)
        let applied = ModuleLayoutLogic.apply(layout, to: value)
        #expect(ModuleLayoutLogic.resolvedSections(applied).map(\.title) == ["Sensorik", "Einführung", "Weitere Dateien"])
        var second = layout
        second.shiftSection(g2.uuidString, by: 1, in: applied)
        #expect(ModuleLayoutLogic.resolvedSections(ModuleLayoutLogic.apply(second, to: value)).map(\.title) == ["Einführung", "Sensorik", "Weitere Dateien"])
        var third = ModuleLayout()
        third.shiftDocument("VL2.pdf", by: 1, in: value)
        #expect(paths(ModuleLayoutLogic.apply(third, to: value))[1] == ["Sensorik", "VL2b.pdf", "VL2.pdf"])
    }

    @Test("Umbenennen und Entfernen betreffen nur die Anzeige")
    func renameAndHide() {
        let value = index()
        var layout = ModuleLayout()
        layout.renameSection(g2.uuidString, to: "Sensoren")
        layout.renameDocument("VL1.pdf", to: "Mein Titel")
        layout.hideDocument("VL2b.pdf")
        let applied = ModuleLayoutLogic.apply(layout, to: value)
        #expect(!applied.documents.contains { $0.relativePath == "VL2b.pdf" })
        #expect(applied.documents.first { $0.relativePath == "VL1.pdf" }?.displayTitle == "Mein Titel")
        #expect(ModuleLayoutLogic.resolvedSections(applied).map(\.title).contains("Sensoren"))
        #expect(value.documents.count == 4)
        #expect(ModuleLayoutLogic.hiddenItems(of: value, layout: layout).documents.map(\.path) == ["VL2b.pdf"])
        layout.restoreDocument("VL2b.pdf")
        #expect(ModuleLayoutLogic.apply(layout, to: value).documents.count == 4)
    }

    @Test("Abschnitt entfernen: erkannter wird ausgeblendet, eigener gelöscht")
    func removeSection() {
        let value = index()
        var layout = ModuleLayout()
        layout.removeSection(g1.uuidString)
        #expect(!ModuleLayoutLogic.apply(layout, to: value).documents.contains { $0.relativePath == "VL1.pdf" })
        var other = ModuleLayout()
        let id = other.addCustomSection("Temp", in: value)
        other.moveDocument("VL1.pdf", to: id, before: nil, in: ModuleLayoutLogic.apply(other, to: value))
        other.removeSection(id)
        #expect(paths(ModuleLayoutLogic.apply(other, to: value))[0] == ["Einführung", "VL1.pdf"])
    }

    @Test("Überlebt eine Neuanalyse")
    func survivesReanalysis() {
        let value = index()
        var layout = ModuleLayout()
        layout.moveDocument("VL1.pdf", to: g2.uuidString, before: nil, in: value)
        var again = value
        let extra = doc("VL3.pdf")
        again.documents.append(extra)
        again.groups.append(LectureGroup(id: UUID(), number: 3, title: "Aktorik", documentIDs: [extra.id]))
        let applied = ModuleLayoutLogic.apply(layout, to: again)
        #expect(paths(applied).first { $0.first == "Sensorik" } == ["Sensorik", "VL2.pdf", "VL2b.pdf", "VL1.pdf"])
        #expect(paths(applied).contains { $0.first == "Aktorik" })
    }

    @Test("JSON: gleiches Format wie Windows, leer wird nicht gespeichert")
    func json() throws {
        var a = ModuleAnnotations(moduleNodeID: UUID())
        a = a.updatingLayout { $0.hideDocument("a.pdf") }
        let data = try JSONEncoder().encode(a)
        let back = try JSONDecoder().decode(ModuleAnnotations.self, from: data)
        #expect(back.layout?.hiddenDocuments == ["a.pdf"])
        let raw = #"{"schemaVersion":1,"moduleNodeID":"x","documents":{},"layout":{"sectionOrder":["ABC"],"customSections":[{"id":"DEF","title":"T"}]}}"#
        let parsed = try JSONDecoder().decode(ModuleAnnotations.self, from: Data(raw.utf8))
        #expect(parsed.layout?.sectionOrder == ["abc"])
        #expect(parsed.layout?.customSections.first?.id == "def")
        #expect(a.updatingLayout { $0 = ModuleLayout() }.layout == nil)
    }

    @Test("Trennung nach Semester ab zwei Semestern, sortiert nach Nummer")
    func semesterSplit() {
        var value = ModuleIndex(moduleNodeID: UUID(), mode: .structured)
        let d = ["3. Semester/Skript.pdf", "5. Semester/Skript.pdf", "5. Semester/Übung.pdf", "Formeln.pdf"].map(doc)
        value.documents = d
        value.groups = [LectureGroup(id: g1, number: 1, title: "Skript", documentIDs: [d[0].id, d[1].id])]
        #expect(ModuleLayoutLogic.semester(of: "5. Semester/a.pdf") == "5. Semester")
        #expect(ModuleLayoutLogic.semester(of: "Semester 3.pdf") == nil)
        let applied = ModuleLayoutLogic.apply(nil, to: value)
        #expect(paths(applied) == [["3. Semester · Skript", "3. Semester/Skript.pdf"],
                                   ["5. Semester · Skript", "5. Semester/Skript.pdf"],
                                   ["5. Semester · Weitere Dateien", "5. Semester/Übung.pdf"],
                                   ["Weitere Dateien", "Formeln.pdf"]])
        var off = ModuleLayout()
        off.setSplitSemesters(false)
        #expect(ModuleLayoutLogic.apply(off, to: value).groups.map(\.title) == ["Skript", "Weitere Dateien"])
        #expect(ModuleLayoutLogic.apply(nil, to: index()).groups.count == 2)
    }
}
