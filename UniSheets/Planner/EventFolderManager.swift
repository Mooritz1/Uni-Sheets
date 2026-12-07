import Foundation

/// Datei-Operationen für Termin-Ordner (rein dateisystembasiert, ohne UI – testbar).
struct EventFolderManager: Sendable {
    /// Eine verschobene bzw. kopierte Datei, damit sich die Aktion rückgängig machen lässt.
    struct Record: Sendable, Equatable {
        enum Kind: Sendable { case moved, copied }
        var source: URL
        var destination: URL
        var kind: Kind
    }

    enum FolderError: LocalizedError {
        case emptyName
        case outsideModule
        var errorDescription: String? {
            switch self {
            case .emptyName: "Der Titel darf nicht leer sein."
            case .outsideModule: "Der Ordner liegt nicht im Modul."
            }
        }
    }

    /// Entfernt Zeichen, die in Ordnernamen Probleme machen (`/`, `:`, Steuerzeichen, führende Punkte).
    static func sanitizedFolderName(_ title: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        var name = title.unicodeScalars.map { forbidden.contains($0) ? " " : Character($0) }
            .map(String.init).joined()
        name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        while name.hasPrefix(".") { name.removeFirst() }
        return String(name.prefix(80)).trimmingCharacters(in: .whitespaces)
    }

    /// Hängt „ 2“, „ 3“ … an, bis der Name in `directory` frei ist.
    static func uniqueName(_ base: String, in directory: URL, isDirectory: Bool = false, fileManager fm: FileManager = .default) -> String {
        func free(_ name: String) -> Bool { !fm.fileExists(atPath: directory.appending(path: name).path(percentEncoded: false)) }
        if free(base) { return base }
        let url = URL(fileURLWithPath: base)
        let ext = url.pathExtension
        let stem = isDirectory || ext.isEmpty ? base : url.deletingPathExtension().lastPathComponent
        var n = 2
        while true {
            let candidate = (isDirectory || ext.isEmpty) ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
            if free(candidate) { return candidate }
            n += 1
        }
    }

    /// Legt `<module>/<Titel>` an (bei Namenskollision mit Suffix) und liefert den Ordnernamen.
    static func createFolder(titled title: String, in module: URL, fileManager fm: FileManager = .default) throws -> String {
        let clean = sanitizedFolderName(title)
        guard !clean.isEmpty else { throw FolderError.emptyName }
        let name = uniqueName(clean, in: module, isDirectory: true, fileManager: fm)
        try fm.createDirectory(at: module.appending(path: name, directoryHint: .isDirectory), withIntermediateDirectories: false)
        return name
    }

    /// Benennt den Ordner passend zum neuen Titel um. Liefert den (neuen) Ordnernamen.
    static func renameFolder(_ current: String, toTitle title: String, in module: URL, fileManager fm: FileManager = .default) throws -> String {
        let clean = sanitizedFolderName(title)
        guard !clean.isEmpty, clean != current else { return current }
        let source = module.appending(path: current, directoryHint: .isDirectory)
        guard fm.fileExists(atPath: source.path(percentEncoded: false)) else { return current }
        let name = uniqueName(clean, in: module, isDirectory: true, fileManager: fm)
        try fm.moveItem(at: source, to: module.appending(path: name, directoryHint: .isDirectory))
        return name
    }

    /// Dateien im Termin-Ordner (nur direkt enthaltene, ohne versteckte).
    static func files(inFolder folder: URL, fileManager fm: FileManager = .default) -> [URL] {
        let items = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey],
                                                  options: [.skipsHiddenFiles])) ?? []
        return items.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Ordnet Dateien dem Termin zu: Dateien **innerhalb** des Moduls werden verschoben,
    /// Dateien von **außerhalb** werden kopiert (Fremdes wird nie aus seinem Ort entfernt).
    static func place(_ sources: [URL], intoFolder folder: URL, module: URL, fileManager fm: FileManager = .default) throws -> [Record] {
        var records: [Record] = []
        func normalized(_ url: URL) -> String {
            var path = url.standardizedFileURL.path(percentEncoded: false)
            while path.count > 1, path.hasSuffix("/") { path.removeLast() }
            return path
        }
        let modulePath = normalized(module)
        let folderPath = normalized(folder)
        for source in sources {
            let std = source.standardizedFileURL
            let path = normalized(std)
            // Schon im Zielordner oder der Ordner selbst bzw. ein Elternordner → überspringen.
            if path.hasPrefix(folderPath + "/") || path == folderPath || folderPath.hasPrefix(path + "/") { continue }
            let inside = path.hasPrefix(modulePath + "/")
            var isDir: ObjCBool = false
            fm.fileExists(atPath: path, isDirectory: &isDir)
            let name = uniqueName(std.lastPathComponent, in: folder, isDirectory: isDir.boolValue, fileManager: fm)
            let destination = folder.appending(path: name, directoryHint: isDir.boolValue ? .isDirectory : .notDirectory)
            if inside {
                try fm.moveItem(at: std, to: destination)
                records.append(Record(source: std, destination: destination, kind: .moved))
            } else {
                try fm.copyItem(at: std, to: destination)
                records.append(Record(source: std, destination: destination, kind: .copied))
            }
        }
        return records
    }

    /// Macht `place` rückgängig: Verschobenes geht zurück (am alten Ort, falls frei), Kopien werden entfernt.
    /// Liefert die Zahl der zurückgesetzten Dateien.
    @discardableResult
    static func undo(_ records: [Record], fileManager fm: FileManager = .default) throws -> Int {
        var count = 0
        for record in records.reversed() {
            guard fm.fileExists(atPath: record.destination.path(percentEncoded: false)) else { continue }
            switch record.kind {
            case .moved:
                let parent = record.source.deletingLastPathComponent()
                try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                let target = fm.fileExists(atPath: record.source.path(percentEncoded: false))
                    ? parent.appending(path: uniqueName(record.source.lastPathComponent, in: parent, fileManager: fm))
                    : record.source
                try fm.moveItem(at: record.destination, to: target)
            case .copied:
                try fm.trashItem(at: record.destination, resultingItemURL: nil)
            }
            count += 1
        }
        return count
    }
}
