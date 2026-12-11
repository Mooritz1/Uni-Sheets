import Foundation

// Eigene Anordnung der Modul-Seitenleiste: Dateien und Abschnitte verschieben, umbenennen, ausblenden,
// eigene Abschnitte anlegen. Reine Anzeige-Ebene: der Analyse-Index bleibt unverändert, die Anordnung steht im
// Annotations-JSON (`layout`) und überlebt jede Neuanalyse. Spiegel von windows/src/core/layout.ts – GLEICHES
// JSON-Format, damit Verzeichnis-Übertragungen zwischen macOS und Windows funktionieren. Alle IDs kleingeschrieben.

struct CustomSection: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var title: String
}

struct ModuleLayout: Codable, Sendable, Equatable {
    /// Selbst angelegte Abschnitte (dürfen leer sein).
    var customSections: [CustomSection] = []
    /// Vollständige Reihenfolge der Abschnitts-IDs; nicht genannte Abschnitte folgen in Originalreihenfolge.
    var sectionOrder: [String] = []
    /// Abschnitts-ID → eigener Titel.
    var sectionTitles: [String: String] = [:]
    /// Ausgeblendete Abschnitte (samt Dateien) – nur aus der Zusammenfassung, nie von der Festplatte.
    var hiddenSections: [String] = []
    /// Dateipfad → Abschnitts-ID, in den die Datei verschoben wurde.
    var docSection: [String: String] = [:]
    /// Abschnitts-ID → Reihenfolge der Dateipfade; nicht genannte Dateien folgen in Originalreihenfolge.
    var docOrder: [String: [String]] = [:]
    /// Dateipfad → eigener Titel.
    var docTitles: [String: String] = [:]
    /// Aus der Zusammenfassung entfernte Dateien.
    var hiddenDocuments: [String] = []
    /// false = automatische Trennung nach Semester-Ordnern ausschalten (Standard: an, greift ab 2 Semestern).
    var splitSemesters: Bool? = nil

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        customSections = (try c.decodeIfPresent([CustomSection].self, forKey: .customSections) ?? [])
            .map { CustomSection(id: $0.id.lowercased(), title: $0.title) }
        sectionOrder = (try c.decodeIfPresent([String].self, forKey: .sectionOrder) ?? []).map { $0.lowercased() }
        sectionTitles = Dictionary(uniqueKeysWithValues: (try c.decodeIfPresent([String: String].self, forKey: .sectionTitles) ?? [:])
            .map { ($0.key.lowercased(), $0.value) })
        hiddenSections = (try c.decodeIfPresent([String].self, forKey: .hiddenSections) ?? []).map { $0.lowercased() }
        docSection = (try c.decodeIfPresent([String: String].self, forKey: .docSection) ?? [:]).mapValues { $0.lowercased() }
        docOrder = Dictionary(uniqueKeysWithValues: (try c.decodeIfPresent([String: [String]].self, forKey: .docOrder) ?? [:])
            .map { ($0.key.lowercased(), $0.value) })
        docTitles = try c.decodeIfPresent([String: String].self, forKey: .docTitles) ?? [:]
        hiddenDocuments = try c.decodeIfPresent([String].self, forKey: .hiddenDocuments) ?? []
        splitSemesters = (try c.decodeIfPresent(Bool.self, forKey: .splitSemesters)) == false ? false : nil
    }

    var isEmpty: Bool {
        splitSemesters != false && customSections.isEmpty && sectionOrder.isEmpty && sectionTitles.isEmpty && hiddenSections.isEmpty
            && docSection.isEmpty && docOrder.isEmpty && docTitles.isEmpty && hiddenDocuments.isEmpty
    }
}

/// Abschnitt, wie ihn die Seitenleiste zeigt (nach Anwenden der Anordnung).
struct ResolvedSection: Equatable, Sendable {
    var id: String
    var title: String
    var number: Int?
    var kind: DocumentKind?
    var isCustom: Bool
    var paths: [String]
}

enum ModuleLayoutLogic {
    static let otherSectionID = "00000000-0000-0000-0000-0000000000ff"
    static let otherTitle = "Weitere Dateien"

    static func key(_ id: UUID) -> String { id.uuidString.lowercased() }

    // MARK: Semester-Trennung

    /// Semester-Ordner im Pfad (erster passender Ordnername, nicht der Dateiname) oder nil.
    static func semester(of relativePath: String) -> String? {
        let parts = relativePath.split(separator: "/", omittingEmptySubsequences: false).dropLast().map(String.init)
        return parts.first(where: { FolderClassifier.isSemester($0) })?.trimmingCharacters(in: .whitespaces)
    }

    /// Trennt Abschnitte nach Semester, sobald Dateien aus mindestens zwei Semester-Ordnern stammen.
    /// Abschnitt-IDs: Original-ID mit den letzten zwei Hex-Stellen = Semester-Rang (wie windows/src/core/layout.ts).
    static func splitBySemester(_ index: ModuleIndex) -> ModuleIndex {
        var semOf: [UUID: String] = [:]
        for d in index.documents { if let s = semester(of: d.relativePath) { semOf[d.id] = s } }
        var names: [String] = []
        for s in semOf.values where !names.contains(s) { names.append(s) }
        guard names.count >= 2 else { return index }
        func num(_ n: String) -> Int {
            guard let r = n.range(of: #"\d+"#, options: .regularExpression) else { return 99 }
            return Int(n[r]) ?? 99
        }
        names.sort { (num($0), $0) < (num($1), $1) }
        var rank: [String: Int] = [:]
        for (i, n) in names.enumerated() { rank[n] = i + 1 }
        let assigned = Set(index.groups.flatMap(\.documentIDs))
        let loose = index.documents.map(\.id).filter { !assigned.contains($0) }
        let otherID = UUID(uuidString: otherSectionID) ?? UUID()
        let base = index.groups + [LectureGroup(id: otherID, number: nil, title: otherTitle, documentIDs: loose)]
        var out: [(r: Int, i: Int, g: LectureGroup)] = []
        for (i, g) in base.enumerated() {
            var parts: [Int: [UUID]] = [:]
            for id in g.documentIDs { parts[semOf[id].flatMap { rank[$0] } ?? 0, default: []].append(id) }
            for r in parts.keys.sorted() {
                var ng = g
                ng.documentIDs = parts[r] ?? []
                if r == 0 {
                    if g.id != otherID { out.append((0, i, ng)) }
                    continue
                }
                let hex = String(r & 0xff, radix: 16)
                let suffix = (hex.count < 2 ? "0" : "") + hex
                ng.id = UUID(uuidString: String(key(g.id).dropLast(2)) + suffix) ?? UUID()
                ng.title = "\(names[r - 1]) · \(g.title)"
                out.append((r, i, ng))
            }
        }
        out.sort { ($0.r == 0 ? 0 : 1, $0.r, $0.i) < ($1.r == 0 ? 0 : 1, $1.r, $1.i) }
        var result = index
        result.groups = out.map(\.g)
        return result
    }

    // MARK: Anwenden

    /// Anordnung anwenden: Dateien entfernen/umbenennen/verschieben, Abschnitte ordnen/umbenennen/ausblenden.
    static func apply(_ layout: ModuleLayout?, to rawIndex: ModuleIndex) -> ModuleIndex {
        let index = layout?.splitSemesters == false ? rawIndex : splitBySemester(rawIndex)
        guard let l = layout, !l.isEmpty else { return index }
        let hiddenDocs = Set(l.hiddenDocuments)
        let hiddenSections = Set(l.hiddenSections)
        let byID = Dictionary(index.documents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let knownPaths = Set(index.documents.map(\.relativePath))

        struct Slot { var group: LectureGroup; var paths: [String]; var base: Int }
        var slots: [String: Slot] = [:]
        var n = 0
        func unique(_ list: [String]) -> [String] {
            var seen = Set<String>()
            return list.filter { seen.insert($0).inserted }
        }
        for g in index.groups {
            let paths = g.documentIDs.compactMap { byID[$0]?.relativePath }
            slots[key(g.id)] = Slot(group: g, paths: unique(paths), base: n)
            n += 1
        }
        let assigned = Set(slots.values.flatMap(\.paths))
        let unassigned = index.documents.map(\.relativePath).filter { !assigned.contains($0) }
        let otherID = UUID(uuidString: otherSectionID) ?? UUID()
        slots[otherSectionID] = Slot(group: LectureGroup(id: otherID, number: nil, title: otherTitle, documentIDs: []),
                                     paths: unique(unassigned), base: n)
        n += 1
        for c in l.customSections where slots[c.id] == nil {
            let id = UUID(uuidString: c.id) ?? UUID()
            slots[c.id] = Slot(group: LectureGroup(id: id, number: nil, title: c.title, documentIDs: [], kind: nil, isCustom: true),
                               paths: [], base: n)
            n += 1
        }

        // Dateien verschieben.
        for (path, target) in l.docSection where knownPaths.contains(path) {
            guard slots[target] != nil else { continue }
            for k in Array(slots.keys) { slots[k]?.paths.removeAll { $0 == path } }
            slots[target]?.paths.append(path)
        }
        // Reihenfolge der Dateien je Abschnitt.
        for (k, order) in l.docOrder where !order.isEmpty {
            guard let slot = slots[k] else { continue }
            let rank: (String) -> Int = { order.firstIndex(of: $0) ?? Int.max }
            slots[k]?.paths = slot.paths.enumerated()
                .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
                .map(\.element)
        }

        var hiddenViaSection = Set<String>()
        for id in hiddenSections { slots[id]?.paths.forEach { hiddenViaSection.insert($0) } }
        let isVisible: (String) -> Bool = { !hiddenDocs.contains($0) && !hiddenViaSection.contains($0) }

        var documents: [IndexedDocument] = []
        for var d in index.documents where isVisible(d.relativePath) {
            if let title = l.docTitles[d.relativePath]?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                d.displayTitle = title
            }
            documents.append(d)
        }
        let idByPath = Dictionary(documents.map { ($0.relativePath, $0.id) }, uniquingKeysWith: { first, _ in first })

        let rank: (String, Int) -> Int = { id, base in l.sectionOrder.firstIndex(of: id).map { $0 } ?? (1_000_000 + base) }
        let ordered = slots.filter { !hiddenSections.contains($0.key) }
            .sorted { rank($0.key, $0.value.base) < rank($1.key, $1.value.base) }
        var groups: [LectureGroup] = []
        for (k, slot) in ordered {
            var g = slot.group
            if let t = l.sectionTitles[k]?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { g.title = t }
            g.documentIDs = slot.paths.filter(isVisible).compactMap { idByPath[$0] }
            if !g.documentIDs.isEmpty || g.isCustom == true { groups.append(g) }
        }
        var result = index
        result.documents = documents
        result.groups = groups
        return result
    }

    /// Abschnitte mit Dateipfaden, wie die Seitenleiste sie zeigt (für Verschiebe-Operationen und Menüs).
    static func resolvedSections(_ applied: ModuleIndex) -> [ResolvedSection] {
        let byID = Dictionary(applied.documents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var used = Set<String>()
        var out: [ResolvedSection] = []
        for g in applied.groups {
            let paths = g.documentIDs.compactMap { byID[$0]?.relativePath }.filter { used.insert($0).inserted }
            out.append(ResolvedSection(id: key(g.id), title: g.title, number: g.number, kind: g.kind,
                                       isCustom: g.isCustom == true, paths: paths))
        }
        let rest = applied.documents.map(\.relativePath).filter { !used.contains($0) }
        if !rest.isEmpty {
            out.append(ResolvedSection(id: otherSectionID, title: otherTitle, number: nil, kind: nil, isCustom: false, paths: rest))
        }
        return out
    }

    /// Ausgeblendete Dateien/Abschnitte (für „Wieder einblenden“).
    static func hiddenItems(of index: ModuleIndex, layout: ModuleLayout?) -> (documents: [(path: String, title: String)], sections: [(id: String, title: String)]) {
        guard let layout else { return ([], []) }
        let known = Dictionary(index.documents.map { ($0.relativePath, $0) }, uniquingKeysWith: { first, _ in first })
        let documents: [(path: String, title: String)] = layout.hiddenDocuments.compactMap { path in
            guard let d = known[path] else { return nil }
            let own = layout.docTitles[path]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (path, own.isEmpty ? ModuleOutline.displayTitle(of: d) : own)
        }
        let titles = Dictionary(index.groups.map { (key($0.id), $0.title) }, uniquingKeysWith: { first, _ in first })
        let sections: [(id: String, title: String)] = layout.hiddenSections.map { ($0, layout.sectionTitles[$0] ?? titles[$0] ?? otherTitle) }
        return (documents, sections)
    }
}

// MARK: Änderungen (mutierend auf einer Kopie, Aufrufer speichert)

extension ModuleLayout {
    private static func insert(_ item: String, into list: [String], before: String?) -> [String] {
        var rest = list.filter { $0 != item }
        if let before, let at = rest.firstIndex(of: before) { rest.insert(item, at: at) } else { rest.append(item) }
        return rest
    }

    /// Datei in einen Abschnitt verschieben, vor `before` (nil = ans Ende). `applied` = aktuell angezeigter Index.
    mutating func moveDocument(_ path: String, to section: String, before: String?, in applied: ModuleIndex) {
        let target = section.lowercased()
        let sections = ModuleLayoutLogic.resolvedSections(applied)
        guard let from = sections.first(where: { $0.paths.contains(path) }) else { return }
        docSection[path] = target
        for s in sections {
            if s.id == target { docOrder[s.id] = Self.insert(path, into: s.paths, before: before) }
            else if s.id == from.id { docOrder[s.id] = s.paths.filter { $0 != path } }
        }
        if target != from.id, !sections.contains(where: { $0.id == target }) { docOrder[target] = [path] }
    }

    /// Abschnitt vor `before` setzen (nil = ans Ende).
    mutating func moveSection(_ id: String, before: String?, in applied: ModuleIndex) {
        let ids = ModuleLayoutLogic.resolvedSections(applied).map(\.id)
        sectionOrder = Self.insert(id.lowercased(), into: ids, before: before?.lowercased())
    }

    mutating func shiftSection(_ id: String, by delta: Int, in applied: ModuleIndex) {
        var ids = ModuleLayoutLogic.resolvedSections(applied).map(\.id)
        guard let i = ids.firstIndex(of: id.lowercased()), ids.indices.contains(i + delta) else { return }
        ids.swapAt(i, i + delta)
        sectionOrder = ids
    }

    mutating func shiftDocument(_ path: String, by delta: Int, in applied: ModuleIndex) {
        guard let s = ModuleLayoutLogic.resolvedSections(applied).first(where: { $0.paths.contains(path) }),
              let i = s.paths.firstIndex(of: path), s.paths.indices.contains(i + delta) else { return }
        var next = s.paths
        next.swapAt(i, i + delta)
        docOrder[s.id] = next
    }

    mutating func renameSection(_ id: String, to title: String) {
        let k = id.lowercased(), t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = customSections.firstIndex(where: { $0.id == k }) {
            if !t.isEmpty { customSections[i].title = t }
            return
        }
        if t.isEmpty { sectionTitles[k] = nil } else { sectionTitles[k] = t }
    }

    mutating func renameDocument(_ path: String, to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { docTitles[path] = nil } else { docTitles[path] = t }
    }

    /// Legt einen eigenen Abschnitt an (vor `before`, sonst am Ende) und gibt seine ID zurück.
    @discardableResult
    mutating func addCustomSection(_ title: String, before: String? = nil, in applied: ModuleIndex) -> String {
        let id = UUID().uuidString.lowercased()
        customSections.append(CustomSection(id: id, title: title.trimmingCharacters(in: .whitespacesAndNewlines)))
        let ids = ModuleLayoutLogic.resolvedSections(applied).map(\.id) + [id]
        sectionOrder = Self.insert(id, into: ids, before: before?.lowercased())
        return id
    }

    /// Eigener Abschnitt: löschen (Dateien kehren in ihren ursprünglichen Abschnitt zurück). Erkannter: ausblenden.
    mutating func removeSection(_ id: String) {
        let k = id.lowercased()
        if customSections.contains(where: { $0.id == k }) {
            customSections.removeAll { $0.id == k }
            for (path, to) in docSection where to == k { docSection[path] = nil }
            docOrder[k] = nil
            sectionTitles[k] = nil
            sectionOrder.removeAll { $0 == k }
        } else if !hiddenSections.contains(k) {
            hiddenSections.append(k)
        }
    }

    mutating func hideDocument(_ path: String) { if !hiddenDocuments.contains(path) { hiddenDocuments.append(path) } }
    mutating func restoreDocument(_ path: String) { hiddenDocuments.removeAll { $0 == path } }
    mutating func restoreSection(_ id: String) { hiddenSections.removeAll { $0 == id.lowercased() } }
    /// Reihenfolge zurück auf automatisch (Titel, Verschiebungen und Ausblendungen bleiben).
    mutating func resetOrder() { sectionOrder = []; docOrder = [:] }
    /// Automatische Trennung nach Semester ein-/ausschalten.
    mutating func setSplitSemesters(_ on: Bool) { splitSemesters = on ? nil : false }
}
