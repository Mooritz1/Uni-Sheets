import Foundation

// Eigene Ergänzungen im Viewer: Themen umbenennen/anlegen, Lesezeichen, Markierungen, Kommentare, Mitschriften.
// Spiegel von windows/src/core/annotations.ts – GLEICHES JSON-Format (`Annotations/<moduleID>.json`), damit
// Verzeichnis-Übertragungen zwischen macOS und Windows funktionieren. Seitenkoordinaten sind normiert:
// 0…1, Ursprung links oben (PDF-Koordinaten werden erst beim Zeichnen umgerechnet).

/// Farbschlüssel (identisch auf beiden Plattformen).
enum MarkColor: String, Codable, Sendable, CaseIterable {
    case yellow, green, blue, pink, orange, red, black

    static let highlightColors: [MarkColor] = [.yellow, .green, .blue, .pink, .orange]
    static let penColors: [MarkColor] = [.black, .blue, .red, .green, .orange]

    var hex: UInt32 {
        switch self {
        case .yellow: 0xFFD93D
        case .green: 0x6BCB77
        case .blue: 0x4D96FF
        case .pink: 0xFF8FB1
        case .orange: 0xFF9F45
        case .red: 0xE5383B
        case .black: 0x1C1C1E
        }
    }

    var label: String {
        switch self {
        case .yellow: "Gelb"
        case .green: "Grün"
        case .blue: "Blau"
        case .pink: "Rosa"
        case .orange: "Orange"
        case .red: "Rot"
        case .black: "Schwarz"
        }
    }
}

struct NRect: Codable, Sendable, Hashable {
    var x: Double
    var y: Double
    var w: Double
    var h: Double
}

struct AnnotationMark: Codable, Sendable, Hashable, Identifiable {
    enum Kind: String, Codable, Sendable { case highlight, pen }

    var id: String
    var pageIndex: Int
    var kind: Kind
    var color: MarkColor
    /// Textmarker: Rechtecke je Zeile.
    var rects: [NRect]?
    /// Stift: Linienzug als [x, y]-Paare.
    var points: [[Double]]?
    /// Stift: Strichstärke relativ zur Seitenbreite.
    var width: Double?
    /// Markierter Text (falls lesbar).
    var text: String?
    var createdAt: String
}

struct AnnotationBookmark: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var pageIndex: Int
    var title: String
    var note: String?
    var color: MarkColor?
    var markID: String?
    var createdAt: String
}

struct AnnotationComment: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var pageIndex: Int
    var x: Double
    var y: Double
    var text: String
    var rects: [NRect]?
    var markID: String?
    var createdAt: String
}

struct Handnote: Codable, Sendable, Hashable, Identifiable {
    enum Kind: String, Codable, Sendable { case image, pdf }

    var id: String
    var title: String
    /// Dateiname unter `Handnotes/<moduleID>/`.
    var fileName: String
    var kind: Kind
    /// Verknüpfte PDF-Seite (0-basiert) bzw. `nil`.
    var pageIndex: Int?
    var markID: String?
    var createdAt: String
}

/// Selbst angelegter Abschnitt/Titel in der Seitenleiste.
struct CustomTopic: Codable, Sendable, Hashable, Identifiable {
    enum Parent: Hashable, Sendable {
        /// Automatisch ins passende erkannte Thema einordnen.
        case auto
        /// Bewusst oberste Ebene (`null` im JSON).
        case topLevel
        /// `topicKey` eines erkannten Themas bzw. ID eines eigenen Abschnitts.
        case key(String)
    }

    var id: String
    var title: String
    var pageIndex: Int
    var endPageIndex: Int?
    var parent: Parent

    init(id: String = AnnotationLogic.newID(), title: String, pageIndex: Int, endPageIndex: Int? = nil, parent: Parent = .auto) {
        self.id = id
        self.title = title
        self.pageIndex = pageIndex
        self.endPageIndex = endPageIndex
        self.parent = parent
    }

    private enum CodingKeys: String, CodingKey { case id, title, pageIndex, endPageIndex, parentKey }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        pageIndex = try c.decodeIfPresent(Int.self, forKey: .pageIndex) ?? 0
        endPageIndex = try c.decodeIfPresent(Int.self, forKey: .endPageIndex)
        if c.contains(.parentKey) {
            if try c.decodeNil(forKey: .parentKey) { parent = .topLevel }
            else { parent = .key(try c.decode(String.self, forKey: .parentKey)) }
        } else {
            parent = .auto
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(pageIndex, forKey: .pageIndex)
        try c.encodeIfPresent(endPageIndex, forKey: .endPageIndex)
        switch parent {
        case .auto: break
        case .topLevel: try c.encodeNil(forKey: .parentKey)
        case .key(let key): try c.encode(key, forKey: .parentKey)
        }
    }
}

/// Alles, was der Nutzer zu EINER Datei ergänzt hat.
struct DocAnnotations: Codable, Sendable, Hashable {
    /// `topicKey` → eigener Titel.
    var topicTitles: [String: String] = [:]
    /// `topicKey`s ausgeblendeter erkannter Themen.
    var hiddenTopics: [String] = []
    var customTopics: [CustomTopic] = []
    var bookmarks: [AnnotationBookmark] = []
    var marks: [AnnotationMark] = []
    var comments: [AnnotationComment] = []
    var handnotes: [Handnote] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        topicTitles = try c.decodeIfPresent([String: String].self, forKey: .topicTitles) ?? [:]
        hiddenTopics = try c.decodeIfPresent([String].self, forKey: .hiddenTopics) ?? []
        customTopics = try c.decodeIfPresent([CustomTopic].self, forKey: .customTopics) ?? []
        bookmarks = try c.decodeIfPresent([AnnotationBookmark].self, forKey: .bookmarks) ?? []
        marks = try c.decodeIfPresent([AnnotationMark].self, forKey: .marks) ?? []
        comments = try c.decodeIfPresent([AnnotationComment].self, forKey: .comments) ?? []
        handnotes = try c.decodeIfPresent([Handnote].self, forKey: .handnotes) ?? []
    }

    var isEmpty: Bool {
        topicTitles.isEmpty && hiddenTopics.isEmpty && customTopics.isEmpty && bookmarks.isEmpty
            && marks.isEmpty && comments.isEmpty && handnotes.isEmpty
    }
}

/// Alle Ergänzungen eines Moduls. Gespeichert unter `Annotations/<moduleNodeID>.json`.
struct ModuleAnnotations: Codable, Sendable, Equatable {
    static let currentSchemaVersion = 1

    var schemaVersion = ModuleAnnotations.currentSchemaVersion
    /// Kleingeschrieben gespeichert (wie die Windows-App), gelesen tolerant.
    var moduleNodeID: String
    /// Schlüssel = Pfad der Datei relativ zum Modulordner.
    var documents: [String: DocAnnotations] = [:]
    /// Eigene Anordnung der Seitenleiste (Dateien/Abschnitte verschieben, umbenennen, ausblenden).
    var layout: ModuleLayout?

    init(moduleNodeID: UUID) { self.moduleNodeID = moduleNodeID.uuidString.lowercased() }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        moduleNodeID = try c.decodeIfPresent(String.self, forKey: .moduleNodeID) ?? ""
        documents = try c.decodeIfPresent([String: DocAnnotations].self, forKey: .documents) ?? [:]
        let decoded = try c.decodeIfPresent(ModuleLayout.self, forKey: .layout)
        layout = (decoded?.isEmpty ?? true) ? nil : decoded
    }

    func doc(_ path: String) -> DocAnnotations { documents[path] ?? DocAnnotations() }

    /// Kopie mit geändertem Dokumentteil. Leere Dokumente werden entfernt.
    func updating(_ path: String, _ change: (inout DocAnnotations) -> Void) -> ModuleAnnotations {
        var copy = self
        var value = doc(path)
        change(&value)
        if value.isEmpty { copy.documents[path] = nil } else { copy.documents[path] = value }
        return copy
    }

    /// Kopie mit neuen Dateipfaden (alt → neu), nachdem Dateien im Modul umbenannt oder verschoben wurden.
    func renamingPaths(_ renames: [String: String]) -> ModuleAnnotations {
        func moved<V>(_ values: [String: V]) -> [String: V] {
            var out = values.filter { renames[$0.key] == nil }
            for (old, new) in renames { if let value = values[old] { out[new] = value } }
            return out
        }
        var copy = self
        copy.documents = moved(documents)
        if var l = layout {
            l.docSection = moved(l.docSection)
            l.docTitles = moved(l.docTitles)
            l.docOrder = l.docOrder.mapValues { $0.map { renames[$0] ?? $0 } }
            l.hiddenDocuments = l.hiddenDocuments.map { renames[$0] ?? $0 }
            copy.layout = l
        }
        return copy
    }

    /// Kopie mit geänderter Anordnung der Seitenleiste. Eine leere Anordnung wird entfernt.
    func updatingLayout(_ change: (inout ModuleLayout) -> Void) -> ModuleAnnotations {
        var copy = self
        var value = layout ?? ModuleLayout()
        change(&value)
        copy.layout = value.isEmpty ? nil : value
        return copy
    }
}
