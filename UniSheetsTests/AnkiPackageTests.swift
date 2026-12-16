import Foundation
import Testing
@testable import UniSheets

@Suite("Anki-Paket (.apkg)")
struct AnkiPackageTests {
    @Test("Bilder werden Platzhalter, Ton entfällt")
    func clean() {
        #expect(AnkiPackage.cleanField("Skizze<br><img src=\"a%20b.png\"> [sound:x.mp3]") == "Skizze\n [Bild: a b.png]")
    }

    @Test("Notizen werden zu Karten")
    func notes() {
        let r = AnkiPackage.cards(from: [
            ("Frage?\u{1F}Antwort", "Mathe Analysis"),
            ("Die {{c1::Ableitung}} von x²\u{1F}Extra", ""),
            ("<img src=\"b.jpg\">\u{1F}Bild", ""),
            ("\u{1F}nur Rückseite", ""),
        ])
        #expect(r.cards.map(\.type) == [.basic, .cloze, .basic])
        #expect(r.cards[0].tags == ["Mathe", "Analysis"])
        #expect(r.cards[1].extra == "Extra")
        #expect(r.withMedia == 1)
        #expect(r.skipped == 1)
    }
}
