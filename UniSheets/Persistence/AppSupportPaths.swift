import Foundation

/// Zentrale Pfade für alle Nutzerdaten. Nichts davon liegt im Repository.
///
///     ~/Library/Application Support/UniSheets/
///     ├── graph.json          Virtuelles Bubble-Netzwerk
///     ├── bookmarks.json      Security-Scoped Bookmarks (Finder-Verknüpfungen)
///     ├── settings.json       App-Einstellungen
///     ├── Indexes/<id>.json   Analyse-Index pro Modul
///     ├── Progress/<id>.json  Lernfortschritt pro Modul (Themen, Lernkarten, Aufgaben)
///     └── Cache/              Abgeleitete Daten (Thumbnails, OCR-Text), jederzeit löschbar
struct AppSupportPaths: Sendable {
    let base: URL

    var graphFile: URL { base.appending(path: "graph.json") }
    var bookmarksFile: URL { base.appending(path: "bookmarks.json") }
    var settingsFile: URL { base.appending(path: "settings.json") }
    var indexesDirectory: URL { base.appending(path: "Indexes", directoryHint: .isDirectory) }
    var cacheDirectory: URL { base.appending(path: "Cache", directoryHint: .isDirectory) }
    var progressDirectory: URL { base.appending(path: "Progress", directoryHint: .isDirectory) }

    func progressFile(for moduleNodeID: UUID) -> URL {
        progressDirectory.appending(path: "\(moduleNodeID.uuidString).json")
    }

    func indexFile(for moduleNodeID: UUID) -> URL {
        indexesDirectory.appending(path: "\(moduleNodeID.uuidString).json")
    }

    /// Standardort. Die App ist bewusst nicht sandboxed (lokale Installation),
    /// daher zeigt `.applicationSupportDirectory` direkt auf `~/Library/Application Support`.
    static let standard: AppSupportPaths = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support")
        return AppSupportPaths(base: support.appending(path: "UniSheets", directoryHint: .isDirectory))
    }()

    /// Legt die Ordnerstruktur an (idempotent).
    func prepare() throws {
        let fm = FileManager.default
        for dir in [base, indexesDirectory, cacheDirectory, progressDirectory] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }
}
