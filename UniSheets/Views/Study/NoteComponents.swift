import SwiftUI

/// Lernnotizen einer Datei: Überblick, Themen-Kurzfassungen, wichtige Punkte, Formeln, Begriffe,
/// Aufgaben und Klausurhinweise. Wird in der Stichpunkt-Karte und im Lernzettel genutzt.
struct DocumentNotesView: View {
    let moduleID: UUID
    let document: IndexedDocument
    let canJump: Bool
    var showsOverview = true
    var onJump: (Int) -> Void
    var onSelectTopic: ((UUID, Int) -> Void)?

    @Environment(AppModel.self) private var model

    private var notes: DocumentNotes { document.notes ?? .empty }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            if document.notes == nil {
                Text("Für diese Datei gibt es noch keine Lernnotizen. Sie entstehen bei der nächsten Analyse automatisch.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
            if showsOverview, !notes.bestOverview.isEmpty {
                CardSection(title: "Überblick") {
                    OverviewText(text: notes.bestOverview, isAI: notes.aiOverview?.isEmpty == false)
                }
            }
            if !notes.examHints.isEmpty {
                CardSection(title: "Klausurhinweise") {
                    ForEach(notes.examHints) { point in
                        HintRow(point: point, canJump: canJump, onJump: onJump)
                    }
                }
            }
            if !notes.tasks.isEmpty {
                CardSection(title: notes.tasks.count == 1 ? "Aufgabe" : "Aufgaben") {
                    ForEach(notes.tasks) { task in
                        TaskRow(moduleID: moduleID, documentPath: document.relativePath, task: task,
                                canJump: canJump, onJump: onJump)
                    }
                }
            }
            if !notes.digests.isEmpty, notes.tasks.isEmpty {
                CardSection(title: "Themen") {
                    ForEach(notes.digests) { digest in
                        DigestRow(moduleID: moduleID, documentPath: document.relativePath, digest: digest,
                                  canJump: canJump, onJump: onJump, onSelect: onSelectTopic)
                    }
                }
            }
            if !notes.importantPoints.isEmpty {
                CardSection(title: "Wichtige Punkte") {
                    ForEach(notes.importantPoints) { point in
                        BulletRow(point: point, canJump: canJump, onJump: onJump)
                    }
                }
            }
            if !notes.formulas.isEmpty {
                CardSection(title: notes.formulas.count == 1 ? "Formel" : "Formeln") {
                    ForEach(notes.formulas) { formula in
                        FormulaEntryView(formula: formula, source: nil, canJump: canJump, onJump: onJump)
                    }
                }
            }
            if !notes.definitions.isEmpty {
                CardSection(title: "Begriffe") {
                    ForEach(notes.definitions) { definition in
                        DefinitionEntryView(definition: definition, source: nil, canJump: canJump, onJump: onJump)
                    }
                }
            }
            if !document.keywords.isEmpty {
                CardSection(title: "Schlüsselbegriffe") {
                    KeywordChips(keywords: Array(document.keywords.prefix(12)))
                }
            }
        }
    }
}

/// Fließtext mit dezenter Herkunftsmarke („Apple Intelligence“), wenn er vom lokalen Modell stammt.
struct OverviewText: View {
    let text: String
    let isAI: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(text)
                .font(.system(size: 13))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            if isAI {
                Label("Formuliert mit Apple Intelligence auf deinem Mac", systemImage: "sparkles")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

/// Kurzfassung eines Themas mit Lernstatus und Seitensprung.
struct DigestRow: View {
    let moduleID: UUID
    let documentPath: String
    let digest: TopicDigest
    let canJump: Bool
    var onJump: (Int) -> Void
    var onSelect: ((UUID, Int) -> Void)?
    @Environment(AppModel.self) private var model

    var body: some View {
        let status = model.study.progress(for: moduleID).status(documentPath: documentPath, topicTitle: digest.title)
        HStack(alignment: .top, spacing: Theme.Spacing.xs) {
            TopicStatusButton(status: status) { next in
                model.study.setStatus(next, documentPath: documentPath, topicTitle: digest.title, in: moduleID)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Button {
                        if let onSelect { onSelect(digest.topicID, digest.pageIndex) } else { onJump(digest.pageIndex) }
                    } label: {
                        Text(digest.title)
                            .font(.system(size: 13, weight: .medium))
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    PageButton(pageIndex: digest.pageIndex, canJump: canJump, onJump: onJump)
                }
                Text(digest.aiSummary ?? digest.summary)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 3)
    }
}

/// Kreis-Schalter für den Lernstatus: Offen → Verstanden → Wiederholen → Offen.
struct TopicStatusButton: View {
    let status: TopicStatus
    var onChange: (TopicStatus) -> Void
    @Environment(\.themeContext) private var theme

    var body: some View {
        Button { onChange(status.next) } label: {
            Image(systemName: status.systemImage)
                .font(.system(size: 13))
                .foregroundStyle(status == .understood ? AnyShapeStyle(theme.accent) : AnyShapeStyle(.tertiary))
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Lernstatus: \(status.label) – klicken zum Ändern")
        .accessibilityLabel("Lernstatus")
        .accessibilityValue(status.label)
    }
}

struct HintRow: View {
    let point: KeyPoint
    let canJump: Bool
    var onJump: (Int) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(point.text)
                .font(.system(size: 13, weight: .medium))
                .lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            PageButton(pageIndex: point.pageIndex, canJump: canJump, onJump: onJump)
        }
    }
}

/// Aufgabe mit Haken zum Abhaken, Teilaufgaben und Punkten.
struct TaskRow: View {
    let moduleID: UUID
    let documentPath: String
    let task: ExerciseTask
    let canJump: Bool
    var onJump: (Int) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme

    var body: some View {
        let done = model.study.progress(for: moduleID).doneTasks
            .contains(StudyProgress.taskKey(documentPath: documentPath, number: task.number))
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
            Button { model.study.toggleTask(documentPath: documentPath, number: task.number, in: moduleID) } label: {
                Image(systemName: done ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13))
                    .foregroundStyle(done ? AnyShapeStyle(theme.accent) : AnyShapeStyle(.tertiary))
            }
            .buttonStyle(.plain)
            .help(done ? "Als offen markieren" : "Als erledigt markieren")
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title.isEmpty ? "Aufgabe \(task.number)" : "Aufgabe \(task.number): \(task.title)")
                    .font(.system(size: 13, weight: .medium))
                    .strikethrough(done, color: .secondary)
                    .foregroundStyle(done ? .secondary : .primary)
                if !metaText.isEmpty {
                    Text(metaText)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PageButton(pageIndex: task.pageIndex, canJump: canJump, onJump: onJump)
        }
        .padding(.vertical, 2)
    }

    private var metaText: String {
        var parts: [String] = []
        if !task.parts.isEmpty { parts.append("Teilaufgaben " + task.parts.map { "\($0))" }.joined(separator: " ")) }
        if let points = task.points { parts.append("\(NotesBuilder.format(points)) Punkte") }
        return parts.joined(separator: " · ")
    }
}

/// Formel mit Bezeichnung, Formelzeichen und Quelle.
struct FormulaEntryView: View {
    let formula: FormulaEntry
    /// Quelle („VL 3: Batteriesysteme“), nur in der Formelsammlung.
    let source: String?
    let canJump: Bool
    var onJump: (Int) -> Void
    @Environment(\.themeContext) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                if let label = formula.label {
                    Text(label)
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Spacer(minLength: 0)
                }
                PageButton(pageIndex: formula.pageIndex, canJump: canJump, onJump: onJump)
            }
            Text(formula.expression)
                .font(.system(size: 14, design: .serif))
                .italic()
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !formula.symbols.isEmpty {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(formula.symbols, id: \.self) { symbol in
                        Text(symbol)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let footer = source ?? formula.topicTitle {
                Text(footer)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(Theme.Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(.primary.opacity(theme.hairline), lineWidth: 0.75))
    }
}

/// Begriff mit Erklärung (Akzentstrich links).
struct DefinitionEntryView: View {
    let definition: DefinitionEntry
    let source: String?
    let canJump: Bool
    var onJump: (Int) -> Void
    @Environment(\.themeContext) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.s) {
            Capsule()
                .fill(theme.accent.opacity(0.7))
                .frame(width: 2.5)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(definition.term)
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    PageButton(pageIndex: definition.pageIndex, canJump: canJump, onJump: onJump)
                }
                Text(definition.explanation)
                    .font(.system(size: 12.5))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let source {
                    Text(source)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(Theme.Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.035)))
    }
}
