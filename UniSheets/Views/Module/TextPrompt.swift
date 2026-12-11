import AppKit

/// Kleine modale Eingabe- und Bestätigungsdialoge (Titel ändern, Abschnitt anlegen, Entfernen bestätigen).
@MainActor
enum TextPrompt {
    /// Fragt einen Text ab. `nil` = abgebrochen.
    static func ask(title: String, message: String = "", initial: String = "", confirm: String = "Speichern") -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: confirm)
        alert.addButton(withTitle: "Abbrechen")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 290, height: 24))
        field.stringValue = initial
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }

    static func confirm(title: String, message: String, confirm: String, destructive: Bool = false) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = destructive ? .warning : .informational
        let button = alert.addButton(withTitle: confirm)
        if destructive { button.hasDestructiveAction = true }
        alert.addButton(withTitle: "Abbrechen")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Dateiauswahl für Mitschriften (Fotos, Scans, PDF).
    static func pickHandnotes() -> [URL] {
        let panel = NSOpenPanel()
        panel.title = "Handschriftliche Mitschrift importieren"
        panel.message = "Foto, Scan oder PDF deiner Mitschrift wählen."
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.pdf, .image]
        return panel.runModal() == .OK ? panel.urls : []
    }
}
