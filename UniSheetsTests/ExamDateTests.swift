import Foundation
import Testing
@testable import UniSheets

@Suite("Klausurtermin: Extraktion & Kalender")
struct ExamDateTests {
    let extractor = ExamDateExtractor()
    /// Feste Referenz: 1. Dezember 2026.
    let reference = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 1))!

    private func components(_ date: Date) -> DateComponents {
        Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    }

    @Test func germanLineWithTimeRangeAndRoom() throws {
        let result = extractor.candidates(in: ["Klausur Regelungstechnik: Mo, 15.02.2027, 10:00–11:30 Uhr, Raum A1.02"],
                                          moduleName: "Regelungstechnik", source: .extractedFromPDF, referenceDate: reference)
        let best = try #require(result.first)
        let c = components(best.examDate.date)
        #expect(c.year == 2027 && c.month == 2 && c.day == 15 && c.hour == 10 && c.minute == 0)
        #expect(best.examDate.hasTime)
        #expect(best.examDate.durationMinutes == 90)
        #expect(best.examDate.location == "Raum A1.02")
        #expect(best.confidence >= 0.8)
    }

    @Test func examPlanPicksRowOfThisModule() throws {
        let plan = [
            "Prüfungsplan Wintersemester 2026/27",
            "Mathematik 2      10.02.2027   08:00   HS 1",
            "Regelungstechnik  15.02.2027   10:00   HS 3",
            "Elektrotechnik    18.02.2027   13:30   HS 2",
        ]
        let best = try #require(extractor.candidates(in: plan, moduleName: "Regelungstechnik", source: .extractedFromImage,
                                                     referenceDate: reference).first)
        let c = components(best.examDate.date)
        #expect(c.day == 15 && c.month == 2 && c.hour == 10)
        #expect(best.examDate.location == "HS 3")
        #expect(best.examDate.source == .extractedFromImage)
    }

    @Test func textualAndEnglishFormats() throws {
        let german = try #require(extractor.candidates(in: ["Die Klausur findet am 12. Februar 2027, 9 Uhr statt."],
                                                       moduleName: "", source: .extractedFromPDF, referenceDate: reference).first)
        #expect(components(german.examDate.date).day == 12 && components(german.examDate.date).hour == 9)

        let english = try #require(extractor.candidates(in: ["Final exam: February 15, 2027 at 2 pm"],
                                                        moduleName: "", source: .extractedFromPDF, referenceDate: reference).first)
        #expect(components(english.examDate.date).day == 15 && components(english.examDate.date).hour == 14)

        let iso = try #require(extractor.candidates(in: ["Prüfung 2027-03-01"], moduleName: "", source: .extractedFromPDF,
                                                    referenceDate: reference).first)
        #expect(components(iso.examDate.date).month == 3 && !iso.examDate.hasTime)
    }

    @Test func missingYearUsesNextOccurrence() throws {
        let best = try #require(extractor.candidates(in: ["Klausur am 15.02. um 10:00 Uhr"], moduleName: "",
                                                     source: .extractedFromPDF, referenceDate: reference).first)
        #expect(components(best.examDate.date).year == 2027)
    }

    @Test func registrationDeadlineIsNotTheExam() throws {
        let lines = ["Anmeldung zur Klausur bis 01.12.2026", "Klausur: 15.02.2027, 10:00 Uhr"]
        let best = try #require(extractor.candidates(in: lines, moduleName: "", source: .extractedFromPDF, referenceDate: reference).first)
        #expect(components(best.examDate.date).day == 15)
        #expect(extractor.confidentCandidate(in: ["Anmeldung zur Klausur bis 01.12.2026"], moduleName: "",
                                             source: .extractedFromPDF, referenceDate: reference) == nil)
    }

    @Test func pastExamsAreNotTakenOver() {
        #expect(extractor.confidentCandidate(in: ["Klausur Alternative Kraftstoffe 05.02.2025, 10:00 Uhr"], moduleName: "Alternative Kraftstoffe",
                                             source: .extractedFromPDF, referenceDate: reference) == nil)
    }

    @Test func testHostNeverUsesRealUserData() {
        #expect(AppSupportPaths.standard.base.path.hasPrefix(FileManager.default.temporaryDirectory.path))
    }

    @Test func invalidDatesAreIgnored() {
        #expect(extractor.findDates(in: "Klausur am 31.02.2027", referenceDate: reference).isEmpty)
        #expect(extractor.findDates(in: "Version 3.14 vom Server", referenceDate: reference).isEmpty)
    }

    @Test func roomNumbersAreNotTimes() {
        #expect(ExamDateExtractor.findTime(in: "Raum A1.02") == nil)
        #expect(ExamDateExtractor.findTime(in: "10.15 - 11.45") == .init(hour: 10, minute: 15, durationMinutes: 90))
    }

    @Test func calendarDraftTimedAndAllDay() {
        let date = Calendar.current.date(from: DateComponents(year: 2027, month: 2, day: 15, hour: 10))!
        let timed = ExamEventDraft(moduleName: "Regelungstechnik",
                                   exam: ExamDate(date: date, hasTime: true, durationMinutes: 120, location: "HS 3", source: .manual))
        #expect(timed.title == "Klausur: Regelungstechnik")
        #expect(!timed.isAllDay)
        #expect(timed.endDate.timeIntervalSince(timed.startDate) == 7200)
        #expect(timed.location == "HS 3")
        #expect(timed.alarmOffsets.contains(-86_400))

        let allDay = ExamEventDraft(moduleName: "Mathe", exam: ExamDate(date: date, hasTime: false, source: .manual))
        #expect(allDay.isAllDay)
        #expect(allDay.startDate == Calendar.current.startOfDay(for: date))
        let defaultDuration = ExamEventDraft(moduleName: "X", exam: ExamDate(date: date, hasTime: true, source: .manual))
        #expect(defaultDuration.endDate.timeIntervalSince(date) == Double(ExamEventDraft.defaultDurationMinutes * 60))
    }

    @Test func topicLookupAndUpdate() {
        let docID = UUID()
        let child = Topic(title: "Kind", level: 1, documentID: docID, pageIndex: 2, keyPoints: [], subtopics: [])
        let parent = Topic(title: "Eltern", level: 0, documentID: docID, pageIndex: 1, keyPoints: [], subtopics: [child])
        var index = ModuleIndex(moduleNodeID: UUID(), mode: .structured)
        index.documents = [IndexedDocument(id: docID, relativePath: "a.pdf", fileType: .pdf,
                                           fingerprint: FileFingerprint(size: 1, modifiedAt: .distantPast), pageCount: 3,
                                           title: "A", usedOCR: false, keywords: [], topics: [parent], analyzedAt: .distantPast)]
        #expect(index.topic(withID: child.id)?.0.title == "Kind")
        index.updateTopic(child.id) { $0.aiExplanation = "Erklärung" }
        #expect(index.topic(withID: child.id)?.0.aiExplanation == "Erklärung")
    }

    @Test func indexWithoutNewFieldsStillDecodes() throws {
        // Ältere Indizes ohne `endPageIndex`/`aiExplanation` müssen weiter lesbar sein.
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"T","level":0,"documentID":"6F9619FF-8B86-D011-B42D-00C04FC964FF","pageIndex":0,"keyPoints":[],"subtopics":[]}"#
        let topic = try JSONDecoder().decode(Topic.self, from: Data(json.utf8))
        #expect(topic.endPageIndex == nil && topic.aiExplanation == nil)
    }
}
