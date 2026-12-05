import Foundation

/// Ein gespeichertes Bookmark auf einen Finder-Ordner oder eine Datei.
struct BookmarkRecord: Codable, Sendable, Hashable {
    var data: Data
    /// Letzter bekannter Pfad – nur zur Anzeige und als Fallback-Hinweis.
    var lastKnownPath: String
    var isDirectory: Bool
    var createdAt: Date
}

enum BookmarkError: Error, LocalizedError {
    case unknownBookmark(UUID)
    case unresolvable(path: String)

    var errorDescription: String? {
        switch self {
        case .unknownBookmark: "Die Finder-Verknüpfung ist nicht mehr bekannt."
        case .unresolvable(let path): "„\(path)“ wurde nicht gefunden. Wurde der Ordner verschoben oder gelöscht?"
        }
    }
}

/// Verwaltet alle Bookmarks. Gespeichert in `bookmarks.json`.
///
/// Die App läuft standardmäßig ohne Sandbox (lokale Installation). Bookmarks werden trotzdem mit
/// `.withSecurityScope` erzeugt, sobald die App sandboxed läuft – so funktioniert derselbe Code
/// unverändert, falls die Sandbox später (z. B. für den App Store) aktiviert wird.
struct BookmarkRegistry: Codable, Sendable, Equatable {
    private(set) var records: [UUID: BookmarkRecord] = [:]

    static var isSandboxed: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    private static var creationOptions: URL.BookmarkCreationOptions {
        isSandboxed ? [.withSecurityScope] : []
    }

    private static var resolutionOptions: URL.BookmarkResolutionOptions {
        isSandboxed ? [.withSecurityScope, .withoutUI] : [.withoutUI]
    }

    /// Legt ein Bookmark an oder liefert die ID eines bestehenden Bookmarks auf denselben Pfad.
    mutating func register(_ url: URL) throws -> UUID {
        let standardized = url.standardizedFileURL
        if let existing = records.first(where: { $0.value.lastKnownPath == standardized.path(percentEncoded: false) }) {
            return existing.key
        }
        let isDirectory = (try? standardized.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        let data = try standardized.bookmarkData(options: Self.creationOptions,
                                                 includingResourceValuesForKeys: nil,
                                                 relativeTo: nil)
        let id = UUID()
        records[id] = BookmarkRecord(data: data,
                                     lastKnownPath: standardized.path(percentEncoded: false),
                                     isDirectory: isDirectory,
                                     createdAt: .now)
        return id
    }

    mutating func remove(_ id: UUID) {
        records[id] = nil
    }

    /// Löst ein Bookmark auf. Veraltete („stale“) Bookmarks werden automatisch erneuert.
    mutating func resolve(_ id: UUID) throws -> URL {
        guard var record = records[id] else { throw BookmarkError.unknownBookmark(id) }
        var isStale = false
        let url: URL
        do {
            url = try URL(resolvingBookmarkData: record.data,
                          options: Self.resolutionOptions,
                          relativeTo: nil,
                          bookmarkDataIsStale: &isStale)
        } catch {
            throw BookmarkError.unresolvable(path: record.lastKnownPath)
        }
        if isStale, let refreshed = try? url.bookmarkData(options: Self.creationOptions,
                                                          includingResourceValuesForKeys: nil,
                                                          relativeTo: nil) {
            record.data = refreshed
        }
        record.lastKnownPath = url.path(percentEncoded: false)
        records[id] = record
        return url
    }

    func displayPath(for id: UUID) -> String? {
        records[id]?.lastKnownPath
    }
}

/// Hält den Security-Scope eines URLs offen, solange die Instanz lebt.
/// Ohne Sandbox ist `startAccessing…` ein No-op und liefert `false` – das ist korrekt.
final class SecurityScopedAccess: @unchecked Sendable {
    let url: URL
    private let didStart: Bool

    init(_ url: URL) {
        self.url = url
        self.didStart = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if didStart { url.stopAccessingSecurityScopedResource() }
    }
}
