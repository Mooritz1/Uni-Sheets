import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Bereich „Lernzettel“ im Modul: die mit den Dateien wachsende Klausurvorbereitung.
/// Links die Gliederung (Überblick, Vorlesungen, Formelsammlung, Begriffe, Übungen, Lernkarten),
/// rechts der jeweilige Inhalt. Seitenangaben öffnen die Originaldatei an der passenden Stelle.
struct StudyGuideView: View {
    let moduleID: UUID
    let moduleTitle: String
    let index: ModuleIndex
    /// Öffnet eine Datei im Bereich „Unterlagen“ (Dokument-ID, Seite, optional Thema).
    var onOpen: (UUID, Int, UUID?) -> Void

    enum Page: Hashable {
        case overview
        case chapter(UUID)
        case contents
        case formulas
        case glossary
        case practice
        case flashcards
    }

    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme
    @State private var page: Page = .overview

    var body: some View {
        let guide = StudyGuide.make(from: index, moduleName: moduleTitle)
        HStack(spacing: 0) {
            navigation(guide)
                .frame(width: CGFloat(model.settings.moduleSidebarWidth))
                .glassCard(radius: Theme.Radius.card)
            Color.clear.frame(width: 10)
            content(guide)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassCard(radius: Theme.Radius.card)
        }
        .onChange(of: index.groups.map(\.id)) { _, ids in
            if case .chapter(let id) = page, !ids.contains(id) { page = .overview }
        }
    }

    // MARK: Gliederung

    private func navigation(_ guide: StudyGuide) -> some View {
        let progress = model.study.progress(for: moduleID)
        let due = StudyGuide.dueCards(guide.flashcards, progress: progress, at: Date()).count
        return VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    NavRow(title: "Überblick", systemImage: "square.text.square", isSelected: page == .overview) { page = .overview }
                    NavHeader(title: "Inhalte")
                    ForEach(guide.chapters) { chapter in
                        NavRow(title: chapter.title, systemImage: chapter.kind?.systemImage ?? "book",
                               badge: chapter.number.map { "VL \($0)" },
                               isSelected: page == .chapter(chapter.id)) { page = .chapter(chapter.id) }
                    }
                    NavHeader(title: "Lernen")
                    NavRow(title: "Inhaltsverzeichnis", systemImage: "list.number",
                           count: guide.contents.reduce(0) { $0 + $1.entries.count },
                           isSelected: page == .contents) { page = .contents }
                    NavRow(title: "Formelsammlung", systemImage: "function", count: guide.formulas.count,
                           isSelected: page == .formulas) { page = .formulas }
                    NavRow(title: "Begriffe", systemImage: "character.book.closed", count: guide.glossary.count,
                           isSelected: page == .glossary) { page = .glossary }
                    if !guide.practice.isEmpty {
                        NavRow(title: "Übungen & Klausuren", systemImage: "pencil.and.list.clipboard", count: guide.practice.count,
                               isSelected: page == .practice) { page = .practice }
                    }
                    NavRow(title: "Lernkarten", systemImage: "rectangle.on.rectangle.angled",
                           count: due > 0 ? due : nil, countLabel: "fällig",
                           isSelected: page == .flashcards) { page = .flashcards }
                }
                .padding(Theme.Spacing.xs)
            }
            Divider().opacity(0.4)
            Button { export(guide) } label: {
                Label("Als Markdown exportieren …", systemImage: "square.and.arrow.up")
                    .font(.system(size: 12))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Spacing.s)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Lernzettel als Markdown-Datei speichern (z. B. zum Ausdrucken oder für Notizen-Apps)")
            Button { exportCollection(guide) } label: {
                Label("Formeln & Inhalte exportieren …", systemImage: "function")
                    .font(.system(size: 12))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Spacing.s)
                    .padding(.bottom, 10)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Inhaltsverzeichnis und Formelsammlung als kompakte Markdown-Datei speichern")
        }
    }

    // MARK: Inhalt

    @ViewBuilder
    private func content(_ guide: StudyGuide) -> some View {
        switch page {
        case .overview:
            pageScroll { OverviewPage(moduleID: moduleID, guide: guide, onOpen: onOpen, onShowChapter: { page = .chapter($0) }) }
        case .chapter(let id):
            if let chapter = guide.chapters.first(where: { $0.id == id }) {
                pageScroll { ChapterPage(moduleID: moduleID, chapter: chapter, index: index, onOpen: onOpen) }
            } else {
                pageScroll { OverviewPage(moduleID: moduleID, guide: guide, onOpen: onOpen, onShowChapter: { page = .chapter($0) }) }
            }
        case .contents:
            ContentsPage(guide: guide, onOpen: onOpen)
        case .formulas:
            FormulaCollectionPage(guide: guide, onOpen: onOpen)
        case .glossary:
            GlossaryPage(guide: guide, onOpen: onOpen)
        case .practice:
            pageScroll { PracticePage(moduleID: moduleID, guide: guide, onOpen: onOpen) }
        case .flashcards:
            FlashcardPage(moduleID: moduleID, guide: guide, onOpen: onOpen)
        }
    }

    private func pageScroll<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) { content() }
                .padding(Theme.Spacing.l)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
                .textSelection(.enabled)
        }
        .id(page)
    }

    private func exportCollection(_ guide: StudyGuide) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "\(moduleTitle) – Formeln & Inhalte.md"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try StudyGuideExport.collectionMarkdown(guide).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            model.report(error, title: "Sammlung konnte nicht gespeichert werden")
        }
    }

    private func export(_ guide: StudyGuide) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "\(moduleTitle) – Lernzettel.md"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try StudyGuideExport.markdown(guide).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            model.report(error, title: "Lernzettel konnte nicht gespeichert werden")
        }
    }
}

// MARK: - Überblick

private struct OverviewPage: View {
    let moduleID: UUID
    let guide: StudyGuide
    var onOpen: (UUID, Int, UUID?) -> Void
    var onShowChapter: (UUID) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme

    var body: some View {
        let progress = model.study.progress(for: moduleID)
        let counts = guide.topicProgress(progress)
        PageTitle(eyebrow: "Lernzettel", title: guide.moduleName)

        HStack(alignment: .center, spacing: Theme.Spacing.l) {
            StudyProgressRing(fraction: counts.total == 0 ? 0 : Double(counts.understood) / Double(counts.total))
                .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(counts.understood) von \(counts.total) Themen verstanden")
                    .font(.system(size: 14, weight: .semibold))
                if counts.review > 0 {
                    Text("\(counts.review) zum Wiederholen markiert")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                let due = StudyGuide.dueCards(guide.flashcards, progress: progress, at: Date()).count
                Text(due > 0 ? "\(due) Lernkarten fällig" : "Keine Lernkarten fällig")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }

        if !guide.overview.isEmpty {
            CardSection(title: "Worum es geht") {
                Text(guide.overview)
                    .font(.system(size: 13.5))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        if !guide.focus.isEmpty {
            CardSection(title: "Klausur-Schwerpunkte") {
                Text("Begriffe, die in mehreren Unterlagen auftauchen – besonders in Übungen und Altklausuren.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                ForEach(guide.focus) { topic in
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                        Image(systemName: topic.hinted ? "star.fill" : "smallcircle.filled.circle")
                            .font(.system(size: topic.hinted ? 10 : 7))
                            .foregroundStyle(topic.hinted ? AnyShapeStyle(theme.accent) : AnyShapeStyle(.tertiary))
                            .frame(width: 14)
                        Text(topic.term)
                            .font(.system(size: 13, weight: .medium))
                        Text(StudyGuideExport.focusDescription(topic))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }

        if !guide.hints.isEmpty {
            CardSection(title: "Hinweise aus den Unterlagen") {
                ForEach(guide.hints) { hint in
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                        Image(systemName: "exclamationmark.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(hint.point.text)
                                .font(.system(size: 13, weight: .medium))
                            SourceButton(title: hint.document.title, page: hint.point.pageIndex) {
                                onOpen(hint.document.id, hint.point.pageIndex, nil)
                            }
                        }
                    }
                }
            }
        }

        CardSection(title: "Inhalte") {
            ForEach(guide.chapters) { chapter in
                Button { onShowChapter(chapter.id) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                            if let number = chapter.number {
                                Text("VL \(number)")
                                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            } else if let kind = chapter.kind {
                                Image(systemName: kind.systemImage).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Text(chapter.title)
                                .font(.system(size: 13.5, weight: .semibold))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        if let lead = chapter.documents.first?.overview, !lead.isEmpty, chapter.kind == nil {
                            Text(lead)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                        } else if chapter.documents.count > 1 {
                            Text(chapter.documents.map(\.ref.title).prefix(4).joined(separator: " · "))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Kapitel (Vorlesung / Gruppe)

private struct ChapterPage: View {
    let moduleID: UUID
    let chapter: StudyGuide.Chapter
    let index: ModuleIndex
    var onOpen: (UUID, Int, UUID?) -> Void

    var body: some View {
        PageTitle(eyebrow: chapter.number.map { "Vorlesung \($0)" } ?? (chapter.kind?.label ?? "Thema"), title: chapter.title)
        ForEach(chapter.documents) { item in
            if let document = index.documents.first(where: { $0.id == item.id }) {
                VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                        Image(systemName: document.resolvedKind.systemImage)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Text(item.ref.title)
                            .font(.system(size: 16, weight: .semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button { onOpen(document.id, 0, nil) } label: {
                            Label("Öffnen", systemImage: "arrow.up.right")
                                .font(.system(size: 11.5))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Datei im Bereich „Unterlagen“ öffnen")
                    }
                    Text((document.relativePath as NSString).lastPathComponent + " · " + KeyPointCardText.documentMeta(document))
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    DocumentNotesView(moduleID: moduleID, document: document, canJump: true,
                                      onJump: { page in onOpen(document.id, page, nil) },
                                      onSelectTopic: { topicID, page in onOpen(document.id, page, topicID) })
                }
                .padding(.bottom, Theme.Spacing.m)
            }
        }
    }
}

// MARK: - Inhaltsverzeichnis

/// Automatisches Inhaltsverzeichnis: nummerierte Kapitel, je Datei die Themen mit Seite (Klick öffnet die Stelle).
private struct ContentsPage: View {
    let guide: StudyGuide
    var onOpen: (UUID, Int, UUID?) -> Void

    var body: some View {
        let chapters = guide.contents
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Spacing.m) {
                PageTitle(eyebrow: "Sammlung", title: "Inhaltsverzeichnis")
                if chapters.isEmpty {
                    EmptyHint(text: "Sobald Dateien analysiert sind, entsteht das Inhaltsverzeichnis automatisch.")
                }
                ForEach(chapters) { chapter in
                    CardSection(title: chapter.title) {
                        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                            ForEach(chapter.entries) { entry in
                                VStack(alignment: .leading, spacing: 2) {
                                    Button { onOpen(entry.documentID, 0, nil) } label: {
                                        Text(entry.title).font(.system(size: 13, weight: .semibold))
                                    }
                                    .buttonStyle(.plain)
                                    ForEach(entry.topics) { topic in
                                        Button { onOpen(entry.documentID, topic.pageIndex, topic.id) } label: {
                                            HStack {
                                                Text(topic.title).font(.system(size: 12.5))
                                                Spacer()
                                                Text("S. \(topic.pageIndex + 1)")
                                                    .font(.system(size: 11).monospacedDigit())
                                                    .foregroundStyle(.tertiary)
                                            }
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .padding(.leading, Theme.Spacing.s)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(Theme.Spacing.l)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Formelsammlung

private struct FormulaCollectionPage: View {
    let guide: StudyGuide
    var onOpen: (UUID, Int, UUID?) -> Void
    @State private var filter = ""

    var body: some View {
        let query = ModuleOutline.normalize(filter)
        let items = guide.formulas.filter { item in
            query.isEmpty || ModuleOutline.normalize(
                [item.formula.expression, item.formula.label ?? "", item.chapterTitle, item.formula.symbols.joined(separator: " ")]
                    .joined(separator: " ")).contains(query)
        }
        let chapters = orderedChapters(items)
        VStack(spacing: 0) {
            PageToolbar(title: "Formelsammlung", count: items.count, filter: $filter, placeholder: "Formeln durchsuchen")
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    if guide.formulas.isEmpty {
                        EmptyHint(text: "In den Unterlagen wurden noch keine Formeln erkannt. Neue Dateien werden automatisch ergänzt.")
                    }
                    ForEach(chapters, id: \.self) { chapter in
                        CardSection(title: chapter.isEmpty ? "Weitere" : chapter) {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: Theme.Spacing.s, alignment: .top)],
                                      alignment: .leading, spacing: Theme.Spacing.s) {
                                ForEach(items.filter { $0.chapterTitle == chapter }) { item in
                                    FormulaEntryView(formula: item.formula, source: item.document.title, canJump: true) { page in
                                        onOpen(item.document.id, page, nil)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(Theme.Spacing.l)
                .textSelection(.enabled)
            }
        }
    }

    private func orderedChapters(_ items: [StudyGuide.FormulaItem]) -> [String] {
        var seen = Set<String>()
        return items.map(\.chapterTitle).filter { seen.insert($0).inserted }
    }
}

// MARK: - Begriffe

private struct GlossaryPage: View {
    let guide: StudyGuide
    var onOpen: (UUID, Int, UUID?) -> Void
    @State private var filter = ""

    var body: some View {
        let query = ModuleOutline.normalize(filter)
        let items = guide.glossary.filter {
            query.isEmpty || ModuleOutline.normalize($0.definition.term + " " + $0.definition.explanation).contains(query)
        }
        let letters = Self.letters(items)
        VStack(spacing: 0) {
            PageToolbar(title: "Begriffe", count: items.count, filter: $filter, placeholder: "Begriffe durchsuchen")
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    if guide.glossary.isEmpty {
                        EmptyHint(text: "Noch keine Definitionen gefunden. Sätze wie „Unter X versteht man …“ oder „X ist ein …“ landen automatisch hier.")
                    }
                    ForEach(letters, id: \.self) { letter in
                        CardSection(title: letter) {
                            ForEach(items.filter { Self.letter(of: $0) == letter }) { item in
                                DefinitionEntryView(definition: item.definition, source: item.document.title, canJump: true) { page in
                                    onOpen(item.document.id, page, nil)
                                }
                            }
                        }
                    }
                }
                .padding(Theme.Spacing.l)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity)
                .textSelection(.enabled)
            }
        }
    }

    static func letter(of item: StudyGuide.GlossaryItem) -> String {
        let first = ModuleOutline.normalize(String(item.definition.term.prefix(1))).uppercased()
        return first.first?.isLetter == true ? first : "#"
    }

    static func letters(_ items: [StudyGuide.GlossaryItem]) -> [String] {
        var seen = Set<String>()
        return items.map(letter(of:)).filter { seen.insert($0).inserted }
    }
}

// MARK: - Übungen

private struct PracticePage: View {
    let moduleID: UUID
    let guide: StudyGuide
    var onOpen: (UUID, Int, UUID?) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let progress = model.study.progress(for: moduleID)
        PageTitle(eyebrow: "Training", title: "Übungen & Klausuren")
        ForEach(guide.practice) { sheet in
            let done = sheet.tasks.filter {
                progress.doneTasks.contains(StudyProgress.taskKey(documentPath: sheet.document.relativePath, number: $0.number))
            }.count
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                    Image(systemName: sheet.document.kind.systemImage)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text(sheet.document.title)
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !sheet.tasks.isEmpty {
                        Text("\(done)/\(sheet.tasks.count) erledigt")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Button { onOpen(sheet.document.id, 0, nil) } label: {
                        Image(systemName: "arrow.up.right").font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Öffnen")
                }
                if let related = sheet.relatedChapter, let relatedID = sheet.relatedDocumentID {
                    Button { onOpen(relatedID, 0, nil) } label: {
                        Text("Passt zu \(related)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .underline(true, color: Color.secondary.opacity(0.4))
                    }
                    .buttonStyle(.plain)
                    .help("Passende Vorlesung öffnen")
                }
                if sheet.tasks.isEmpty {
                    Text("Keine einzelnen Aufgaben erkannt.")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(sheet.tasks) { task in
                        TaskRow(moduleID: moduleID, documentPath: sheet.document.relativePath, task: task, canJump: true) { page in
                            onOpen(sheet.document.id, page, nil)
                        }
                    }
                }
            }
            .padding(.bottom, Theme.Spacing.s)
        }
    }
}

// MARK: - Lernkarten (Leitner)

private struct FlashcardPage: View {
    let moduleID: UUID
    let guide: StudyGuide
    var onOpen: (UUID, Int, UUID?) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme
    @State private var revealed = false
    @State private var practiceAll = false
    @State private var session: [String] = []

    var body: some View {
        let progress = model.study.progress(for: moduleID)
        let due = StudyGuide.dueCards(guide.flashcards, progress: progress, at: Date())
        let pool = practiceAll ? guide.flashcards : due
        let current = pool.first { !session.contains($0.id) } ?? (practiceAll ? nil : pool.first)
        VStack(spacing: Theme.Spacing.l) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lernkarten").font(.system(size: 19, weight: .semibold))
                    Text("\(guide.flashcards.count) Karten · \(due.count) fällig · Begriffe und benannte Formeln aus deinen Unterlagen")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Alle üben", isOn: $practiceAll)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 11.5))
                    .onChange(of: practiceAll) { _, _ in session = []; revealed = false }
                Menu {
                    Button("Lernstand der Karten zurücksetzen", role: .destructive) { model.study.resetCards(in: moduleID) }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            }
            BoxStrip(cards: guide.flashcards, progress: progress)

            if guide.flashcards.isEmpty {
                EmptyHint(text: "Lernkarten entstehen automatisch aus erkannten Begriffen und benannten Formeln.")
                Spacer()
            } else if let card = current {
                Spacer(minLength: 0)
                CardFace(card: card, revealed: revealed) { revealed = true }
                    .frame(maxWidth: 560)
                    .id(card.id)
                    .transition(.opacity)
                HStack(spacing: Theme.Spacing.s) {
                    if revealed {
                        Button { answer(card, knewIt: false) } label: { Text("Nochmal").frame(minWidth: 110) }
                            .keyboardShortcut("1", modifiers: [])
                        Button { answer(card, knewIt: true) } label: { Text("Gewusst").frame(minWidth: 110) }
                            .keyboardShortcut("2", modifiers: [])
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button { revealed = true } label: { Text("Aufdecken").frame(minWidth: 140) }
                            .keyboardShortcut(.space, modifiers: [])
                    }
                    Button { onOpen(card.documentID, card.pageIndex, nil) } label: {
                        Label("Quelle", systemImage: "doc.text.magnifyingglass")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("\(card.source), S. \(card.pageIndex + 1)")
                }
                .controlSize(.large)
                Text(revealed ? "Tasten: 1 = Nochmal, 2 = Gewusst" : "Leertaste = Aufdecken")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
            } else {
                Spacer()
                VStack(spacing: 6) {
                    Image(systemName: "checkmark.circle").font(.system(size: 28)).foregroundStyle(.secondary)
                    Text("Alles wiederholt").font(.system(size: 15, weight: .semibold))
                    Text("Die nächsten Karten werden nach dem Leitner-System wieder fällig.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .padding(Theme.Spacing.l)
        .animation(theme.reduceMotion ? nil : .easeInOut(duration: 0.2), value: revealed)
    }

    private func answer(_ card: StudyGuide.Flashcard, knewIt: Bool) {
        model.study.review(card: card.id, knewIt: knewIt, in: moduleID)
        session.append(card.id)
        revealed = false
    }
}

private struct CardFace: View {
    let card: StudyGuide.Flashcard
    let revealed: Bool
    var onReveal: () -> Void
    @Environment(\.themeContext) private var theme

    var body: some View {
        VStack(spacing: Theme.Spacing.m) {
            Text(card.kind == .definition ? "BEGRIFF" : "FORMEL")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(.tertiary)
            Text(card.front)
                .font(.system(size: 22, weight: .semibold))
                .multilineTextAlignment(.center)
            if revealed {
                Rectangle().fill(.primary.opacity(theme.hairline)).frame(height: 0.75)
                Text(card.back)
                    .font(card.kind == .formula ? .system(size: 18, design: .serif).italic() : .system(size: 14))
                    .lineSpacing(3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if let detail = card.detail {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                Text("\(card.source) · S. \(card.pageIndex + 1)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, minHeight: 220)
        .glassSurface(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .softHalo(Theme.Halo.lifted)
        .contentShape(Rectangle())
        .onTapGesture { if !revealed { onReveal() } }
    }
}

/// Verteilung der Karten auf die Leitner-Fächer.
private struct BoxStrip: View {
    let cards: [StudyGuide.Flashcard]
    let progress: StudyProgress
    @Environment(\.themeContext) private var theme

    var body: some View {
        let counts = (0..<CardState.intervals.count).map { box in
            cards.filter { (progress.cards[$0.id]?.box ?? 0) == box && (box > 0 || progress.cards[$0.id] != nil) }.count
        }
        let fresh = cards.filter { progress.cards[$0.id] == nil }.count
        HStack(spacing: 6) {
            BoxCell(title: "Neu", count: fresh)
            ForEach(0..<counts.count, id: \.self) { box in
                BoxCell(title: box == 0 ? "Fach 0" : "Fach \(box)", count: counts[box])
            }
        }
    }

    private struct BoxCell: View {
        let title: String
        let count: Int
        @Environment(\.themeContext) private var theme
        var body: some View {
            VStack(spacing: 2) {
                Text("\(count)").font(.system(size: 13, weight: .semibold).monospacedDigit())
                Text(title).font(.system(size: 9.5)).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(.primary.opacity(theme.hairline), lineWidth: 0.75))
        }
    }
}

// MARK: - Bausteine

private struct PageTitle: View {
    let eyebrow: String
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(eyebrow.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.system(size: 22, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct PageToolbar: View {
    let title: String
    let count: Int
    @Binding var filter: String
    let placeholder: String

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Text(title).font(.system(size: 17, weight: .semibold))
            Text("\(count)").font(.system(size: 12).monospacedDigit()).foregroundStyle(.tertiary)
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.tertiary)
                TextField(placeholder, text: $filter)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .frame(width: 200)
                    .onExitCommand { filter = "" }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .glassSurface(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.top, Theme.Spacing.m)
        .padding(.bottom, Theme.Spacing.xs)
    }
}

private struct NavHeader: View {
    let title: String
    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.tertiary)
            .padding(.horizontal, Theme.Spacing.xs)
            .padding(.top, Theme.Spacing.s)
            .padding(.bottom, 2)
    }
}

private struct NavRow: View {
    let title: String
    let systemImage: String
    var badge: String? = nil
    var count: Int? = nil
    var countLabel: String? = nil
    let isSelected: Bool
    var action: () -> Void
    @Environment(\.themeContext) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.xs) {
                if let badge {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .leading)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .leading)
                }
                Text(title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let count, count > 0 {
                    Text(countLabel.map { "\(count) \($0)" } ?? "\(count)")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, Theme.Spacing.xs)
            .padding(.vertical, 6)
            .background(ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.primary.opacity(isSelected ? 0.08 : (hovering ? 0.045 : 0)))
                if isSelected {
                    Capsule().fill(theme.accent.opacity(0.85)).frame(width: 2.5, height: 14).padding(.leading, 1)
                }
            })
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct SourceButton: View {
    let title: String
    let page: Int
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("\(title) · S. \(page + 1)")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .buttonStyle(.plain)
        .help("Zur Stelle springen")
    }
}

private struct EmptyHint: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12.5))
            .foregroundStyle(.secondary)
            .padding(.vertical, Theme.Spacing.s)
    }
}

/// Ruhiger Fortschrittsring (Hairline-Spur, Akzentbogen).
struct StudyProgressRing: View {
    let fraction: Double
    @Environment(\.themeContext) private var theme

    var body: some View {
        ZStack {
            Circle().stroke(.primary.opacity(theme.hairline * 1.5), lineWidth: 5)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, fraction)))
                .stroke(theme.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int((fraction * 100).rounded())) %")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
        }
    }
}
