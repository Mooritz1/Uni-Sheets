import Foundation

/// Zentrale Pfade für alle Nutzerdaten. Nichts davon liegt im Repository.
///
///     ~/Library/Application Support/UniSheets/
///     ├── graph.json          Virtuelles Bubble-Netzwerk
///     ├── bookmarks.json      Security-Scoped Bookmarks (Finder-Verknüpfungen)
///     ├── settings.json       App-Einstellungen
///     ├── flashcards.json     Lernkarten (Stapel, Karten, Wiederholungen)
///     ├── detached.json       Gemerkte IDs getrennter Uni-Ordner
///     ├── Indexes/<id>.json   Analyse-Index pro Modul
///     ├── Progress/<id>.json  Lernfortschritt pro Modul (Themen, Lernkarten, Aufgaben)
///     ├── Plans/<id>.json     Eigene Notizen + Termine pro Modul
///     ├── Annotations/<id>.json  Eigene Titel, Lesezeichen, Markierungen, Kommentare, Mitschrift-Verweise pro Modul
///     ├── Handnotes/<id>/     Importierte handschriftliche Mitschriften (Kopien) pro Modul
///     └── Cache/              Abgeleitete Daten (Thumbnails, OCR-Text), jederzeit löschbar
struct AppSupportPaths: Sendable {
    let base: URL

    var graphFile: URL { base.appending(path: "graph.json") }
    var bookmarksFile: URL { base.appending(path: "bookmarks.json") }
    var settingsFile: URL { base.appending(path: "settings.json") }
    /// Lernkarten (Stapel, Karten, Wiederholungsprotokoll); gleiches Format wie `windows/src/core/cards`.
    var flashcardsFile: URL { base.appending(path: "flashcards.json") }
    /// Lesezeichen des Modul-Viewers (`{ "version": 1, "items": [...] }`, siehe PROGRESS.md › Übergaben).
    var marksFile: URL { base.appending(path: "marks.json") }
    /// Gemerkte Bubble-IDs getrennter Uni-Ordner (`DetachedFolders`).
    var detachedFile: URL { base.appending(path: "detached.json") }
    var indexesDirectory: URL { base.appending(path: "Indexes", directoryHint: .isDirectory) }
    var cacheDirectory: URL { base.appending(path: "Cache", directoryHint: .isDirectory) }
    var progressDirectory: URL { base.appending(path: "Progress", directoryHint: .isDirectory) }

    var plansDirectory: URL { base.appending(path: "Plans", directoryHint: .isDirectory) }

    var annotationsDirectory: URL { base.appending(path: "Annotations", directoryHint: .isDirectory) }
    var handnotesDirectory: URL { base.appending(path: "Handnotes", directoryHint: .isDirectory) }

    /// Kleingeschrieben, damit Dateien zwischen macOS und Windows übertragbar bleiben.
    func annotationsFile(for moduleNodeID: UUID) -> URL {
        annotationsDirectory.appending(path: "\(moduleNodeID.uuidString.lowercased()).json")
    }

    func handnotesDirectory(for moduleNodeID: UUID) -> URL {
        handnotesDirectory.appending(path: moduleNodeID.uuidString.lowercased(), directoryHint: .isDirectory)
    }

    func planFile(for moduleNodeID: UUID) -> URL {
        plansDirectory.appending(path: "\(moduleNodeID.uuidString).json")
    }

    func progressFile(for moduleNodeID: UUID) -> URL {
        progressDirectory.appending(path: "\(moduleNodeID.uuidString).json")
    }

    func indexFile(for moduleNodeID: UUID) -> URL {
        indexesDirectory.appending(path: "\(moduleNodeID.uuidString).json")
    }

    /// Standardort. Die App ist bewusst nicht sandboxed (lokale Installation),
    /// daher zeigt `.applicationSupportDirectory` direkt auf `~/Library/Application Support`.
    /// Testläufe starten die App als Träger: Sie bekommt dann einen leeren Temp-Ordner statt der echten Nutzerdaten.
    static let standard: AppSupportPaths = {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return AppSupportPaths(base: FileManager.default.temporaryDirectory.appending(path: "UniSheets-Test-\(UUID().uuidString)", directoryHint: .isDirectory))
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support")
        return AppSupportPaths(base: support.appending(path: "UniSheets", directoryHint: .isDirectory))
    }()

    /// Legt die Ordnerstruktur an (idempotent).
    func prepare() throws {
        let fm = FileManager.default
        for dir in [base, indexesDirectory, cacheDirectory, progressDirectory, plansDirectory, annotationsDirectory, handnotesDirectory] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }
}
