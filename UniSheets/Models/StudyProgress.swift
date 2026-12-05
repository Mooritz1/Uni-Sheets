import Foundation

/// Lernstand eines Themas.
enum TopicStatus: String, Codable, Sendable, CaseIterable {
    case new
    case review
    case understood

    var label: String {
        switch self {
        case .new: "Offen"
        case .review: "Wiederholen"
        case .understood: "Verstanden"
        }
    }

    var systemImage: String {
        switch self {
        case .new: "circle"
        case .review: "arrow.triangle.2.circlepath"
        case .understood: "checkmark.circle.fill"
        }
    }

    var next: TopicStatus {
        switch self {
        case .new: .understood
        case .understood: .review
        case .review: .new
        }
    }
}

/// Lernkarte im Leitner-System (Fach 0…5, steigende Abstände).
struct CardState: Codable, Sendable, Hashable {
    var box: Int = 0
    var due: Date = .distantPast
    var lastReviewed: Date?
    var reviews: Int = 0
    var lapses: Int = 0

    /// Abstände je Fach in Tagen.
    static let intervals: [Double] = [0, 1, 3, 7, 16, 35]

    func isDue(at date: Date) -> Bool { due <= date }

    /// Ergebnis einer Abfrage einarbeiten (gewusst → nächstes Fach, sonst zurück auf 0).
    func reviewed(knewIt: Bool, at date: Date) -> CardState {
        var next = self
        next.reviews += 1
        next.lastReviewed = date
        if knewIt {
            next.box = min(Self.intervals.count - 1, box + 1)
        } else {
            next.box = 0
            next.lapses += 1
        }
        let days = knewIt ? Self.intervals[next.box] : 0
        // Nicht gewusst: in 10 Minuten erneut.
        next.due = knewIt ? date.addingTimeInterval(days * 86_400) : date.addingTimeInterval(600)
        return next
    }
}

/// Lernfortschritt eines Moduls. Gespeichert unter `Progress/<moduleID>.json` (nur lokal).
/// Schlüssel sind stabil über Neuanalysen hinweg (Pfad + Titel bzw. normalisierte Inhalte).
struct StudyProgress: Codable, Sendable, Equatable {
    var moduleNodeID: UUID
    var topics: [String: TopicStatus] = [:]
    var cards: [String: CardState] = [:]
    var doneTasks: Set<String> = []

    init(moduleNodeID: UUID) {
        self.moduleNodeID = moduleNodeID
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        moduleNodeID = try c.decode(UUID.self, forKey: .moduleNodeID)
        topics = (try? c.decode([String: TopicStatus].self, forKey: .topics)) ?? [:]
        cards = (try? c.decode([String: CardState].self, forKey: .cards)) ?? [:]
        doneTasks = (try? c.decode(Set<String>.self, forKey: .doneTasks)) ?? []
    }

    static func topicKey(documentPath: String, topicTitle: String) -> String {
        "\(documentPath)#\(ModuleOutline.normalize(topicTitle))"
    }

    static func taskKey(documentPath: String, number: String) -> String {
        "\(documentPath)#aufgabe-\(number)"
    }

    func status(documentPath: String, topicTitle: String) -> TopicStatus {
        topics[Self.topicKey(documentPath: documentPath, topicTitle: topicTitle)] ?? .new
    }
}
