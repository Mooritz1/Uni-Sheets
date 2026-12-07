import EventKit
import Foundation

/// Inhalt eines Kalendereintrags für eine Klausur (rein, testbar ohne Kalenderzugriff).
struct ExamEventDraft: Sendable, Equatable {
    var title: String
    var startDate: Date
    var endDate: Date
    var isAllDay: Bool
    var location: String?
    var notes: String
    /// Erinnerungen relativ zum Start (Sekunden, negativ = vorher).
    var alarmOffsets: [TimeInterval]

    static let defaultDurationMinutes = 90

    /// Beliebiger Termin (Vorleistung, Praktikum …) mit eigenem Titel.
    init(title: String, date: Date, hasTime: Bool, durationMinutes: Int?, location: String?,
         notes: String = "Erstellt von Uni-Sheets.", calendar: Calendar = .current) {
        self.title = title
        self.location = location
        self.notes = notes
        if hasTime {
            isAllDay = false
            startDate = date
            endDate = date.addingTimeInterval(TimeInterval((durationMinutes ?? 60) * 60))
            alarmOffsets = [-86_400, -2 * 3_600]
        } else {
            isAllDay = true
            startDate = calendar.startOfDay(for: date)
            endDate = calendar.date(byAdding: .day, value: 1, to: startDate) ?? startDate.addingTimeInterval(86_400)
            alarmOffsets = [-3 * 86_400, -6 * 3_600]
        }
    }

    init(moduleName: String, exam: ExamDate, calendar: Calendar = .current) {
        title = "Klausur: \(moduleName)"
        location = exam.location
        notes = "Erstellt von Uni-Sheets."
        if exam.hasTime {
            isAllDay = false
            startDate = exam.date
            endDate = exam.date.addingTimeInterval(TimeInterval((exam.durationMinutes ?? Self.defaultDurationMinutes) * 60))
            alarmOffsets = [-7 * 86_400, -86_400, -2 * 3_600]
        } else {
            isAllDay = true
            startDate = calendar.startOfDay(for: exam.date)
            endDate = calendar.date(byAdding: .day, value: 1, to: startDate) ?? startDate.addingTimeInterval(86_400)
            // Ganztägig: Erinnerung eine Woche vorher und am Vortag um 18 Uhr (−6 h relativ zum Tagesbeginn).
            alarmOffsets = [-7 * 86_400, -6 * 3_600]
        }
    }
}

/// Export von Klausurterminen in den Apple Kalender (EventKit).
///
/// Nutzt Vollzugriff, damit ein bereits exportierter Termin über seinen Identifier wiedergefunden
/// und aktualisiert statt doppelt angelegt wird. Die Usage-Texte stehen in `project.yml`.
actor ExamCalendarExporter {
    enum ExportError: LocalizedError {
        case accessDenied
        case noCalendar

        var errorDescription: String? {
            switch self {
            case .accessDenied:
                "Kein Zugriff auf den Kalender. Bitte in den Systemeinstellungen › Datenschutz & Sicherheit › Kalender für Uni-Sheets erlauben."
            case .noCalendar:
                "Es wurde kein Kalender für neue Termine gefunden."
            }
        }
    }

    private let store = EKEventStore()

    /// Kalenderzugriff bereits erteilt (dann ohne Rückfrage aktualisieren).
    nonisolated static var hasAccess: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    /// Fragt (falls nötig) nach Kalenderzugriff.
    func requestAccess() async throws {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            return
        case .notDetermined:
            // Callback-Variante: vermeidet, den (nicht Sendable) Store aus dem Actor heraus zu reichen.
            let granted: Bool = try await withCheckedThrowingContinuation { continuation in
                store.requestFullAccessToEvents { granted, error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: granted) }
                }
            }
            guard granted else { throw ExportError.accessDenied }
        default:
            throw ExportError.accessDenied
        }
    }

    /// Legt den Termin an bzw. aktualisiert den zuvor exportierten. Liefert den Event-Identifier,
    /// der in `ExamDate.calendarEventIdentifier` gespeichert wird.
    func export(_ exam: ExamDate, moduleName: String) async throws -> String {
        try await export(ExamEventDraft(moduleName: moduleName, exam: exam), existingIdentifier: exam.calendarEventIdentifier)
    }

    /// Gemeinsamer Weg für Klausur und freie Termine.
    func export(_ draft: ExamEventDraft, existingIdentifier: String?) async throws -> String {
        try await requestAccess()
        let event: EKEvent
        if let identifier = existingIdentifier, let existing = store.event(withIdentifier: identifier) {
            event = existing
        } else {
            guard let calendar = store.defaultCalendarForNewEvents else { throw ExportError.noCalendar }
            event = EKEvent(eventStore: store)
            event.calendar = calendar
        }
        event.title = draft.title
        event.startDate = draft.startDate
        event.endDate = draft.endDate
        event.isAllDay = draft.isAllDay
        event.location = draft.location
        event.notes = draft.notes
        event.alarms = draft.alarmOffsets.map { EKAlarm(relativeOffset: $0) }
        try store.save(event, span: .thisEvent, commit: true)
        guard let identifier = event.eventIdentifier else { throw ExportError.noCalendar }
        return identifier
    }

    /// Entfernt einen zuvor exportierten Termin (z. B. wenn der Klausurtermin gelöscht wird).
    func removeEvent(identifier: String) async throws {
        try await requestAccess()
        guard let event = store.event(withIdentifier: identifier) else { return }
        try store.remove(event, span: .thisEvent, commit: true)
    }
}
