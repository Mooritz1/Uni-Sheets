import Foundation

/// Geplanter KI-Durchlauf, z. B. jede Nacht von 01:00 bis 07:00 (Spiegel: `windows/src/core/localai/schedule.ts`).
/// Der Durchlauf arbeitet nur, solange das Fenster offen ist und der Mac am Netzteil hängt (siehe `AIPower`).
struct AISchedule: Codable, Equatable, Sendable {
    var enabled = false
    /// Beginn und Ende in Minuten nach Mitternacht. Ende vor Beginn = über Mitternacht.
    var startMinutes = 60
    var endMinutes = 420
    /// Tagsüber nicht auswerten: Die KI arbeitet nur im geplanten Zeitraum (Rechner bleibt frei).
    var onlyInWindow = false
    /// Im Zeitraum gründlicher auswerten (Voreinstellung „Gründlich“), Zeit spielt nachts keine Rolle.
    var thorough = false
    /// Mac für den Durchlauf nicht einschlafen lassen, auch zugeklappt (nur am Netzteil und solange noch Dateien offen sind).
    var keepAwake = true
    /// Beim nächsten Durchlauf einmal alles verwerfen und vollständig neu auswerten.
    var redoAllNext = false
    /// Tagsüber schon ausgewertete Dateien nachts noch einmal auswerten (Tiefenanalyse, Nachtmodell). Standard aus: Jede Datei
    /// wird sonst nur einmal ausgewertet (Moritz, 2026-12-28). Ersetzt `upgradeToNightModel`, das von selbst an war.
    var improveDayFiles = false
    /// Tiefenanalyse: Dateien, die nachts drankommen, ausführlich auswerten (ohne Organisatorisches und Wiederholungen).
    var deepAnalysis = true
    /// Nachts je Datei ausführliche Lernkarten vorbereiten („Karten erzeugen“ übernimmt sie ohne Wartezeit).
    var prepareCards = true
    /// Nachts das Modul-Wissen (`Kontext/…/Modul.md`) verbessern: Kurzbeschreibung und belegte Notizen.
    var improveKnowledge = true
    /// Optional: Speicherverbraucher beenden, solange das große Nachtmodell auswertet (Standard: aus, siehe `MemoryRelief`).
    var freeMemory = MemoryReliefSettings()

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AISchedule()
        func minutes(_ k: CodingKeys, _ def: Int) -> Int { min(1_439, max(0, (try? c.decodeIfPresent(Int.self, forKey: k)) ?? def)) }
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? d.enabled
        startMinutes = minutes(.startMinutes, d.startMinutes)
        endMinutes = minutes(.endMinutes, d.endMinutes)
        onlyInWindow = (try? c.decodeIfPresent(Bool.self, forKey: .onlyInWindow)) ?? d.onlyInWindow
        thorough = (try? c.decodeIfPresent(Bool.self, forKey: .thorough)) ?? d.thorough
        keepAwake = (try? c.decodeIfPresent(Bool.self, forKey: .keepAwake)) ?? d.keepAwake
        redoAllNext = (try? c.decodeIfPresent(Bool.self, forKey: .redoAllNext)) ?? d.redoAllNext
        improveDayFiles = (try? c.decodeIfPresent(Bool.self, forKey: .improveDayFiles)) ?? d.improveDayFiles
        deepAnalysis = (try? c.decodeIfPresent(Bool.self, forKey: .deepAnalysis)) ?? d.deepAnalysis
        prepareCards = (try? c.decodeIfPresent(Bool.self, forKey: .prepareCards)) ?? d.prepareCards
        improveKnowledge = (try? c.decodeIfPresent(Bool.self, forKey: .improveKnowledge)) ?? d.improveKnowledge
        freeMemory = (try? c.decodeIfPresent(MemoryReliefSettings.self, forKey: .freeMemory)) ?? d.freeMemory
    }

    /// Länge des Zeitraums in Minuten (gleiche Uhrzeiten = 24 Stunden).
    var durationMinutes: Int {
        let d = (endMinutes - startMinutes + 1_440) % 1_440
        return d == 0 ? 1_440 : d
    }

    /// Beginn des Zeitraums, in dem `date` liegt, sonst nil.
    func windowStart(containing date: Date, calendar: Calendar = .current) -> Date? {
        guard enabled else { return nil }
        let day = calendar.startOfDay(for: date)
        for offset in [0, -1] {
            guard let base = calendar.date(byAdding: .day, value: offset, to: day),
                  let start = calendar.date(byAdding: .minute, value: startMinutes, to: base),
                  let end = calendar.date(byAdding: .minute, value: durationMinutes, to: start) else { continue }
            if date >= start && date < end { return start }
        }
        return nil
    }

    func isActive(at date: Date, calendar: Calendar = .current) -> Bool { windowStart(containing: date, calendar: calendar) != nil }

    /// Ende des laufenden Zeitraums.
    func windowEnd(containing date: Date, calendar: Calendar = .current) -> Date? {
        windowStart(containing: date, calendar: calendar).flatMap { calendar.date(byAdding: .minute, value: durationMinutes, to: $0) }
    }

    /// Nächster Beginn nach `date`.
    func nextStart(after date: Date, calendar: Calendar = .current) -> Date? {
        guard enabled else { return nil }
        let day = calendar.startOfDay(for: date)
        for offset in 0...1 {
            if let base = calendar.date(byAdding: .day, value: offset, to: day),
               let start = calendar.date(byAdding: .minute, value: startMinutes, to: base), start > date { return start }
        }
        return nil
    }

    /// So lange vor dem Beginn bleibt der Mac für den Durchlauf wach (Uni-Sheets weckt ihn nie).
    static let waitAwakeHours = 6.0

    /// Beginnt der nächste Durchlauf bald genug, um bis dahin wach zu bleiben?
    func startsSoon(after date: Date, calendar: Calendar = .current) -> Bool {
        nextStart(after: date, calendar: calendar).map { $0.timeIntervalSince(date) <= Self.waitAwakeHours * 3_600 } ?? false
    }

    /// Darf die KI jetzt im Hintergrund auswerten?
    func allowsRefinement(at date: Date, calendar: Calendar = .current) -> Bool {
        !enabled || !onlyInWindow || isActive(at: date, calendar: calendar)
    }

    static func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }

    /// „Heute, 01:00 bis 07:00“ / „Läuft bis 07:00“.
    func statusText(now: Date, calendar: Calendar = .current) -> String {
        guard enabled else { return "Aus" }
        if isActive(at: now, calendar: calendar) { return "Läuft gerade, bis \(Self.clock(endMinutes))" }
        guard let next = nextStart(after: now, calendar: calendar) else { return "" }
        let day = calendar.isDate(next, inSameDayAs: now) ? "Heute" : "Morgen"
        return "\(day), \(Self.clock(startMinutes)) bis \(Self.clock(endMinutes))"
    }
}
