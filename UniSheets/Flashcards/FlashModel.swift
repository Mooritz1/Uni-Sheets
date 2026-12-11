import Foundation

/// Lernkarten-Datenmodell (Anki-artig). Gleiches JSON-Format wie in der Windows-App (`windows/src/core/cards/model.ts`):
/// alle Zeiten sind Epoch-Millisekunden (`Int`), Feldnamen identisch. Nichts davon liegt im Repository.
enum FlashCardType: String, Codable, Sendable, CaseIterable {
    case basic, reversed, cloze

    var label: String {
        switch self {
        case .basic: "Einfach (Vorder-/Rückseite)"
        case .reversed: "Einfach + umgekehrt"
        case .cloze: "Lückentext"
        }
    }
}

enum FlashPhase: String, Codable, Sendable {
    case new, learning, review, relearning
}

enum FlashOrigin: String, Codable, Sendable {
    case manual, generated, imported, ai
}

extension KeyedDecodingContainer {
    /// Tolerantes Lesen: fehlendes oder kaputtes Feld → Standardwert.
    func value<T: Decodable>(_ key: Key, _ fallback: @autoclosure () -> T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback()
    }
}

struct FlashNotify: Codable, Equatable, Sendable {
    var enabled = false
    var hour = 18
    var minute = 0

    init() {}
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.value(.enabled, false)
        hour = c.value(.hour, 18)
        minute = c.value(.minute, 0)
    }
}

struct FlashConfig: Codable, Equatable, Sendable {
    var newPerDay = 20
    var reviewsPerDay = 200
    /// Lernschritte in Minuten.
    var learningSteps: [Double] = [1, 10]
    var relearnSteps: [Double] = [10]
    var graduatingDays = 1
    var easyDays = 4
    var startEase = 2.5
    var leechThreshold = 8
    var notify = FlashNotify()

    init() {}
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        newPerDay = c.value(.newPerDay, 20)
        reviewsPerDay = c.value(.reviewsPerDay, 200)
        learningSteps = c.value(.learningSteps, [1, 10])
        relearnSteps = c.value(.relearnSteps, [10])
        graduatingDays = c.value(.graduatingDays, 1)
        easyDays = c.value(.easyDays, 4)
        startEase = c.value(.startEase, 2.5)
        leechThreshold = c.value(.leechThreshold, 8)
        notify = c.value(.notify, FlashNotify())
    }
}

struct FlashDeck: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case set, group }

    var id: String
    var title: String
    var parentID: String?
    /// „set“ = Stapel mit Karten, „group“ = Gruppe (z. B. ein Semester), die andere Stapel bündelt.
    var kind: Kind
    var createdAt: Int
    var config: FlashConfig
    /// Automatisch erzeugter Modul-Stapel.
    var moduleID: String?
    /// Schlüssel erzeugter Karten, die der Nutzer gelöscht hat (kommen nicht wieder).
    var suppressed: [String]?

    init(id: String, title: String, parentID: String?, kind: Kind, createdAt: Int, config: FlashConfig = FlashConfig(), moduleID: String? = nil) {
        self.id = id; self.title = title; self.parentID = parentID; self.kind = kind
        self.createdAt = createdAt; self.config = config; self.moduleID = moduleID
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = c.value(.title, "Stapel")
        parentID = try? c.decodeIfPresent(String.self, forKey: .parentID)
        kind = c.value(.kind, Kind.set)
        createdAt = c.value(.createdAt, 0)
        config = c.value(.config, FlashConfig())
        moduleID = try? c.decodeIfPresent(String.self, forKey: .moduleID)
        suppressed = try? c.decodeIfPresent([String].self, forKey: .suppressed)
    }
}

struct FlashSource: Codable, Equatable, Sendable {
    var moduleID: String?
    var documentPath: String?
    var title: String?
    var pageIndex: Int?
}

struct FlashCard: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var noteID: String
    var ord: Int
    var deckID: String
    var type: FlashCardType
    var front: String
    var back: String
    var extra: String?
    var tags: [String]
    var origin: FlashOrigin
    var genKey: String?
    var source: FlashSource?
    var phase: FlashPhase
    var due: Int
    var interval: Int
    var ease: Double
    var reps: Int
    var lapses: Int
    var step: Int
    var lastReview: Int?
    var suspended: Bool
    var buriedUntil: Int?
    var flag: Bool
    var createdAt: Int

    init(id: String, noteID: String, ord: Int, deckID: String, type: FlashCardType, front: String, back: String,
         extra: String? = nil, tags: [String] = [], origin: FlashOrigin = .manual, genKey: String? = nil,
         source: FlashSource? = nil, createdAt: Int, ease: Double = 2.5) {
        self.id = id; self.noteID = noteID; self.ord = ord; self.deckID = deckID; self.type = type
        self.front = front; self.back = back; self.extra = (extra?.isEmpty ?? true) ? nil : extra
        self.tags = tags; self.origin = origin; self.genKey = genKey; self.source = source
        phase = .new; due = 0; interval = 0; self.ease = ease; reps = 0; lapses = 0; step = 0
        suspended = false; flag = false; self.createdAt = createdAt
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        deckID = try c.decode(String.self, forKey: .deckID)
        noteID = c.value(.noteID, id)
        ord = c.value(.ord, 0)
        type = c.value(.type, FlashCardType.basic)
        front = c.value(.front, "")
        back = c.value(.back, "")
        extra = try? c.decodeIfPresent(String.self, forKey: .extra)
        tags = c.value(.tags, [String]())
        origin = c.value(.origin, FlashOrigin.manual)
        genKey = try? c.decodeIfPresent(String.self, forKey: .genKey)
        source = try? c.decodeIfPresent(FlashSource.self, forKey: .source)
        phase = c.value(.phase, FlashPhase.new)
        due = c.value(.due, 0)
        interval = c.value(.interval, 0)
        ease = c.value(.ease, 2.5)
        reps = c.value(.reps, 0)
        lapses = c.value(.lapses, 0)
        step = c.value(.step, 0)
        lastReview = try? c.decodeIfPresent(Int.self, forKey: .lastReview)
        suspended = c.value(.suspended, false)
        buriedUntil = try? c.decodeIfPresent(Int.self, forKey: .buriedUntil)
        flag = c.value(.flag, false)
        createdAt = c.value(.createdAt, 0)
    }
}

struct FlashLogEntry: Codable, Equatable, Sendable {
    var cardID: String
    var deckID: String
    var at: Int
    var rating: Int
    var prevPhase: FlashPhase
    var interval: Int
}

struct FlashStore: Codable, Equatable, Sendable {
    var version = 1
    var decks: [FlashDeck] = []
    var cards: [FlashCard] = []
    var log: [FlashLogEntry] = []
    /// Deck-ID → Tagesschlüssel der zuletzt gesendeten Erinnerung.
    var notified: [String: String] = [:]

    enum CodingKeys: String, CodingKey { case version, decks, cards, log, notified }

    init() {}

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        decks = Self.lossy(c, .decks)
        cards = Self.lossy(c, .cards)
        log = Self.lossy(c, .log)
        notified = c.value(.notified, [String: String]())
        let ids = Set(decks.map(\.id))
        cards = cards.filter { ids.contains($0.deckID) }
    }

    /// Liest eine Liste und überspringt einzelne kaputte Einträge.
    private static func lossy<T: Decodable>(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> [T] {
        guard var list = try? c.nestedUnkeyedContainer(forKey: key) else { return [] }
        var out: [T] = []
        while !list.isEmpty {
            if let item = try? list.decode(T.self) { out.append(item) } else { _ = try? list.decode(AnyDecodable.self) }
        }
        return out
    }
}

private struct AnyDecodable: Decodable {
    init(from decoder: any Decoder) throws {}
}

enum Flash {
    static let day = 86_400_000
    static let minute = 60_000
    static let rolloverHours = 4
    static let learnAheadMs = 20 * 60_000
    static let maxLog = 20_000

    static func newID() -> String { UUID().uuidString.lowercased() }
    static func nowMs(_ date: Date = Date()) -> Int { Int((date.timeIntervalSince1970 * 1000).rounded()) }
    /// Minuten östlich von UTC.
    static func tzMinutes(_ date: Date = Date()) -> Int { TimeZone.current.secondsFromGMT(for: date) / 60 }

    static func floorDiv(_ a: Int, _ b: Int) -> Int {
        let q = a / b
        return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q
    }
}
