import Foundation

/// Text-Bausteine für den Klausurtermin im Modul-Header (reine Funktionen, testbar).
enum ExamCountdown {
    enum Urgency: Equatable, Sendable {
        /// Mehr als 14 Tage.
        case calm
        /// 3…14 Tage.
        case soon
        /// Heute bis in 2 Tagen.
        case imminent
        /// Termin liegt in der Vergangenheit.
        case past
    }

    /// „in 23 Tagen“, „in 2 Wochen“ … „morgen“, „heute“, „vor 3 Tagen“.
    /// Gerechnet wird in Kalendertagen, damit „morgen“ auch um 23 Uhr stimmt.
    static func relativeText(to exam: ExamDate, now: Date, calendar: Calendar = .current) -> String {
        let days = dayDifference(to: exam.date, now: now, calendar: calendar)
        if days == 0 {
            if exam.hasTime, exam.date < now { return "heute, bereits vorbei" }
            if exam.hasTime {
                let minutes = Int(exam.date.timeIntervalSince(now) / 60)
                if minutes < 60 { return "in \(max(1, minutes)) min" }
                let hours = minutes / 60
                return hours == 1 ? "in 1 Stunde" : "in \(hours) Stunden"
            }
            return "heute"
        }
        switch days {
        case 1: return "morgen"
        case 2: return "übermorgen"
        case 3..<21: return "in \(days) Tagen"
        case 21..<70:
            let weeks = Int((Double(days) / 7).rounded())
            return "in \(weeks) Wochen"
        case 70...:
            let months = Int((Double(days) / 30.4).rounded())
            return months == 1 ? "in 1 Monat" : "in \(months) Monaten"
        case -1: return "gestern"
        default: return "vor \(-days) Tagen"
        }
    }

    static func urgency(of exam: ExamDate, now: Date, calendar: Calendar = .current) -> Urgency {
        let days = dayDifference(to: exam.date, now: now, calendar: calendar)
        if days < 0 || (days == 0 && exam.hasTime && exam.date < now) { return .past }
        if days <= 2 { return .imminent }
        if days <= 14 { return .soon }
        return .calm
    }

    /// „Mo, 12. Feb. 2027 · 10:00“ (Jahr nur, wenn es nicht das aktuelle ist).
    static func dateText(for exam: ExamDate, now: Date, calendar: Calendar = .current,
                         locale: Locale = Locale(identifier: "de_DE")) -> String {
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .weekday(.abbreviated).day().month(.abbreviated)
        if calendar.component(.year, from: exam.date) != calendar.component(.year, from: now) {
            style = style.year()
        }
        var text = exam.date.formatted(style)
        if exam.hasTime {
            let time = exam.date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
                .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
            text += " · \(time)"
        }
        return text
    }

    static func dayDifference(to date: Date, now: Date, calendar: Calendar = .current) -> Int {
        let start = calendar.startOfDay(for: now)
        let end = calendar.startOfDay(for: date)
        return calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }
}
