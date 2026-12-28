import CryptoKit
import Foundation
import Synchronization

/// Zwischenstand der KI-Auswertung: Antworten einer noch nicht fertigen Datei, damit ein unterbrochener Lauf an derselben
/// Stelle weitermacht statt von vorn. Liegt in `Cache/KI/<Dokument-ID>.json` und verschwindet, sobald die Datei fertig ist.
/// Spiegel: `windows/src/main/reply-journal.ts`.
final class ReplyJournal: Sendable {
    private struct Entry: Codable {
        /// Dateiinhalt, für den die Antworten gelten.
        var source: String
        var replies: [String: String] = [:]
    }
    private struct State {
        var entry: Entry
        /// Zuletzt gelieferte Antwort: Scheitert ihre Verarbeitung, darf sie nicht wiederkommen.
        var last: String?
    }

    private let url: URL
    private let state: Mutex<State>

    init(paths: AppSupportPaths, document: IndexedDocument) {
        let print = document.fingerprint
        let source = document.contentHash ?? "\(print.size)|\(print.modifiedAt.timeIntervalSince1970)"
        let file = Self.file(paths, document.id)
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Entry.self, from: $0) }
        url = file
        state = Mutex(State(entry: saved?.source == source ? saved! : Entry(source: source), last: nil))
    }

    static func directory(_ paths: AppSupportPaths) -> URL { paths.cacheDirectory.appending(path: "KI", directoryHint: .isDirectory) }
    static func file(_ paths: AppSupportPaths, _ documentID: UUID) -> URL { directory(paths).appending(path: "\(documentID.uuidString).json") }
    static func remove(_ paths: AppSupportPaths, _ documentID: UUID) { try? FileManager.default.removeItem(at: file(paths, documentID)) }

    static func hash(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }

    /// Kennung einer Anfrage. Das Tagesdatum im Prompt zählt nicht mit: Ein Nachtlauf geht über Mitternacht.
    static func key(_ r: AIChatRequest, settings: LocalAISettings) -> String {
        let prompt = r.prompt.replacingOccurrences(of: #"Heute ist der \d{4}-\d\d-\d\d"#, with: "", options: .regularExpression)
        let parts = [settings.model, String(describing: settings.tuning), r.system, prompt, r.schema ?? "",
                     r.maxTokens.map(String.init) ?? "", String(r.temperature), String(r.images.count)]
        return hash(parts.joined(separator: "\u{1F}"))
    }

    func reply(for key: String) -> String? {
        state.withLock { s in
            let hit = s.entry.replies[key]
            s.last = hit == nil ? nil : key
            return hit
        }
    }

    func store(_ reply: String, for key: String) {
        state.withLock { s in
            s.last = key
            s.entry.replies[key] = reply
            write(s.entry)
        }
    }

    /// Auswertung gescheitert: die letzte Antwort beim nächsten Versuch neu anfragen.
    func dropLast() {
        state.withLock { s in
            guard let last = s.last else { return }
            s.entry.replies[last] = nil
            s.last = nil
            write(s.entry)
        }
    }

    private func write(_ entry: Entry) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(entry).write(to: url, options: .atomic)
    }
}

/// Stand der Auswertungen, aus dem das Modul-Wissen zuletzt entstand (Prüfsumme je Modul). Ohne Änderung bleibt es liegen.
struct KnowledgeState {
    let file: URL

    init(paths: AppSupportPaths) { file = ReplyJournal.directory(paths).appending(path: "modul-wissen.json") }

    private func load() -> [String: String] {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    /// Gelöschte `Modul.md` zählt als Änderung; fand die KI für ein Modul ohne Datei nichts, bleibt es dabei.
    private static func state(_ material: String, fileExists: Bool) -> String { ReplyJournal.hash(material) + (fileExists ? "" : "-") }

    func isCurrent(_ moduleID: UUID, material: String, fileExists: Bool) -> Bool {
        load()[moduleID.uuidString] == Self.state(material, fileExists: fileExists)
    }

    func save(_ moduleID: UUID, material: String, fileExists: Bool) {
        var all = load()
        all[moduleID.uuidString] = Self.state(material, fileExists: fileExists)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(all).write(to: file, options: .atomic)
    }
}
