import Foundation
import Testing
@testable import UniSheets

@Suite("Modul-Viewer: Seitenleiste, Stichpunkt-Karte, Klausur-Countdown")
struct ModuleViewerTests {
    // MARK: Hilfen

    private func point(_ text: String, _ kind: KeyPointKind = .keyPoint, page: Int, score: Double = 0.5) -> KeyPoint {
        KeyPoint(text: text, kind: kind, pageIndex: page, score: score)
    }

    private func topic(_ title: String, level: Int = 0, doc: UUID, page: Int, end: Int? = nil,
                       points: [KeyPoint] = [], subtopics: [Topic] = []) -> Topic {
        Topic(title: title, level: level, documentID: doc, pageIndex: page, keyPoints: points,
              subtopics: subtopics, endPageIndex: end)
    }

    private func document(_ path: String, id: UUID = UUID(), title: String = "", pages: Int = 10,
                          keywords: [String] = [], topics: (UUID) -> [Topic] = { _ in [] }) -> IndexedDocument {
        IndexedDocument(id: id, relativePath: path, fileType: .pdf,
                        fingerprint: FileFingerprint(size: 1, modifiedAt: Date(timeIntervalSince1970: 0)),
                        pageCount: pages, title: title, usedOCR: false, keywords: keywords,
                        topics: topics(id), analyzedAt: Date(timeIntervalSince1970: 0))
    }

    /// VL1 mit einer Datei (Themen + Unterthema), VL2 mit zwei Dateien, eine lose Datei ohne Gruppe.
    private func sampleIndex() -> ModuleIndex {
        let vl1 = document("VL1/Sensoren.pdf", title: "Sensoren", keywords: ["Sensor", "Messgröße", "Kalibrierung"]) { id in
            [self.topic("Was ist ein Sensor", doc: id, page: 1, end: 4,
                        points: [self.point("Ein Sensor ist ein Bauteil, das eine physikalische Messgröße erfasst.", .definition, page: 1)],
                        subtopics: [self.topic("Aktive Sensoren", level: 1, doc: id, page: 3, end: 4,
                                               points: [self.point("Benötigen Hilfsenergie", page: 3)])]),
             self.topic("Kalibrierung", doc: id, page: 5, end: 9,
                        points: [self.point("Abgleich mit Referenznormal", page: 6)])]
        }
        let vl2a = document("VL2/Teil A.pdf", title: "Aktoren") { id in
            [self.topic("Elektromotoren", doc: id, page: 0, end: 3)]
        }
        let vl2b = document("VL2/Teil B.pdf", title: "")
        let loose = document("Formelsammlung.pdf", title: "Formelsammlung")
        var index = ModuleIndex(moduleNodeID: UUID(), mode: .structured)
        index.documents = [vl1, vl2a, vl2b, loose]
        index.groups = [LectureGroup(number: 1, title: "Sensorik", documentIDs: [vl1.id]),
                        LectureGroup(number: 2, title: "Aktorik", documentIDs: [vl2a.id, vl2b.id])]
        return index
    }

    // MARK: Seitenleiste

    @Test func singleDocumentLectureShowsTopicsDirectly() throws {
        let sections = ModuleOutline.sections(for: sampleIndex())
        #expect(sections.map(\.title) == ["Sensorik", "Aktorik", ModuleOutline.otherFilesTitle])
        let vl1 = sections[0]
        #expect(vl1.number == 1)
        #expect(vl1.rows.map(\.title) == ["Was ist ein Sensor", "Kalibrierung"])
        #expect(vl1.rows[0].children.map(\.title) == ["Aktive Sensoren"])
        #expect(vl1.rows[0].pageLabel == "S. 2")
    }

    @Test func multiDocumentLectureShowsDocumentRows() throws {
        let sections = ModuleOutline.sections(for: sampleIndex())
        let vl2 = sections[1]
        #expect(vl2.rows.count == 2)
        #expect(vl2.rows.allSatisfy { $0.kind == .document })
        #expect(vl2.rows[0].children.map(\.title) == ["Elektromotoren"])
        // Leerer Titel → Dateiname ohne Endung.
        #expect(vl2.rows[1].title == "Teil B")
    }

    @Test func ungroupedDocumentsLandInOtherFiles() throws {
        let other = try #require(ModuleOutline.sections(for: sampleIndex()).last)
        #expect(other.id == ModuleOutline.otherFilesSectionID)
        // Einzelnes Dokument ohne Themen bleibt als Dokument-Zeile sichtbar.
        #expect(other.rows.map(\.title) == ["Formelsammlung"])
        #expect(other.rows[0].kind == .document)
    }

    @Test func filterMatchesTitlesKeyPointsAndIgnoresAccentsAndCase() throws {
        let index = sampleIndex()
        // Treffer im Unterthema hält die Elternzeile.
        let active = ModuleOutline.sections(for: index, filter: "aktive")
        #expect(active.count == 1)
        #expect(active[0].rows.map(\.title) == ["Was ist ein Sensor"])
        #expect(active[0].rows[0].children.map(\.title) == ["Aktive Sensoren"])
        // Treffer nur im Stichpunkt-Text.
        let reference = ModuleOutline.sections(for: index, filter: "REFERENZNORMAL")
        #expect(reference.first?.rows.map(\.title) == ["Kalibrierung"])
        // Umlaute egal.
        #expect(!ModuleOutline.sections(for: index, filter: "Messgroße").isEmpty)
        // Abschnittstitel passt → ganzer Abschnitt.
        #expect(ModuleOutline.sections(for: index, filter: "aktorik").first?.rows.count == 2)
        #expect(ModuleOutline.sections(for: index, filter: "xyz").isEmpty)
    }

    @Test func documentsAppearOnlyOnceEvenIfGroupedTwice() throws {
        var index = sampleIndex()
        index.groups.append(LectureGroup(number: 3, title: "Doppelt", documentIDs: [index.documents[0].id]))
        let sections = ModuleOutline.sections(for: index)
        #expect(!sections.contains { $0.title == "Doppelt" })
    }

    @Test func topicContainingPagePrefersDeepestAndKeepsCurrentSelection() throws {
        let document = sampleIndex().documents[0]
        let parent = document.topics[0]
        let child = parent.subtopics[0]
        #expect(ModuleOutline.topic(containing: 1, in: document)?.id == parent.id)
        #expect(ModuleOutline.topic(containing: 3, in: document)?.id == child.id)
        // Angeklicktes Oberthema bleibt gewählt, solange seine Seiten sichtbar sind.
        #expect(ModuleOutline.topic(containing: 3, in: document, keeping: parent.id)?.id == parent.id)
        #expect(ModuleOutline.topic(containing: 6, in: document, keeping: parent.id)?.title == "Kalibrierung")
        #expect(ModuleOutline.topic(containing: 0, in: document) == nil)
    }

    // MARK: Stichpunkt-Karte

    @Test func pageRangeAndKeywordsForTopic() throws {
        let document = sampleIndex().documents[0]
        let sensor = document.topics[0]
        #expect(KeyPointCardText.pageRange(for: sensor) == "S. 2–5")
        #expect(KeyPointCardText.pageRange(for: document.topics[0].subtopics[0]) == "S. 4–5")
        #expect(KeyPointCardText.keywords(for: sensor, in: document) == ["Sensor", "Messgröße"])
        #expect(KeyPointCardText.leadPoint(of: sensor)?.hasPrefix("Ein Sensor ist") == true)
    }

    @Test func previewPointsKeepReadingOrder() throws {
        let doc = UUID()
        let t = topic("T", doc: doc, page: 0, points: [
            point("a", page: 0, score: 0.2), point("b", page: 1, score: 0.9),
            point("c", page: 2, score: 0.5), point("d", page: 3, score: 0.8),
            point("Zusammenfassung", .summary, page: 0, score: 1),
        ])
        #expect(KeyPointCardText.previewPoints(of: t).map(\.text) == ["b", "c", "d"])
    }

    // MARK: Klausur-Countdown

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func exam(_ date: Date, hasTime: Bool = true) -> ExamDate {
        ExamDate(date: date, hasTime: hasTime, durationMinutes: nil, location: nil, source: .manual, calendarEventIdentifier: nil)
    }

    @Test func relativeCountdownTexts() {
        let now = date(2026, 12, 5, 23, 0)
        let c = calendar
        #expect(ExamCountdown.relativeText(to: exam(date(2026, 12, 6, 9)), now: now, calendar: c) == "morgen")
        #expect(ExamCountdown.relativeText(to: exam(date(2026, 12, 7, 9)), now: now, calendar: c) == "übermorgen")
        #expect(ExamCountdown.relativeText(to: exam(date(2026, 12, 20, 9)), now: now, calendar: c) == "in 15 Tagen")
        #expect(ExamCountdown.relativeText(to: exam(date(2027, 1, 16)), now: now, calendar: c) == "in 6 Wochen")
        #expect(ExamCountdown.relativeText(to: exam(date(2027, 3, 1)), now: now, calendar: c) == "in 3 Monaten")
        #expect(ExamCountdown.relativeText(to: exam(date(2026, 12, 5, 23, 30)), now: now, calendar: c) == "in 30 min")
        #expect(ExamCountdown.relativeText(to: exam(date(2026, 12, 5), hasTime: false), now: now, calendar: c) == "heute")
        #expect(ExamCountdown.relativeText(to: exam(date(2026, 12, 2, 9)), now: now, calendar: c) == "vor 3 Tagen")
    }

    @Test func urgencyLevels() {
        let now = date(2026, 12, 5, 12)
        let c = calendar
        #expect(ExamCountdown.urgency(of: exam(date(2027, 2, 1, 9)), now: now, calendar: c) == .calm)
        #expect(ExamCountdown.urgency(of: exam(date(2026, 12, 15, 9)), now: now, calendar: c) == .soon)
        #expect(ExamCountdown.urgency(of: exam(date(2026, 12, 7, 9)), now: now, calendar: c) == .imminent)
        #expect(ExamCountdown.urgency(of: exam(date(2026, 12, 5, 9)), now: now, calendar: c) == .past)
        #expect(ExamCountdown.urgency(of: exam(date(2026, 12, 5), hasTime: false), now: now, calendar: c) == .imminent)
    }

    @Test func dateTextShowsYearOnlyWhenDifferent() {
        let now = date(2026, 12, 5, 12)
        let c = calendar
        let thisYear = ExamCountdown.dateText(for: exam(date(2026, 12, 15, 10)), now: now, calendar: c)
        let nextYear = ExamCountdown.dateText(for: exam(date(2027, 2, 12), hasTime: false), now: now, calendar: c)
        #expect(thisYear.contains("15") && thisYear.hasSuffix("10:00") && !thisYear.contains("2026"))
        #expect(nextYear.contains("2027") && !nextYear.contains(":"))
    }

    // MARK: Einstellungen

    @Test @MainActor func moduleViewerSettingsDecodeTolerantly() throws {
        let old = #"{"schemaVersion":1,"appearance":"light"}"#.data(using: .utf8)!
        let settings = try JSONDecoder().decode(AppSettings.self, from: old)
        #expect(settings.moduleShowsKeyPointCard == false)
        #expect(settings.moduleCardFraction == 0.4)
        #expect(settings.moduleSidebarWidth == 290)
        #expect(ModuleView.clampCard(0.9) == 0.65)
        #expect(ModuleView.clampSidebar(100) == 220)
    }
}
