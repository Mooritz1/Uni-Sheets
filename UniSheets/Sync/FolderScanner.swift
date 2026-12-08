import Foundation

/// Ergebnis eines Dateisystem-Scans (reiner Wertetyp, unabhängig vom Graphen).
struct ScannedItem: Sendable, Hashable {
    var name: String
    /// Pfad relativ zum gescannten Wurzelordner.
    var relativePath: String
    var isDirectory: Bool
    var fileType: DocumentFileType?
    var children: [ScannedItem]
    /// Nur an der Scan-Wurzel: relative Pfade übersprungener versteckter Einträge
    /// (z. B. versteckte Links auf alte Pfade). Der Sync entfernt dazu passende alte Auto-Bubbles.
    var hiddenPaths: [String] = []
}

/// Heuristiken zur Einordnung von Ordnern und Dateien.
enum FolderClassifier {
    /// „1. Semester“, „Semester 3“, „WS 23/24“, „SoSe 2024“, „3. Sem“
    static func isSemester(_ name: String) -> Bool {
        let patterns = [
            #"^\s*\d{1,2}\s*\.?\s*(semester|sem\.?)\b"#,
            #"\bsemester\s*\d{1,2}\b"#,
            #"^\s*(ws|wise|ss|sose)\s*\d{2,4}"#,
        ]
        return patterns.contains { name.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    /// Erkennt Vorlesungsnummern: „VL1“, „VL 02“, „Vorlesung 3“, „Lecture_4“, „Kapitel 5“, „L06“, „Woche 7“.
    /// Liefert die Nummer oder `nil`.
    static func lectureNumber(in name: String) -> Int? {
        let base = (name as NSString).deletingPathExtension
        let patterns = [
            #"(?i)(?<![a-z])(?:vl|vorlesung|lecture|lec|kapitel|kap|chapter|woche|week|einheit|session|termin|teil)[\s_\-\.]*0*(\d{1,3})(?!\d)"#,
            #"(?i)^l[\s_\-]?0*(\d{1,3})(?!\d)"#,
            #"(?i)^0*(\d{1,3})[\s_\-\.]+\D"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(base.startIndex..., in: base)
            if let match = regex.firstMatch(in: base, range: range),
               let numberRange = Range(match.range(at: 1), in: base),
               let number = Int(base[numberRange]) {
                return number
            }
        }
        return nil
    }

    /// Ein Modul gilt als strukturiert, wenn mindestens die Hälfte der Einträge (mind. 2)
    /// eine Vorlesungsnummer trägt.
    static func detectMode(for items: [ScannedItem]) -> ModuleMode {
        let relevant = items.filter { $0.isDirectory || $0.fileType != nil }
        guard relevant.count >= 2 else { return .unstructured }
        let numbered = relevant.filter { lectureNumber(in: $0.name) != nil }.count
        return (numbered >= 2 && Double(numbered) / Double(relevant.count) >= 0.5) ? .structured : .unstructured
    }

    /// Ein Ordner ist ein Modul, wenn er direkt in einem Semester liegt
    /// oder überwiegend Dokumente (und keine Semester-Ordner) enthält.
    static func isModule(_ item: ScannedItem, parentIsSemester: Bool) -> Bool {
        guard item.isDirectory else { return false }
        if parentIsSemester { return true }
        let docs = item.children.filter { $0.fileType != nil }.count
        let semesterChildren = item.children.filter { $0.isDirectory && isSemester($0.name) }.count
        return semesterChildren == 0 && docs >= 3
    }
}

/// Liest einen Ordnerbaum ein. Läuft außerhalb des Main Actors.
struct FolderScanner: Sendable {
    /// Maximale Tiefe für Bubbles. Tiefer liegende Inhalte gehören zum Modul und werden von der
    /// Analyse-Engine direkt gelesen, nicht als eigene Bubbles dargestellt.
    var maxDepth: Int = 4

    private static let ignoredNames: Set<String> = [".DS_Store", ".git", ".svn", "__MACOSX", ".Trash", "node_modules"]

    func scan(root: URL) throws -> ScannedItem {
        let values = try root.resourceValues(forKeys: [.isDirectoryKey])
        guard values.isDirectory == true else {
            return ScannedItem(name: root.lastPathComponent, relativePath: "", isDirectory: false,
                               fileType: DocumentFileType.from(url: root), children: [])
        }
        var hiddenPaths: [String] = []
        let children = try scanChildren(of: root, relativePath: "", depth: 1, hiddenPaths: &hiddenPaths)
        return ScannedItem(name: root.lastPathComponent, relativePath: "", isDirectory: true,
                           fileType: nil, children: children, hiddenPaths: hiddenPaths)
    }

    /// Versteckte Einträge (Punkt-Dateien, Finder-Flag „versteckt“) werden übersprungen und in `hiddenPaths`
    /// gemerkt. Symbolische Links auf Ordner werden verfolgt (wie Junctions unter Windows), Finder-Aliasse nicht.
    private func scanChildren(of url: URL, relativePath: String, depth: Int, hiddenPaths: inout [String]) throws -> [ScannedItem] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isHiddenKey, .isPackageKey, .isAliasFileKey, .isSymbolicLinkKey]
        let contents = try FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants])
        var items: [ScannedItem] = []
        for child in contents {
            let name = child.lastPathComponent
            guard !Self.ignoredNames.contains(name), !name.hasPrefix("~$") else { continue }
            let childRelative = relativePath.isEmpty ? name : "\(relativePath)/\(name)"
            var values = try? child.resourceValues(forKeys: Set(keys))
            if name.hasPrefix(".") || values?.isHidden == true {
                hiddenPaths.append(childRelative)
                continue
            }
            var target = child
            if values?.isSymbolicLink == true {
                target = child.resolvingSymlinksInPath()
                values = try? target.resourceValues(forKeys: Set(keys))
                if values == nil { continue }
            } else if values?.isAliasFile == true {
                continue
            }
            if values?.isDirectory == true, values?.isPackage != true {
                let grandChildren = depth < maxDepth
                    ? (try? scanChildren(of: target, relativePath: childRelative, depth: depth + 1, hiddenPaths: &hiddenPaths)) ?? []
                    : []
                items.append(ScannedItem(name: name, relativePath: childRelative, isDirectory: true,
                                         fileType: nil, children: grandChildren))
            } else if let type = DocumentFileType.from(url: child) {
                items.append(ScannedItem(name: name, relativePath: childRelative, isDirectory: false,
                                         fileType: type, children: []))
            }
        }
        return items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
