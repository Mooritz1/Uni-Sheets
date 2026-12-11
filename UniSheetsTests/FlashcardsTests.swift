import Foundation
import Testing
@testable import UniSheets

/// Spiegelt `windows/tests/cards.test.ts`: beide Plattformen müssen dasselbe Ergebnis liefern.
@Suite("Lernkarten (Anki-Verfahren, Import, Qualität)")
struct FlashcardsTests {
    static let t0 = 1_796_810_400_000   // 09.12.2026 10:00 UTC
    static let tz = 0
    static func uid() -> String { UUID().uuidString.lowercased() }

    func base(_ title: String = "Mathe") -> (FlashStore, String) {
        var s = FlashStore()
        let d = s.createDeck(title: title, now: Self.t0, id: Self.uid())
        return (s, d.id)
    }

    func card(_ s: inout FlashStore, _ deck: String, _ front: String = "Frage", _ back: String = "Antwort", at: Int = t0) -> FlashCard {
        s.addNote(NoteInput(deckID: deck, type: .basic, front: front, back: back), now: at, newID: Self.uid)[0]
    }

    let cfg = FlashConfig()

    // MARK: Scheduler

    @Test func goodWalksThroughLearningStepsAndGraduates() {
        var (s, d) = base()
        var c = card(&s, d)
        c = FlashScheduler.answer(c, rating: 3, now: Self.t0, cfg: cfg, tzMin: Self.tz)
        #expect(c.phase == .learning)
        #expect(c.due == Self.t0 + 10 * Flash.minute)
        c = FlashScheduler.answer(c, rating: 3, now: Self.t0 + 10 * Flash.minute, cfg: cfg, tzMin: Self.tz)
        #expect(c.phase == .review)
        #expect(c.interval == 1)
    }

    @Test func easySkipsLearningAndAgainResets() {
        var (s, d) = base()
        let c = card(&s, d)
        let e = FlashScheduler.answer(c, rating: 4, now: Self.t0, cfg: cfg, tzMin: Self.tz)
        #expect(e.phase == .review && e.interval == 4)
        let g = FlashScheduler.answer(c, rating: 3, now: Self.t0, cfg: cfg, tzMin: Self.tz)
        let a = FlashScheduler.answer(g, rating: 1, now: Self.t0, cfg: cfg, tzMin: Self.tz)
        #expect(a.step == 0 && a.due == Self.t0 + Flash.minute)
    }

    @Test func reviewIntervalsEaseAndLapses() {
        var (s, d) = base()
        var c = card(&s, d)
        c.phase = .review; c.interval = 10; c.ease = 2.5; c.due = Self.t0; c.reps = 5
        #expect(FlashScheduler.answer(c, rating: 3, now: Self.t0, cfg: cfg, tzMin: Self.tz).interval == 25)
        let hard = FlashScheduler.answer(c, rating: 2, now: Self.t0, cfg: cfg, tzMin: Self.tz)
        #expect(hard.interval == 12)
        #expect(abs(hard.ease - 2.35) < 0.0001)
        let easy = FlashScheduler.answer(c, rating: 4, now: Self.t0, cfg: cfg, tzMin: Self.tz)
        #expect(easy.interval > 25)
        #expect(abs(easy.ease - 2.65) < 0.0001)
        let again = FlashScheduler.answer(c, rating: 1, now: Self.t0, cfg: cfg, tzMin: Self.tz)
        #expect(again.phase == .relearning && again.lapses == 1)
        #expect(abs(again.ease - 2.3) < 0.0001)
        let back = FlashScheduler.answer(again, rating: 3, now: Self.t0 + 10 * Flash.minute, cfg: cfg, tzMin: Self.tz)
        #expect(back.phase == .review && back.interval == 1)
    }

    @Test func leechGetsSuspendedAndTagged() {
        var (s, d) = base()
        var c = card(&s, d)
        c.phase = .review; c.interval = 5; c.lapses = 7; c.due = Self.t0
        let a = FlashScheduler.answer(c, rating: 1, now: Self.t0, cfg: cfg, tzMin: Self.tz)
        #expect(a.suspended && a.tags.contains("leech"))
    }

    @Test func buttonLabels() {
        var (s, d) = base()
        let c = card(&s, d)
        #expect(FlashScheduler.previewLabels(c, now: Self.t0, cfg: cfg, tzMin: Self.tz) == ["1 Min", "6 Min", "10 Min", "4 T"])
    }

    // MARK: Warteschlange

    @Test func dailyNewLimitUndoAndCounts() {
        var (s, d) = base()
        s.decks[0].config.newPerDay = 2
        for i in 0..<5 { _ = card(&s, d, "F\(i)", "B\(i)", at: Self.t0 + i) }
        #expect(s.counts(d, now: Self.t0, tzMin: Self.tz).new == 2)
        let c1 = s.nextCard(d, now: Self.t0, tzMin: Self.tz)!
        #expect(c1.front == "F0")
        let undo = s.review(c1.id, rating: 3, now: Self.t0, tzMin: Self.tz)!
        let c = s.counts(d, now: Self.t0, tzMin: Self.tz)
        #expect(c.new == 1 && c.learning == 1)
        s.undo(undo)
        #expect(s.counts(d, now: Self.t0, tzMin: Self.tz).new == 2)
        #expect(s.log.isEmpty)
    }

    @Test func learningBeforeNewAndSuspendedSkipped() {
        var (s, d) = base()
        let a = card(&s, d, "A", "a")
        _ = card(&s, d, "B", "b", at: Self.t0 + 1)
        s.review(a.id, rating: 1, now: Self.t0, tzMin: Self.tz)
        #expect(s.nextCard(d, now: Self.t0 + 2 * Flash.minute, tzMin: Self.tz)?.front == "A")
        s.setSuspended(a.noteID, true)
        #expect(s.nextCard(d, now: Self.t0 + 2 * Flash.minute, tzMin: Self.tz)?.front == "B")
    }

    @Test func groupsBundleDecksAndRejectCycles() {
        var s = FlashStore()
        let g = s.createDeck(title: "5. Semester", kind: .group, now: Self.t0, id: Self.uid())
        let m = s.createDeck(title: "Mathe", parentID: g.id, now: Self.t0, id: Self.uid())
        _ = s.addNote(NoteInput(deckID: m.id, type: .basic, front: "x", back: "y"), now: Self.t0, newID: Self.uid)
        #expect(s.counts(g.id, now: Self.t0, tzMin: Self.tz).new == 1)
        #expect(s.deckTree(now: Self.t0, tzMin: Self.tz).first?.children.first?.deck.title == "Mathe")
        #expect(s.addNote(NoteInput(deckID: g.id, type: .basic, front: "x", back: "y"), now: Self.t0, newID: Self.uid).isEmpty)
        #expect(s.moveDeck(g.id, to: m.id) == false)
    }

    // MARK: Lückentext, Notizen, Suche

    @Test func clozeCreatesOneCardPerGapAndRenders() {
        var (s, d) = base()
        let made = s.addNote(NoteInput(deckID: d, type: .cloze, front: "Die {{c1::Lorentzkraft::Kraft}} wirkt auf {{c2::Ladungen}}.", back: ""),
                             now: Self.t0, newID: Self.uid)
        #expect(made.count == 2)
        #expect(Cloze.numbers(made[0].front) == [1, 2])
        let q = FlashStore.render(made[0])
        #expect(Cloze.plain(q.question) == "Die [Kraft] wirkt auf Ladungen.")
        #expect(q.answer.first { $0.kind == .revealed }?.text == "Lorentzkraft")
        #expect(Cloze.plain(FlashStore.render(made[1]).question) == "Die Lorentzkraft wirkt auf […].")
    }

    @Test func reversedAndNoteEditing() {
        var (s, d) = base()
        let made = s.addNote(NoteInput(deckID: d, type: .reversed, front: "Hund", back: "dog", tags: ["a"]), now: Self.t0, newID: Self.uid)
        #expect(FlashStore.render(made[1]).question.first?.text == "dog")
        s.updateNote(made[0].noteID, front: "Katze", back: "cat", now: Self.t0, newID: Self.uid)
        #expect(s.cards.map(\.front) == ["Katze", "Katze"])
        s.updateNote(made[0].noteID, front: "{{c1::x}} {{c2::y}} {{c3::z}}", type: .cloze, now: Self.t0, newID: Self.uid)
        #expect(s.cards.count == 3)
    }

    @Test func searchOperators() {
        var (s, d) = base()
        _ = s.addNote(NoteInput(deckID: d, type: .basic, front: "Integral", back: "Fläche", tags: ["analysis"]), now: Self.t0, newID: Self.uid)
        _ = s.addNote(NoteInput(deckID: d, type: .basic, front: "Matrix", back: "Tabelle", tags: ["lineare"]), now: Self.t0, newID: Self.uid)
        #expect(s.search("integral", now: Self.t0, tzMin: Self.tz).count == 1)
        #expect(s.search("tag:lineare", now: Self.t0, tzMin: Self.tz).count == 1)
        #expect(s.search("deck:mathe is:new -tag:lineare", now: Self.t0, tzMin: Self.tz).count == 1)
        #expect(s.search("is:due", now: Self.t0, tzMin: Self.tz).isEmpty)
    }

    // MARK: Qualität

    @Test func rejectsFigureReferencesAndFragmentsAsTerms() {
        for bad in ["Abb. 1", "Abbildung 2:", "Tab. 3", "Aufgabe 4", "1.2", "Der", "Wir betrachten nun den folgenden Fall genauer hier", "ab"] {
            #expect(!CardQuality.isGoodTerm(bad), "\(bad)")
        }
        for good in ["Lorentzkraft", "Hall-Sensor", "Spannungsteiler", "Operationsverstärker (OPV)"] {
            #expect(CardQuality.isGoodTerm(good), "\(good)")
        }
    }

    @Test func explanationMustBeComplete() {
        #expect(!CardQuality.isGoodExplanation(term: "Sensor", explanation: "Sensor"))
        #expect(!CardQuality.isGoodExplanation(term: "Sensor", explanation: "Abb. 3 zeigt"))
        #expect(CardQuality.isGoodExplanation(term: "Sensor", explanation: "Ein Bauteil, das eine physikalische Größe in ein elektrisches Signal umwandelt."))
    }

    @Test func syncKeepsLearningStateAndDeletedCardsStayGone() {
        var s = FlashStore()
        let src = FlashSource(moduleID: "m1", documentPath: "VL1.pdf", title: "VL1", pageIndex: 2)
        let sg = [CardSuggestion(genKey: "def|sensor", front: "Sensor", back: "Ein Bauteil, das eine Größe in ein Signal umwandelt.", extra: nil, tags: ["Begriff"], source: src),
                  CardSuggestion(genKey: "f|u r i", front: "Formel: Ohmsches Gesetz", back: "U = R · I", extra: "U: Spannung", tags: ["Formel"], source: src)]
        var r = s.syncModuleDeck(moduleID: "m1", title: "Sensorik", parentID: nil, suggestions: sg, now: Self.t0, newID: Self.uid)
        #expect(r.added == 2)
        let c = s.cards.first { $0.front == "Sensor" }!
        s.review(c.id, rating: 3, now: Self.t0, tzMin: Self.tz)
        r = s.syncModuleDeck(moduleID: "m1", title: "Sensorik", parentID: nil, suggestions: sg, now: Self.t0, newID: Self.uid)
        #expect(r.added == 0)
        #expect(s.cards.first { $0.id == c.id }?.reps == 1)
        s.deleteNote(c.noteID)
        r = s.syncModuleDeck(moduleID: "m1", title: "Sensorik", parentID: nil, suggestions: sg, now: Self.t0, newID: Self.uid)
        #expect(r.added == 0)
        #expect(!s.cards.contains { $0.front == "Sensor" })
    }

    // MARK: Import / Export

    @Test func ankiTextWithHeadersTagsHtmlAndCloze() {
        let txt = "#separator:tab\n#html:true\n#tags column:3\nWas ist <b>x</b>?\tEin Wert<br>mit Zeile\tmathe lernen\nDie {{c1::Sonne}} scheint\t\t\nleer\t\t"
        let c = CardIO.parseDelimitedText(txt)
        #expect(c.count == 2)
        #expect(c[0].front == "Was ist x?" && c[0].back == "Ein Wert\nmit Zeile" && c[0].tags == ["mathe", "lernen"])
        #expect(c[1].type == .cloze)
    }

    @Test func csvWithSemicolonAndQuotes() {
        let c = CardIO.parseDelimitedText("\"A; B\";\"C \"\"D\"\"\"\nE;F")
        #expect(c.count == 2)
        #expect(c[0].front == "A; B" && c[0].back == "C \"D\"")
        #expect(c[1].front == "E" && c[1].back == "F")
    }

    @Test func importSkipsDuplicatesAndExportRoundTrips() {
        var (s, d) = base()
        let r = s.importCards(CardIO.parseDelimitedText("A\tB\nC\tD\nA\tX"), into: d, origin: .imported, now: Self.t0, newID: Self.uid)
        #expect(r.added == 2 && r.duplicates == 1)
        #expect(CardIO.parseDelimitedText(CardIO.exportDelimitedText(s, deckID: d)).map(\.front) == ["A", "C"])
    }

    @Test func aiResponseIsReadTolerantly() {
        let resp = "Klar, hier:\n```json\n{\"format\":\"unisheets-cards/1\",\"deck\":\"Sensorik\",\"cards\":[{\"type\":\"basic\",\"front\":\"Was ist X?\",\"back\":\"Y\",\"tags\":[\"a\",\"b\"],\"source\":\"VL1, S. 4\"},{\"type\":\"cloze\",\"text\":\"Der {{c1::Hall}}-Effekt\"},{\"question\":\"Q\",\"answer\":\"A\"},{\"type\":\"basic\",\"front\":\"nur vorn\"}]}\n```\nViel Erfolg"
        let p = CardIO.parseAIResponse(resp)
        #expect(p.deckTitle == "Sensorik" && p.cards.count == 3 && p.skipped == 1)
        #expect(p.cards[0].tags == ["a", "b"] && p.cards[0].sourceText == "VL1, S. 4")
        #expect(CardIO.parseAIResponse("kein json").error != nil)
        #expect(CardIO.parseAIResponse("[{\"front\":\"a\",\"back\":\"b\"}]").cards.count == 1)
    }

    @Test func promptNamesFilesFormatAndTask() {
        let p = CardIO.buildAIPrompt(title: "Sensorik", files: ["VL1.pdf", "VL2.pdf"], count: 40)
        #expect(p.contains("- VL1.pdf") && p.contains("unisheets-cards/1") && p.contains("etwa 40"))
    }

    // MARK: Erinnerungen, Speicher

    @Test func reminderOnlyAtTimeWithDueCardsOncePerDay() {
        var (s, d) = base()
        s.decks[0].config.notify = FlashNotify()
        s.decks[0].config.notify.enabled = true
        _ = card(&s, d)
        #expect(FlashReminders.pending(s, now: Self.t0, tzMin: Self.tz).isEmpty)          // 10:00 < 18:00
        let evening = 1_796_841_000_000 // 09.12.2026 18:30 UTC
        #expect(FlashReminders.pending(s, now: evening, tzMin: Self.tz).map(\.due) == [1])
        FlashReminders.markNotified(&s, deckIDs: [d], now: evening, tzMin: Self.tz)
        #expect(FlashReminders.pending(s, now: evening + 60_000, tzMin: Self.tz).isEmpty)
        #expect(FlashReminders.pending(s, now: evening + Flash.day, tzMin: Self.tz).count == 1)
    }

    @Test func storeRoundTripsAndToleratesMissingFields() throws {
        var (s, d) = base()
        _ = card(&s, d)
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(FlashStore.self, from: data) == s)
        let raw = #"{"decks":[{"id":"d","title":"T"}],"cards":[{"id":"c","deckID":"d","front":"f","back":"b"},{"id":"x","deckID":"weg","front":"f","back":"b"},{"kaputt":true}]}"#
        let loaded = try JSONDecoder().decode(FlashStore.self, from: Data(raw.utf8))
        #expect(loaded.cards.count == 1 && loaded.decks[0].config.newPerDay == 20)
    }
}
