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
        let guide = StudyGuide.make(from: index, moduleName: moduleTitle, useAI: model.settings.showAIContent)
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
            Button { saveToModuleFolder(guide) } label: {
                Label("Formelsammlung im Modulordner ablegen", systemImage: "folder.badge.plus")
                    .font(.system(size: 12))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Spacing.s)
                    .padding(.bottom, 10)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Legt „Formelsammlung <Modul>.md“ direkt im Modulordner ab")
        }
    }

    /// Schreibt die Formelsammlung als Markdown-Datei in den Modulordner (überschreibt die eigene frühere Datei).
    private func saveToModuleFolder(_ guide: StudyGuide) {
        guard let folder = model.resolveURL(for: moduleID) else {
            model.report(CocoaError(.fileNoSuchFile), title: "Modulordner nicht erreichbar")
            return
        }
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|")
        let safe = moduleTitle.components(separatedBy: invalid).joined(separator: " ")
            .split(separator: " ").joined(separator: " ")
        let name = "Formelsammlung \(safe.isEmpty ? "Modul" : safe).md"
        do {
            let file = folder.appending(path: name)
            try StudyGuideExport.collectionMarkdown(guide).write(to: file, atomically: true, encoding: .utf8)
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } catch {
            model.report(error, title: "Datei konnte nicht im Modulordner gespeichert werden")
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

/// Zusammenfassung des ganzen Moduls aus dem Modul-Wissen: Kurzbeschreibung, Themen und ein aufklappbarer Abschnitt je Vorlesung.
private struct ModuleSummarySection: View {
    let summary: ModuleSummary
    @Environment(\.themeContext) private var theme
    @State private var open: Set<Int> = []

    var body: some View {
        CardSection(title: "Worum es geht") {
            if !summary.intro.isEmpty { paragraph(summary.intro) }
            if !summary.scope.isEmpty {
                Text(summary.scope).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            if !summary.topics.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 240), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(summary.topics, id: \.self) { topic in
                        Text(topic)
                            .font(.system(size: 11.5))
                            .lineLimit(1)
                            .help(topic)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.secondary.opacity(0.25)))
                    }
                }
            }
        }
        if !summary.sections.isEmpty {
            CardSection(title: "Zusammenfassung") {
                ForEach(Array(summary.sections.enumerated()), id: \.offset) { i, section in
                    DisclosureGroup(isExpanded: Binding(get: { open.contains(i) }, set: { if $0 { open.insert(i) } else { open.remove(i) } })) {
                        paragraph(section.body).padding(.vertical, 6)
                    } label: {
                        Text(section.title).font(.system(size: 13.5, weight: .semibold))
                    }
                }
            }
        }
    }

    private func paragraph(_ text: String) -> some View {
        Text(ModuleChatPanel.markdown(text))
            .font(.system(size: 13.5))
            .lineSpacing(3)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct OverviewPage: View {
    let moduleID: UUID
    let guide: StudyGuide
    var onOpen: (UUID, Int, UUID?) -> Void
    var onShowChapter: (UUID) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme

    private var moduleSummary: ModuleSummary? {
        ModuleKnowledge.read(ModuleKnowledge.locate(base: model.paths.base, moduleID: moduleID, graph: model.graph)).flatMap(ModuleSummary.parse)
    }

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
                let cardStore = model.flashcards.store
                let moduleDue = cardStore.decks.first { $0.moduleID == moduleID.uuidString.lowercased() }
                    .map { cardStore.counts($0.id, now: Flash.nowMs(), tzMin: model.flashcards.tzMin).due } ?? 0
                Text(moduleDue > 0 ? "\(moduleDue) Lernkarten fällig" : "Keine Lernkarten fällig")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }

        let summary = model.settings.showAIContent ? moduleSummary : nil
        if let summary {
            ModuleSummarySection(summary: summary)
        } else if !guide.overview.isEmpty {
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

// MARK: - Lernkarten (Stapel dieses Moduls)

/// Karten-Seite des Lernzettels: Vorschläge aus den Unterlagen (nach Qualitätsfilter) in den Modul-Stapel des
/// Lernkarten-Bereichs übernehmen; gelernt wird dort wie in Anki.
private struct FlashcardPage: View {
    let moduleID: UUID
    let guide: StudyGuide
    var onOpen: (UUID, Int, UUID?) -> Void
    @Environment(AppModel.self) private var model
    @State private var message: String?

    var body: some View {
        let key = moduleID.uuidString.lowercased()
        let suggestions = CardQuality.suggestions(from: guide, moduleID: key)
        let store = model.flashcards.store
        let deck = store.decks.first { $0.moduleID == key }
        let counts = deck.map { store.counts($0.id, now: Flash.nowMs(), tzMin: model.flashcards.tzMin) }
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                Text("Lernkarten").font(.system(size: 22, weight: .semibold))
                Text("\(suggestions.count) Kartenvorschläge aus deinen Unterlagen: Begriffe mit vollständiger Erklärung und benannte Formeln. Unsinnige Funde wie „Abb. 1“ werden aussortiert. Gelernt wird im Bereich „Lernkarten“ wie in Anki (Nochmal, Schwer, Gut, Leicht).")
                    .foregroundStyle(.secondary)
                if let counts, let deck {
                    Text("Stapel „\(deck.title)“: \(counts.total) Karten · \(counts.new) neu · \(counts.learning) lernen · \(counts.review) fällig")
                        .font(.system(size: 13, weight: .medium))
                }
                HStack {
                    Button(deck == nil ? "In Lernkarten übernehmen" : "Stapel aktualisieren") { adopt(key: key, suggestions: suggestions) }
                        .buttonStyle(.accentProminent).disabled(suggestions.isEmpty)
                    if deck != nil {
                        Button("Lernkarten öffnen") { openCards() }
                    }
                }
                if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
                if suggestions.isEmpty {
                    Text("Keine Vorschläge – es wurden keine Begriffe mit Erklärung oder benannten Formeln erkannt. Eigene Karten legst du im Bereich „Lernkarten“ an.")
                        .foregroundStyle(.secondary)
                } else {
                    CardSection(title: "Vorschau") {
                        ForEach(Array(suggestions.prefix(8).enumerated()), id: \.offset) { _, sg in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(sg.front).font(.system(size: 13, weight: .semibold))
                                Text(sg.back).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            }
            .padding(Theme.Spacing.l)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func adopt(key: String, suggestions: [CardSuggestion]) {
        let title = model.graph[moduleID]?.title ?? guide.moduleName
        let parent = model.graph[moduleID]?.parentID.flatMap { model.graph[$0] }
        let now = model.flashcards.nowMs
        var result: (deckID: String, added: Int, removed: Int) = ("", 0, 0)
        model.flashcards.update { s in
            var parentID: String?
            if let p = parent, p.kind == .semester || p.kind == .folder {
                if let grp = s.decks.first(where: { $0.kind == .group && $0.title == p.title && $0.parentID == nil }) {
                    parentID = grp.id
                } else {
                    parentID = s.createDeck(title: p.title, kind: .group, now: now).id
                }
            }
            result = s.syncModuleDeck(moduleID: key, title: title, parentID: parentID, suggestions: suggestions, now: now)
        }
        message = "\(result.added) Karten ergänzt" + (result.removed > 0 ? ", \(result.removed) veraltete entfernt" : "") + "."
    }

    private func openCards() {
        if model.graph.systemNode(.flashcards) == nil { model.setFlashcardsEnabled(true) }
        if let node = model.graph.systemNode(.flashcards) { model.open(node.id) }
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
