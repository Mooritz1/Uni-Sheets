import Foundation

/// Frei benannter Termin eines Moduls (Vorleistung, Praktikum, Abgabe, Testat …) neben der Klausur.
/// Jeder Termin kann einen echten Unterordner im Modul-Ordner besitzen (`folderName`).
struct ModuleEvent: Codable, Sendable, Hashable, Identifiable {
    var id: UUID
    var title: String
    /// `nil`, solange der Termin noch kein Datum hat.
    var date: Date?
    /// `false`, wenn nur ein Tag ohne Uhrzeit gemeint ist.
    var hasTime: Bool
    var durationMinutes: Int?
    var location: String?
    var note: String
    /// Name des Unterordners direkt im Modul-Ordner (eine Pfadkomponente). `nil` = noch kein Ordner.
    var folderName: String?
    var calendarEventIdentifier: String?
    var createdAt: Date

    init(id: UUID = UUID(), title: String, date: Date? = nil, hasTime: Bool = false, durationMinutes: Int? = nil,
         location: String? = nil, note: String = "", folderName: String? = nil,
         calendarEventIdentifier: String? = nil, createdAt: Date = Date()) {
        self.id = id
        self.title = title
        self.date = date
        self.hasTime = hasTime
        self.durationMinutes = durationMinutes
        self.location = location
        self.note = note
        self.folderName = folderName
        self.calendarEventIdentifier = calendarEventIdentifier
        // Ganze Sekunden: ISO-8601-Speicherung verliert Bruchteile, Vergleiche bleiben stabil.
        self.createdAt = Date(timeIntervalSince1970: createdAt.timeIntervalSince1970.rounded(.down))
    }

    /// Vorschläge für den Titel; frei überschreibbar.
    static let titleSuggestions = ["Vorleistung", "Praktikum", "Abgabe", "Testat", "Übungsschein", "Präsentation"]
}

/// Eigene Notizen und Termine eines Moduls. Gespeichert unter `Plans/<moduleNodeID>.json`
/// (getrennt vom Analyse-Index, damit eine Neuanalyse nichts überschreibt).
struct ModulePlan: Codable, Sendable, Equatable {
    static let currentSchemaVersion = 1

    var schemaVersion = ModulePlan.currentSchemaVersion
    var moduleNodeID: UUID
    var notes: String
    var events: [ModuleEvent]

    init(moduleNodeID: UUID, notes: String = "", events: [ModuleEvent] = []) {
        self.moduleNodeID = moduleNodeID
        self.notes = notes
        self.events = events
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        moduleNodeID = try c.decode(UUID.self, forKey: .moduleNodeID)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        events = try c.decodeIfPresent([ModuleEvent].self, forKey: .events) ?? []
    }

    /// Termine nach Datum (ohne Datum zuletzt, dann nach Anlage).
    var sortedEvents: [ModuleEvent] {
        events.sorted {
            switch ($0.date, $1.date) {
            case let (a?, b?): a != b ? a < b : $0.createdAt < $1.createdAt
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): $0.createdAt < $1.createdAt
            }
        }
    }
}
