import Foundation
import Testing
@testable import UniSheets

/// Sparsamer Nachtlauf: Zwischenstand, Aufgeben nach Fehlern, Wachbleiben und Deckel. Spiegelt `windows/tests/night-economy.test.ts`;
/// der Ablauf mit einem Modell steht in `AIPowerTests`.
@MainActor
struct NightEconomyTests {
    private func withPaths(_ body: @MainActor (AppSupportPaths) throws -> Void) throws {
        let base = try TestDocuments.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        try body(AppSupportPaths(base: base))
    }

    private func document(hash: String? = "aa") -> IndexedDocument {
        var d = IndexedDocument(relativePath: "VL1.pdf", fileType: .pdf, fingerprint: FileFingerprint(size: 1, modifiedAt: .distantPast),
                                pageCount: 10, title: "VL1", usedOCR: false, keywords: [], topics: [], analyzedAt: .distantPast)
        d.contentHash = hash
        d.notes = .empty
        return d
    }

    @Test func journalResumesOnlyForSameContent() throws {
        try withPaths { paths in
            var doc = document()
            let first = ReplyJournal(paths: paths, document: doc)
            first.store("Antwort 1", for: "a")
            first.store("Antwort 2", for: "b")
            #expect(ReplyJournal(paths: paths, document: doc).reply(for: "a") == "Antwort 1")
            // Gescheiterte Verarbeitung: nur die letzte Antwort wird neu angefragt.
            first.dropLast()
            let second = ReplyJournal(paths: paths, document: doc)
            #expect(second.reply(for: "a") == "Antwort 1" && second.reply(for: "b") == nil)
            second.dropLast() // zuletzt nichts geliefert
            #expect(second.reply(for: "a") == "Antwort 1")
            doc.contentHash = "bb"
            #expect(ReplyJournal(paths: paths, document: doc).reply(for: "a") == nil)
            ReplyJournal.remove(paths, doc.id)
            #expect(!FileManager.default.fileExists(atPath: ReplyJournal.file(paths, doc.id).path))
        }
    }

    @Test func journalKeyIgnoresTheDateButNotTheModel() {
        func key(_ day: String, _ change: (inout LocalAISettings, inout AIChatRequest) -> Void = { _, _ in }) -> String {
            var s = LocalAISettings(), r = AIChatRequest(system: "S", prompt: "Heute ist der \(day) (JJJJ-MM-TT). Text")
            s.model = "klein"
            change(&s, &r)
            return ReplyJournal.key(r, settings: s)
        }
        #expect(key("2026-12-28") == key("2026-12-29"))
        #expect(key("2026-12-28") != key("2026-12-28") { s, _ in s.model = "gross" })
        #expect(key("2026-12-28") != key("2026-12-28") { s, _ in s.preset = .thorough })
        #expect(key("2026-12-28") != key("2026-12-28") { _, r in r.prompt += "!" })
        #expect(key("2026-12-28") != key("2026-12-28") { _, r in r.maxTokens = 5 })
    }

    @Test func givesUpAfterMaxFailures() {
        var doc = document()
        #expect(!LocalAIRefinement.hasGivenUp(doc))
        doc.notes?.aiFailures = 2
        #expect(!LocalAIRefinement.hasGivenUp(doc))
        doc.notes?.aiFailures = LocalAIRefinement.maxFailures
        #expect(LocalAIRefinement.hasGivenUp(doc))
        #expect(LocalAIRefinement.clear(doc).notes?.aiFailures == nil)
    }

    @Test func knowledgeStateChangesWithMaterialAndFile() throws {
        try withPaths { paths in
            let state = KnowledgeState(paths: paths), a = UUID(), b = UUID()
            #expect(!state.isCurrent(a, material: "x", fileExists: true))
            state.save(a, material: "x", fileExists: true)
            state.save(b, material: "y", fileExists: false)
            #expect(state.isCurrent(a, material: "x", fileExists: true) && state.isCurrent(b, material: "y", fileExists: false))
            #expect(!state.isCurrent(a, material: "neu", fileExists: true) && !state.isCurrent(a, material: "x", fileExists: false))
        }
    }

    @Test func dayFilesStayUntouchedByDefault() throws {
        #expect(!AISchedule().improveDayFiles)
        // Früher von selbst eingeschaltet und mitgespeichert: zählt nicht mehr.
        let old = Data(#"{"enabled":true,"upgradeToNightModel":true}"#.utf8)
        #expect(try JSONDecoder().decode(AISchedule.self, from: old).improveDayFiles == false)
    }

    @Test func startsSoonWithinSixHours() throws {
        var s = AISchedule()
        s.enabled = true
        func at(_ hour: Int, _ minute: Int = 0) throws -> Date {
            try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: hour, minute: minute)))
        }
        #expect(try !s.startsSoon(after: at(18, 59)))
        #expect(try s.startsSoon(after: at(19)))
        s.enabled = false
        #expect(try !s.startsSoon(after: at(23)))
    }

    @Test func lidIsRestoredEvenAfterACrash() throws {
        final class Calls { var values: [Bool] = []; var works = true }
        try withPaths { paths in
            let calls = Calls()
            @MainActor func make() -> LidSleep { LidSleep(paths: paths, setDisabled: { calls.values.append($0); return calls.works }) }
            make().release()
            #expect(calls.values.isEmpty) // nie umgelegt: nichts anfassen
            let lid = make()
            lid.hold()
            lid.hold()
            #expect(calls.values == [true, true] && lid.isHeld)
            // Neuer Start nach einem Absturz.
            make().release()
            #expect(calls.values == [true, true, false] && !lid.isHeld)
            calls.works = false
            lid.hold()
            #expect(!lid.isHeld)
        }
    }
}
