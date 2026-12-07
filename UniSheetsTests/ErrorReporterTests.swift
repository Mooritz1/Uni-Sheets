import Foundation
import Testing
@testable import UniSheets

@Suite("Anonyme Fehlerberichte")
struct ErrorReporterTests {
    @Test func sanitizerRemovesPersonalData() {
        let raw = "Fehler in /Users/moritz/Uni/Köln Studium/Skript_Mathe.pdf von mail@beispiel.de id 123e4567-e89b-12d3-a456-426614174000 Modul Regelungstechnik"
        let clean = ReportSanitizer.sanitize(raw, secrets: ["Regelungstechnik", "moritz"])
        for forbidden in ["moritz", "Köln", "Skript", ".pdf", "@beispiel", "123e4567", "Regelungstechnik"] {
            #expect(!clean.contains(forbidden), "\(forbidden) darf nicht im Bericht stehen")
        }
        #expect(clean.contains("<pfad>"))
    }

    @Test func reportIsAnonymousAndUrlIsShort() throws {
        let logs = (0..<60).map { "ERROR Datei /Users/jemand/Doc\($0).pdf fehlt" }
        let report = BugReport.make(title: "Boom in /Users/geheim/a.pdf", message: String(repeating: "x", count: 20_000), logs: logs,
                                    version: "1.0", osVersion: "15", secrets: [])
        #expect(!report.title.contains("geheim"))
        #expect(!report.body.contains("jemand"))
        let url = try #require(report.issueURL())
        #expect(url.absoluteString.count <= 7200)
        #expect(url.absoluteString.hasPrefix("https://github.com/Mooritz1/Uni-Sheets/issues/new"))
    }

    @Test func settingsDecodeToleratesMissingReportFlag() throws {
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(decoded.askToReportErrors)
    }
}
