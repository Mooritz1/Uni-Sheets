import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Klausurtermin-Pill im Modul-Header: „Klausur · Mo, 12. Feb. · 10:00 · in 23 Tagen“.
/// Klick öffnet den Editor; eine Prüfungsplan-PDF oder ein Screenshot kann direkt auf die Pill gezogen werden.
struct ExamDatePill: View {
    let moduleID: UUID
    let moduleTitle: String
    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme
    @State private var showsEditor = false
    @State private var hovering = false
    @State private var dropTargeted = false
    /// Datei, die per Drag & Drop kam – der Editor wertet sie beim Öffnen aus.
    @State private var droppedFile: URL?

    var body: some View {
        let exam = model.analysis.index(for: moduleID)?.examDate
        Button { showsEditor = true } label: {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                label(exam: exam, now: context.date)
            }
            .padding(.horizontal, Theme.Spacing.s)
            .padding(.vertical, 6)
            .background(Capsule().fill(.primary.opacity(hovering || dropTargeted ? 0.05 : 0)))
            .glassCapsule()
            .overlay(Capsule().stroke(theme.accent.opacity(dropTargeted ? 0.6 : 0), lineWidth: 1.2))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(exam == nil ? "Klausurtermin festlegen oder Prüfungsplan hierher ziehen"
                          : "Klausurtermin bearbeiten · Prüfungsplan hierher ziehen")
        .popover(isPresented: $showsEditor, arrowEdge: .bottom) {
            ExamDateEditor(moduleID: moduleID, moduleTitle: moduleTitle, droppedFile: $droppedFile) {
                showsEditor = false
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: \.isFileURL) else { return false }
            droppedFile = url
            showsEditor = true
            return true
        } isTargeted: { dropTargeted = $0 }
        .animation(theme.reduceMotion ? nil : Theme.Motion.hover, value: hovering)
        .accessibilityLabel(exam.map { "Klausurtermin \(ExamCountdown.dateText(for: $0, now: .now)), \(ExamCountdown.relativeText(to: $0, now: .now))" }
                            ?? "Klausurtermin festlegen")
    }

    @ViewBuilder
    private func label(exam: ExamDate?, now: Date) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            if let exam {
                let urgency = ExamCountdown.urgency(of: exam, now: now)
                UrgencyDot(urgency: urgency)
                Text("Klausur")
                    .foregroundStyle(.secondary)
                Text(ExamCountdown.dateText(for: exam, now: now))
                    .fontWeight(.medium)
                Text("·").foregroundStyle(.tertiary)
                Text(ExamCountdown.relativeText(to: exam, now: now))
                    .foregroundStyle(urgency == .past ? .tertiary : .secondary)
                    .contentTransition(.numericText())
                if exam.calendarEventIdentifier != nil {
                    Image(systemName: "calendar.badge.checkmark")
                        .foregroundStyle(.tertiary)
                        .help("Im Apple Kalender eingetragen")
                }
            } else {
                Image(systemName: "calendar.badge.plus")
                    .foregroundStyle(.secondary)
                Text("Klausurtermin festlegen")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 12))
        .monospacedDigit()
    }
}

/// Kleiner Punkt: ruhig = keiner, bald = Kontur, kurz bevor = gefüllt (Akzentfarbe).
private struct UrgencyDot: View {
    var urgency: ExamCountdown.Urgency
    @Environment(\.themeContext) private var theme

    var body: some View {
        switch urgency {
        case .calm:
            Image(systemName: "calendar").foregroundStyle(.secondary)
        case .soon:
            Circle().stroke(theme.accent, lineWidth: 1.2).frame(width: 7, height: 7)
        case .imminent:
            Circle().fill(theme.accent).frame(width: 7, height: 7)
                .shadow(color: theme.accent.opacity(0.5), radius: 3)
        case .past:
            Image(systemName: "checkmark.circle").foregroundStyle(.tertiary)
        }
    }
}

/// Popover zum Bearbeiten des Klausurtermins: Datum/Uhrzeit, Dauer, Raum, Erkennung aus
/// Prüfungsplan (PDF/Bild), Export in den Apple Kalender, Entfernen.
struct ExamDateEditor: View {
    let moduleID: UUID
    let moduleTitle: String
    @Binding var droppedFile: URL?
    var dismiss: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme
    @State private var date = Self.defaultDate()
    @State private var hasTime = true
    @State private var durationMinutes = ExamEventDraft.defaultDurationMinutes
    @State private var hasDuration = false
    @State private var location = ""
    @State private var source: ExamDate.Source = .manual
    @State private var candidates: [ExamDateCandidate] = []
    @State private var scannedFileName: String?
    @State private var busy = false
    @State private var message: String?
    @State private var confirmsRemoval = false
    @State private var loaded = false

    private var existing: ExamDate? { model.analysis.index(for: moduleID)?.examDate }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text("Klausurtermin")
                .font(.system(size: 14, weight: .semibold))

            Grid(alignment: .leading, horizontalSpacing: Theme.Spacing.s, verticalSpacing: Theme.Spacing.xs) {
                GridRow {
                    Text("Datum").foregroundStyle(.secondary)
                    DatePicker("Datum", selection: $date, displayedComponents: hasTime ? [.date, .hourAndMinute] : [.date])
                        .labelsHidden()
                        .datePickerStyle(.field)
                }
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    Toggle("Uhrzeit bekannt", isOn: $hasTime)
                }
                GridRow {
                    Text("Dauer").foregroundStyle(.secondary)
                    HStack {
                        Toggle("", isOn: $hasDuration).labelsHidden()
                        Stepper("\(durationMinutes) min", value: $durationMinutes, in: 15...360, step: 15)
                            .disabled(!hasDuration)
                            .opacity(hasDuration ? 1 : 0.45)
                    }
                    .disabled(!hasTime)
                }
                GridRow {
                    Text("Raum").foregroundStyle(.secondary)
                    TextField("optional, z. B. HS 3", text: $location)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)
                }
            }
            .font(.system(size: 12.5))

            if source != .manual {
                Label(source == .extractedFromImage ? "Aus Bild erkannt – bitte kurz prüfen"
                                                    : "Aus PDF erkannt – bitte kurz prüfen",
                      systemImage: "sparkle.magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            candidateList

            Divider().opacity(0.5)

            HStack(spacing: Theme.Spacing.xs) {
                Button {
                    Task { await pickAndScan() }
                } label: {
                    Label("Aus Prüfungsplan erkennen…", systemImage: "doc.viewfinder")
                }
                .help("PDF oder Screenshot eines Prüfungsplans wählen (oder auf die Klausur-Pill ziehen)")
                Spacer()
                if busy { ProgressView().controlSize(.small) }
            }

            HStack(spacing: Theme.Spacing.xs) {
                if existing != nil {
                    Button("Entfernen", role: .destructive) { confirmsRemoval = true }
                }
                Spacer()
                Button {
                    Task { await save(exportToCalendar: true) }
                } label: {
                    Label(existing?.calendarEventIdentifier == nil ? "Speichern & in Kalender" : "Speichern & Kalender aktualisieren",
                          systemImage: "calendar.badge.plus")
                }
                Button("Speichern") { Task { await save(exportToCalendar: false) } }
                    .keyboardShortcut(.defaultAction)
            }
            .disabled(busy)

            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Theme.Spacing.m)
        .frame(width: 380)
        .onAppear(perform: loadExisting)
        .task(id: droppedFile) {
            guard let file = droppedFile else { return }
            droppedFile = nil
            await scan(file)
        }
        .confirmationDialog("Klausurtermin entfernen?", isPresented: $confirmsRemoval) {
            if existing?.calendarEventIdentifier != nil {
                Button("Entfernen und aus Kalender löschen", role: .destructive) { Task { await remove(calendar: true) } }
                Button("Nur hier entfernen") { Task { await remove(calendar: false) } }
            } else {
                Button("Entfernen", role: .destructive) { Task { await remove(calendar: false) } }
            }
            Button("Abbrechen", role: .cancel) {}
        }
    }

    @ViewBuilder
    private var candidateList: some View {
        if !candidates.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(scannedFileName.map { "Gefunden in „\($0)“" } ?? "Gefundene Termine")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(candidates.prefix(5)) { candidate in
                    Button { apply(candidate) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                            Text(ExamCountdown.dateText(for: candidate.examDate, now: .now))
                                .font(.system(size: 12, weight: .medium).monospacedDigit())
                            Text(candidate.snippet)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Text("\(Int((candidate.confidence * 100).rounded())) %")
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(.primary.opacity(isApplied(candidate) ? 0.08 : 0.03)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Logik

    private static func defaultDate() -> Date {
        let calendar = Calendar.current
        let inTwoWeeks = calendar.date(byAdding: .day, value: 14, to: .now) ?? .now
        return calendar.date(bySettingHour: 10, minute: 0, second: 0, of: inTwoWeeks) ?? inTwoWeeks
    }

    private func loadExisting() {
        guard !loaded else { return }
        loaded = true
        guard let exam = existing else { return }
        date = exam.date
        hasTime = exam.hasTime
        hasDuration = exam.durationMinutes != nil
        durationMinutes = exam.durationMinutes ?? ExamEventDraft.defaultDurationMinutes
        location = exam.location ?? ""
        source = exam.source
    }

    private func apply(_ candidate: ExamDateCandidate) {
        let exam = candidate.examDate
        date = exam.date
        hasTime = exam.hasTime
        hasDuration = exam.durationMinutes != nil
        if let minutes = exam.durationMinutes { durationMinutes = minutes }
        if let room = exam.location, !room.isEmpty { location = room }
        source = exam.source
    }

    private func isApplied(_ candidate: ExamDateCandidate) -> Bool {
        candidate.examDate.date == date && candidate.examDate.hasTime == hasTime
    }

    private func pickAndScan() async {
        let panel = NSOpenPanel()
        panel.message = "Prüfungsplan (PDF) oder Screenshot wählen"
        panel.prompt = "Erkennen"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.pdf, .image]
        let response = await withCheckedContinuation { continuation in
            panel.begin { continuation.resume(returning: $0) }
        }
        guard response == .OK, let url = panel.url else { return }
        await scan(url)
    }

    private func scan(_ url: URL) async {
        busy = true
        message = nil
        defer { busy = false }
        scannedFileName = url.lastPathComponent
        do {
            let found = try await model.analysis.examCandidates(fromFileAt: url, for: moduleID)
            candidates = found
            if let best = found.first {
                apply(best)
                message = found.count > 1 ? "Bester Treffer übernommen. Andere Termine oben antippen." : nil
            } else {
                message = "In „\(url.lastPathComponent)“ wurde kein Datum gefunden."
            }
        } catch {
            candidates = []
            message = "Datei konnte nicht gelesen werden: \(error.localizedDescription)"
        }
    }

    private func makeExam() -> ExamDate {
        var value = date
        if !hasTime { value = Calendar.current.startOfDay(for: date) }
        let room = location.trimmingCharacters(in: .whitespacesAndNewlines)
        return ExamDate(date: value, hasTime: hasTime,
                        durationMinutes: hasTime && hasDuration ? durationMinutes : nil,
                        location: room.isEmpty ? nil : room,
                        source: source,
                        calendarEventIdentifier: existing?.calendarEventIdentifier)
    }

    private func save(exportToCalendar: Bool) async {
        busy = true
        defer { busy = false }
        await model.analysis.setExamDate(makeExam(), for: moduleID)
        if exportToCalendar {
            do {
                try await model.analysis.exportExamToCalendar(for: moduleID)
            } catch {
                message = error.localizedDescription
                return
            }
        }
        dismiss()
    }

    private func remove(calendar: Bool) async {
        busy = true
        defer { busy = false }
        await model.analysis.setExamDate(nil, for: moduleID, removeCalendarEvent: calendar)
        dismiss()
    }
}
