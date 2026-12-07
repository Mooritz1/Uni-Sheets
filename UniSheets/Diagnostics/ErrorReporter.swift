import AppKit
import Foundation

/// Entfernt alles Persönliche aus Fehlertexten: Pfade, Dateinamen, E-Mail-Adressen, UUIDs, Benutzer-/Modulnamen.
/// Gegenstück zu `src/core/bugreport.ts` der Windows-App – beide Apps erzeugen gleich aufgebaute Berichte.
enum ReportSanitizer {
    static func sanitize(_ input: String, secrets: [String] = []) -> String {
        var text = input
        for secret in secrets where secret.count >= 3 {
            text = text.replacingOccurrences(of: secret, with: "<entfernt>")
        }
        let rules: [(String, String)] = [
            // Pfade bis Zeilenende/Anführungszeichen/Klammer/Doppelpunkt: Ordnernamen dürfen Leerzeichen enthalten.
            (#"[A-Za-z]:[\\/][^\r\n'"“”:*?<>|)\]]*"#, "<pfad>"),
            (#"\\\\[^\r\n'"“”:*?<>|)\]]+"#, "<pfad>"),
            (#"file://[^\r\n'"“”)\]]*"#, "<pfad>"),
            (#"/(?:Users|home|Volumes|var|private|tmp|mnt)/[^\r\n'"“”:)\]]*"#, "<pfad>"),
            (#"„[^“”"\r\n]*[“”"]"#, "„<name>“"),
            (#"“[^”\r\n]*”"#, "“<name>”"),
            (#"[\w.+-]+@[\w-]+\.[\w.-]+"#, "<e-mail>"),
            (#"(?i)\b[\w\- äöüÄÖÜß().]+\.(?:pdf|pptx?|docx?|png|jpe?g|heic|tiff?|webp|gif|bmp|txt|json)\b"#, "<datei>"),
            (#"(?i)\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b"#, "<id>"),
        ]
        for (pattern, replacement) in rules {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return text
    }
}

struct BugReport: Equatable {
    var title: String
    var body: String

    static let issuesURL = "https://github.com/Mooritz1/Uni-Sheets/issues/new"

    static func make(title: String, message: String, logs: [String], version: String, osVersion: String,
                     secrets: [String]) -> BugReport {
        func clean(_ s: String) -> String { ReportSanitizer.sanitize(s, secrets: secrets) }
        let log = logs.suffix(40).map(clean).joined(separator: "\n")
        var parts = [
            "> Anonymer Fehlerbericht – automatisch bereinigt (keine Pfade, Dateinamen, E-Mail-Adressen). Bitte vor dem Absenden kurz prüfen.",
            "",
            "**App:** Uni-Sheets (macOS) \(version)",
            "**System:** macOS \(osVersion)",
            "",
            "### Fehler",
            "```",
            clean(message),
            "```",
        ]
        if !log.isEmpty { parts += ["### Protokoll (letzte Einträge)", "```", log, "```"] }
        return BugReport(title: "[Bug] " + String(clean(title).prefix(90)), body: parts.joined(separator: "\n"))
    }

    /// Vorbefüllte GitHub-Issue-URL; der Text wird gekürzt, damit sie sicher im Browser öffnet.
    func issueURL(maxLength: Int = 7000) -> URL? {
        var text = body
        func make() -> String {
            var c = URLComponents(string: Self.issuesURL)
            c?.queryItems = [URLQueryItem(name: "labels", value: "bug"), URLQueryItem(name: "title", value: title),
                             URLQueryItem(name: "body", value: text)]
            return c?.url?.absoluteString ?? Self.issuesURL
        }
        var url = make()
        while url.count > maxLength, text.count > 200 {
            text = String(text.prefix(Int(Double(text.count) * 0.8))) + "\n…(gekürzt, vollständiger Bericht als Datei speicherbar)"
            url = make()
        }
        return URL(string: url)
    }
}

/// Sammelt Protokollzeilen im Speicher (nichts wird geschrieben oder gesendet) und bietet nach einem Fehler –
/// nur auf Nachfrage – einen anonymen Bericht an: als vorbefülltes GitHub-Ticket oder als lokale Datei.
@MainActor
final class ErrorReporter {
    static let shared = ErrorReporter()
    private var lines: [String] = []
    private var lastOffer: [String: Date] = [:]
    private(set) var isPresenting = false

    func log(_ level: String, _ message: String) {
        lines.append("\(ISO8601DateFormatter().string(from: Date())) \(level) \(message)")
        if lines.count > 300 { lines.removeFirst(lines.count - 300) }
    }

    func makeReport(title: String, message: String, secrets: [String]) -> BugReport {
        let info = ProcessInfo.processInfo
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        return BugReport.make(title: title, message: message, logs: lines, version: version,
                              osVersion: info.operatingSystemVersionString, secrets: secrets)
    }

    /// Fragt nach (höchstens alle 5 Minuten je Fehler) und führt die gewählte Aktion aus.
    func offerReport(title: String, message: String, secrets: [String]) {
        let key = title + String(message.prefix(80))
        if let last = lastOffer[key], Date().timeIntervalSince(last) < 300 { return }
        guard !isPresenting else { return }
        lastOffer[key] = Date()
        isPresenting = true
        defer { isPresenting = false }
        let report = makeReport(title: title, message: message, secrets: secrets)
        let alert = NSAlert()
        alert.messageText = "Anonymen Fehlerbericht erstellen?"
        alert.informativeText = """
        Es werden keine Pfade, Dateinamen, Modulnamen oder E-Mail-Adressen übernommen. \
        Nichts wird automatisch gesendet: Der Bericht öffnet sich als vorbefülltes GitHub-Ticket, das du vor dem Absenden prüfst, \
        oder wird als Datei gespeichert.

        \(report.title)
        """
        alert.addButton(withTitle: "Als GitHub-Ticket öffnen")
        alert.addButton(withTitle: "Als Datei speichern")
        alert.addButton(withTitle: "Nicht senden")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if let url = report.issueURL() { NSWorkspace.shared.open(url) }
        case .alertSecondButtonReturn:
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "Uni-Sheets-Fehlerbericht.md"
            if panel.runModal() == .OK, let url = panel.url {
                try? "# \(report.title)\n\n\(report.body)\n".write(to: url, atomically: true, encoding: .utf8)
            }
        default:
            break
        }
    }
}
