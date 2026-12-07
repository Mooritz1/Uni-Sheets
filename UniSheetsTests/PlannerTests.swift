import Foundation
import Testing
@testable import UniSheets

@Suite("Planung: Termine, Ordner, Notizen")
struct PlannerTests {
    private func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "us-planner-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func touch(_ url: URL, _ text: String = "x") throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    @Test func sanitizesFolderNames() {
        #expect(EventFolderManager.sanitizedFolderName("Praktikum: Teil 1/2") == "Praktikum Teil 1 2")
        #expect(EventFolderManager.sanitizedFolderName("  ..versteckt  ") == "versteckt")
        #expect(EventFolderManager.sanitizedFolderName("///") == "")
    }

    @Test func createsUniqueFolders() throws {
        let module = try tempDir()
        defer { try? FileManager.default.removeItem(at: module) }
        #expect(try EventFolderManager.createFolder(titled: "Vorleistung", in: module) == "Vorleistung")
        #expect(try EventFolderManager.createFolder(titled: "Vorleistung", in: module) == "Vorleistung 2")
        #expect(throws: EventFolderManager.FolderError.self) { try EventFolderManager.createFolder(titled: " / ", in: module) }
    }

    @Test func renamesFolder() throws {
        let module = try tempDir()
        defer { try? FileManager.default.removeItem(at: module) }
        let name = try EventFolderManager.createFolder(titled: "Praktikum", in: module)
        try touch(module.appending(path: "\(name)/a.txt"))
        let renamed = try EventFolderManager.renameFolder(name, toTitle: "Praktikum 1", in: module)
        #expect(renamed == "Praktikum 1")
        #expect(FileManager.default.fileExists(atPath: module.appending(path: "Praktikum 1/a.txt").path))
    }

    @Test func movesInsideAndCopiesOutsideThenUndoes() throws {
        let module = try tempDir(), outside = try tempDir()
        defer { try? FileManager.default.removeItem(at: module); try? FileManager.default.removeItem(at: outside) }
        let inner = module.appending(path: "VL1/blatt.pdf")
        let foreign = outside.appending(path: "extern.pdf")
        try touch(inner); try touch(foreign)
        let folder = module.appending(path: "Vorleistung", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let records = try EventFolderManager.place([inner, foreign], intoFolder: folder, module: module)
        #expect(records.map(\.kind) == [.moved, .copied])
        #expect(!FileManager.default.fileExists(atPath: inner.path))
        #expect(FileManager.default.fileExists(atPath: foreign.path), "Fremde Datei bleibt am Ort")
        #expect(EventFolderManager.files(inFolder: folder).map(\.lastPathComponent) == ["blatt.pdf", "extern.pdf"])

        // Namenskollision beim erneuten Zuordnen einer gleichnamigen Datei
        let twin = module.appending(path: "VL2/blatt.pdf")
        try touch(twin)
        let second = try EventFolderManager.place([twin], intoFolder: folder, module: module)
        #expect(second.first?.destination.lastPathComponent == "blatt 2.pdf")

        // Dateien, die schon im Ziel liegen, werden ignoriert
        #expect(try EventFolderManager.place([folder.appending(path: "blatt.pdf")], intoFolder: folder, module: module).isEmpty)

        try EventFolderManager.undo(records)
        #expect(FileManager.default.fileExists(atPath: inner.path))
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "blatt.pdf").path))
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "blatt 2.pdf").path))
    }

    @Test func eventsSortByDateWithUndatedLast() {
        let now = Date()
        let late = ModuleEvent(title: "Spät", date: now.addingTimeInterval(1000))
        let early = ModuleEvent(title: "Früh", date: now)
        let none = ModuleEvent(title: "Offen")
        let plan = ModulePlan(moduleNodeID: UUID(), events: [none, late, early])
        #expect(plan.sortedEvents.map(\.title) == ["Früh", "Spät", "Offen"])
    }

    @Test func planDecodesTolerantlyAndRoundTrips() throws {
        let id = UUID()
        let json = #"{"moduleNodeID":"\#(id.uuidString)"}"#
        let decoded = try JSONDecoder().decode(ModulePlan.self, from: Data(json.utf8))
        #expect(decoded.notes.isEmpty && decoded.events.isEmpty)

        var plan = ModulePlan(moduleNodeID: id, notes: "Hallo")
        plan.events = [ModuleEvent(title: "Praktikum", date: Date(timeIntervalSince1970: 1_800_000_000), folderName: "Praktikum")]
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        #expect(try dec.decode(ModulePlan.self, from: enc.encode(plan)) == plan)
    }

    @Test func calendarDraftForCustomEvent() {
        let date = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 20, hour: 9))!
        let timed = ExamEventDraft(title: "Praktikum: Regelungstechnik", date: date, hasTime: true, durationMinutes: 120, location: "Labor")
        #expect(!timed.isAllDay && timed.endDate.timeIntervalSince(timed.startDate) == 7200 && timed.location == "Labor")
        let allDay = ExamEventDraft(title: "Abgabe", date: date, hasTime: false, durationMinutes: nil, location: nil)
        #expect(allDay.isAllDay)
    }
}
