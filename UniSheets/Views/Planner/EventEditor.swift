import SwiftUI

/// Anlegen und Bearbeiten eines Termins (Popover bzw. Sheet).
struct EventEditor: View {
    let event: ModuleEvent?
    let hasFolderSupport: Bool
    var onSave: (ModuleEvent, Bool) -> Void
    var onCancel: () -> Void
    var onDelete: (() -> Void)?

    @State private var title: String
    @State private var hasDate: Bool
    @State private var date: Date
    @State private var hasTime: Bool
    @State private var duration: Int
    @State private var location: String
    @State private var note: String
    @State private var createsFolder = true

    init(event: ModuleEvent?, hasFolderSupport: Bool,
         onSave: @escaping (ModuleEvent, Bool) -> Void, onCancel: @escaping () -> Void, onDelete: (() -> Void)? = nil) {
        self.event = event
        self.hasFolderSupport = hasFolderSupport
        self.onSave = onSave
        self.onCancel = onCancel
        self.onDelete = onDelete
        _title = State(initialValue: event?.title ?? "")
        _hasDate = State(initialValue: event == nil ? true : event?.date != nil)
        _date = State(initialValue: event?.date ?? Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now)
        _hasTime = State(initialValue: event?.hasTime ?? false)
        _duration = State(initialValue: event?.durationMinutes ?? 60)
        _location = State(initialValue: event?.location ?? "")
        _note = State(initialValue: event?.note ?? "")
    }

    private var canSave: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text(event == nil ? "Neuer Termin" : "Termin bearbeiten")
                .font(.system(size: 14, weight: .semibold))
            TextField("Titel, z. B. Vorleistung", text: $title)
                .textFieldStyle(.roundedBorder)
            if event == nil {
                HStack(spacing: 6) {
                    ForEach(ModuleEvent.titleSuggestions, id: \.self) { suggestion in
                        Button(suggestion) { title = suggestion }
                            .buttonStyle(.plain)
                            .font(.system(size: 11))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .glassCapsule(interactive: true)
                    }
                }
            }
            Toggle("Datum", isOn: $hasDate)
            if hasDate {
                DatePicker("", selection: $date, displayedComponents: hasTime ? [.date, .hourAndMinute] : [.date])
                    .labelsHidden()
                Toggle("Uhrzeit", isOn: $hasTime)
                if hasTime {
                    Stepper("Dauer: \(duration) Min.", value: $duration, in: 15...480, step: 15)
                }
            }
            TextField("Ort (optional)", text: $location).textFieldStyle(.roundedBorder)
            TextField("Notiz (optional)", text: $note, axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
            if event == nil, hasFolderSupport {
                Toggle("Ordner im Modul anlegen", isOn: $createsFolder)
                    .help("Legt einen Unterordner mit dem Titel im Modul-Ordner an.")
            }
            HStack {
                if let onDelete {
                    Button("Löschen", role: .destructive, action: onDelete)
                        .help("Entfernt nur den Termin; der Ordner mit den Dateien bleibt im Finder.")
                }
                Spacer()
                Button("Abbrechen", action: onCancel).keyboardShortcut(.cancelAction)
                Button(event == nil ? "Anlegen" : "Sichern") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .padding(Theme.Spacing.m)
        .frame(width: 340)
    }

    private func save() {
        var result = event ?? ModuleEvent(title: "")
        result.title = title.trimmingCharacters(in: .whitespaces)
        result.date = hasDate ? date : nil
        result.hasTime = hasDate && hasTime
        result.durationMinutes = result.hasTime ? duration : nil
        result.location = location.trimmingCharacters(in: .whitespaces).isEmpty ? nil : location.trimmingCharacters(in: .whitespaces)
        result.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        onSave(result, createsFolder && hasFolderSupport)
    }
}
