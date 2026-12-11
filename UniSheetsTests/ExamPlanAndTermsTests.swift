import Foundation
import Testing
@testable import UniSheets

/// Klausurplan im Semesterordner (Tabelle, auch zerfallen in Zellen) und Filter für Pseudo-Begriffe wie „Abb. 1“.
/// Spiegel von `windows/tests/exam-terms.test.ts` – beide Seiten müssen dasselbe Ergebnis liefern.
@Suite("Klausurplan & Begriffsfilter")
struct ExamPlanAndTermsTests {
    let extractor = ExamDateExtractor()
    let reference = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 9))!

    private func parts(_ date: Date) -> [Int] {
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return [c.year!, c.month!, c.day!, c.hour!, c.minute!]
    }

    private let rowPlan = [
        "Klausurplan Wintersemester 2026/27",
        "Modul  Datum  Zeit  Raum",
        "Regelungstechnik  09.02.2027  09:00 - 11:00  HS 1",
        "Fahrzeugelektrik und Elektronik  12.02.2027  14:00 - 16:00  Raum A101",
        "Thermodynamik  15.02.2027  10:00  HS 2",
    ]

    @Test func planRowOfThisModuleWithoutKeywordInRow() throws {
        let best = try #require(extractor.confidentCandidate(in: rowPlan, moduleName: "Fahrzeugelektrik und Elektronik",
                                                             source: .extractedFromPDF, referenceDate: reference, planFile: true))
        #expect(parts(best.examDate.date) == [2027, 2, 12, 14, 0])
        #expect(best.examDate.durationMinutes == 120)
        #expect(best.examDate.location == "Raum A101")
    }

    @Test func otherModulesDateIsNotTaken() {
        #expect(extractor.confidentCandidate(in: rowPlan, moduleName: "Maschinenelemente", source: .extractedFromPDF,
                                             referenceDate: reference, planFile: true) == nil)
    }

    @Test func tableCellsOnSeparateLinesAreReassembled() throws {
        let cells = ["Regelungstechnik", "09.02.2027", "09:00", "HS 1", "Fahrzeugelektrik/-elektronik", "12.02.2027", "14:00",
                     "Raum A101", "Thermodynamik", "15.02.2027", "10:00", "HS 2"]
        let best = try #require(extractor.confidentCandidate(in: cells, moduleName: "Fahrzeugelektrik und Elektronik",
                                                             source: .extractedFromImage, referenceDate: reference, planFile: true))
        #expect(parts(best.examDate.date) == [2027, 2, 12, 14, 0])
    }

    @Test func initialsAndHyphenation() {
        #expect(extractor.confidentCandidate(in: ["FE  12.02.2027  14:00"], moduleName: "Fahrzeugelektrik und Elektronik",
                                             source: .extractedFromPDF, referenceDate: reference, planFile: true) != nil)
        #expect(extractor.confidentCandidate(in: ["Fahrzeug-elektrik  12.02.2027  14:00"], moduleName: "Fahrzeugelektrik",
                                             source: .extractedFromPDF, referenceDate: reference, planFile: true) != nil)
    }

    @Test func firstSittingBeatsRetake() throws {
        let result = extractor.candidates(in: ["Regelungstechnik Klausur 09.02.2027 09:00", "Regelungstechnik Wiederholungsklausur 20.03.2027 09:00"],
                                          moduleName: "Regelungstechnik", source: .extractedFromPDF, referenceDate: reference, planFile: true)
        #expect(parts(try #require(result.first).examDate.date).prefix(3) == [2027, 2, 9])
    }

    @Test func deadlinesAndPlanNames() {
        #expect(extractor.confidentCandidate(in: ["Anmeldefrist Klausur Regelungstechnik 15.01.2027"], moduleName: "Regelungstechnik",
                                             source: .extractedFromPDF, referenceDate: reference) == nil)
        #expect(ExamDateExtractor.isExamPlanName("Klausurplan WS26.pdf"))
        #expect(ExamDateExtractor.isExamPlanName("Prüfungstermine.png"))
        #expect(!ExamDateExtractor.isExamPlanName("Vorlesung 3.pdf"))
    }

    @Test func referencesAndLabelsAreNoTerms() {
        for term in ["Abb.1", "Abb. 1", "Abbildung 2.3", "Tab. 4", "Tabelle 2", "Folie 5", "Beispiel 3", "Aufgabe 2", "Hinweis", "Quelle", "1.2", "II", "www.uni.de"] {
            #expect(TermNoise.isNoiseTerm(term), "\(term)")
        }
        for term in ["Drehmoment", "PID-Regler", "Kalman-Filter", "CAN-Bus", "Zweitakt-Motor"] {
            #expect(!TermNoise.isNoiseTerm(term), "\(term)")
        }
    }

    @Test func captionsAreNoDefinitions() {
        let caption = "Abb. 1: Schaltplan der Zündanlage mit Hochspannungsverteiler"
        #expect(TermNoise.isCaptionLine(caption))
        #expect(!KeyPointClassifier.isDefinition(caption))
        #expect(DefinitionExtractor.entry(from: caption) == nil)
        #expect(!KeyPointClassifier.isDefinition("Beispiel 3: Berechnung des Drehmoments bei Volllast"))
        #expect(DefinitionExtractor.entry(from: "Hinweis: Dieser Wert gilt nur bei Nennbetrieb des Motors") == nil)
        #expect(KeyPointClassifier.isDefinition("Definition: Eine Regelstrecke ist der zu regelnde Teil der Anlage."))
        #expect(DefinitionExtractor.entry(from: "Drehmoment: Produkt aus Kraft und Hebelarm bei der Rotation")?.term == "Drehmoment")
    }
}
