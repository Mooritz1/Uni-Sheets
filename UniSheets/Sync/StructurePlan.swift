import Foundation

/// Struktur von null anlegen: ein grober Entwurf (eingerückte Liste) wird zu echten Ordnern + Bubbles.
/// Spiegel von windows/src/core/structure.ts – gleiche Regeln auf macOS und Windows.
enum PlanKind: String, Sendable { case semester, module, folder }

struct PlanNode: Equatable, Sendable {
    /// Ordnername (bereinigt).
    var name: String
    var depth: Int
    /// Ausdrücklich gewählte Art („(Modul)“ am Zeilenende), sonst automatisch.
    var explicit: PlanKind?
    /// Namen aller Vorfahren inklusive dieses Ordners.
    var path: [String]
}

enum StructurePlan {
    private static let kindWords: [String: PlanKind] = [
        "semester": .semester, "modul": .module, "module": .module, "ordner": .folder, "folder": .folder,
    ]
    private static let marker = try! NSRegularExpression(
        pattern: #"\s*[(\[]\s*(semester|modul|module|ordner|folder)\s*[)\]]\s*$"#, options: [.caseInsensitive])

    /// Ungültige Zeichen für Ordnernamen ersetzen, Länge begrenzen, abschließende Punkte/Leerzeichen entfernen.
    static func sanitizeFolderName(_ raw: String) -> String {
        let bad = CharacterSet(charactersIn: "\\/:*?\"<>|").union(.controlCharacters)
        var s = String(String.UnicodeScalarView(raw.unicodeScalars.map { bad.contains($0) ? "-" : $0 }))
        s = s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        while let last = s.last, last == "." || last == " " { s.removeLast() }
        s = String(s.prefix(120)).trimmingCharacters(in: .whitespaces)
        return (s == "." || s == "..") ? "" : s
    }

    private static func stripBullet(_ s: String) -> String {
        guard let first = s.first, "-*•–·".contains(first) else { return s }
        let rest = s.dropFirst()
        guard let next = rest.first, next.isWhitespace else { return s }
        return rest.trimmingCharacters(in: .whitespaces)
    }

    /// Eingerückte Liste lesen. Einrückung (Leerzeichen/Tabs) = Ebene; Aufzählungszeichen und Markierungen am Zeilenende sind erlaubt.
    static func parse(_ text: String) -> (nodes: [PlanNode], skipped: Int) {
        var nodes: [PlanNode] = []
        var stack: [(indent: Int, name: String)] = []
        var seen = Set<String>()
        var skipped = 0
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.replacingOccurrences(of: "\r", with: "")
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            var indent = 0
            for ch in line { if ch == " " { indent += 1 } else if ch == "\t" { indent += 4 } else { break } }
            var body = stripBullet(line.trimmingCharacters(in: .whitespaces))
            var explicit: PlanKind?
            let ns = body as NSString
            if let m = marker.firstMatch(in: body, range: NSRange(location: 0, length: ns.length)) {
                explicit = kindWords[ns.substring(with: m.range(at: 1)).lowercased()]
                body = ns.substring(to: m.range.location)
            }
            let name = sanitizeFolderName(body)
            if name.isEmpty { skipped += 1; continue }
            while let last = stack.last, last.indent >= indent { stack.removeLast() }
            let path = stack.map(\.name) + [name]
            stack.append((indent, name))
            let key = path.map { $0.lowercased() }.joined(separator: "/")
            if !seen.insert(key).inserted { skipped += 1; continue }
            nodes.append(PlanNode(name: name, depth: path.count - 1, explicit: explicit, path: path))
        }
        return (nodes, skipped)
    }

    /// Art eines Ordners: ausdrücklich gewählt, sonst Semester nach Namen, Ordner direkt in einem Semester = Modul, sonst Ordner.
    static func kind(of node: PlanNode, parent: PlanKind?) -> PlanKind {
        if let e = node.explicit { return e }
        if FolderClassifier.isSemester(node.name) { return .semester }
        return parent == .semester ? .module : .folder
    }

    /// Arten aller Knoten (Reihenfolge wie `nodes`).
    static func kinds(_ nodes: [PlanNode]) -> [PlanKind] {
        var byPath: [String: PlanKind] = [:]
        return nodes.map { n in
            let parent = byPath[n.path.dropLast().joined(separator: "/").lowercased()]
            let k = kind(of: n, parent: parent)
            byPath[n.path.joined(separator: "/").lowercased()] = k
            return k
        }
    }

    /// Freien Dateinamen finden („Name.pdf“, „Name (2).pdf“ …), ohne etwas zu überschreiben.
    static func uniqueName(_ name: String, exists: (String) -> Bool) -> String {
        if !exists(name) { return name }
        let ns = name as NSString
        let ext = ns.pathExtension, stem = ns.deletingPathExtension
        let suffix = ext.isEmpty || stem.isEmpty ? "" : "." + ext
        let base = suffix.isEmpty ? name : stem
        for i in 2..<1000 {
            let c = "\(base) (\(i))\(suffix)"
            if !exists(c) { return c }
        }
        return "\(base) (\(Int(Date().timeIntervalSince1970)))\(suffix)"
    }
}
