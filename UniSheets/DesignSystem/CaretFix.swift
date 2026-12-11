import AppKit

/// Cursor-Fehler beim Schreiben (Eingabemarke manchmal unsichtbar, nach einem Leerzeichen erst nach dem nächsten
/// Zeichen wieder sichtbar): Die Akzentfarbe „Monochrom“ ist `.primary` (dynamisch, teiltransparent), die der
/// Textcursor auf Glasflächen übernimmt und die dort verschwindet. Wir setzen für jedes Textfeld eine feste,
/// deckende Cursorfarbe passend zum Erscheinungsbild und zeichnen die Marke bei jeder Auswahländerung neu.
@MainActor
enum CaretFix {
    private static var observer: NSObjectProtocol?

    static func install() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification, object: nil, queue: .main) { note in
            guard let textView = note.object as? NSTextView else { return }
            MainActor.assumeIsolated { apply(to: textView) }
        }
    }

    static func apply(to textView: NSTextView) {
        guard textView.isEditable else { return }
        let dark = textView.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let color: NSColor = dark ? .white : .black
        if textView.insertionPointColor != color { textView.insertionPointColor = color }
        if textView.selectedRange().length == 0 { textView.setNeedsDisplay(textView.visibleRect) }
    }

    /// Farbe für Tests.
    static func caretColor(dark: Bool) -> NSColor { dark ? .white : .black }
}
