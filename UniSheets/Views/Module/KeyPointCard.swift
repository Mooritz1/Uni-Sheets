import SwiftUI

/// Stichpunkt-Karte im Split-Screen: strukturierte Zusammenfassung zum gewählten Thema
/// (Kurzfassung, Definitionen, Formeln, Stichpunkte mit Seitensprung, Unterthemen, Schlüsselbegriffe).
/// Ohne gewähltes Thema zeigt sie den Überblick über das Dokument.
struct KeyPointCard: View {
    let moduleID: UUID
    let document: IndexedDocument
    let topic: Topic?
    /// `false` für Nicht-PDF-Dateien (Quick Look kann nicht zu Seiten springen).
    let canJump: Bool
    var onJump: (Int) -> Void
    var onSelectTopic: (Topic) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                if let topic {
                    TopicSummary(moduleID: moduleID, document: document, topic: topic, canJump: canJump,
                                 onJump: onJump, onSelectTopic: onSelectTopic)
                } else {
                    DocumentOverview(moduleID: moduleID, document: document, canJump: canJump, onJump: onJump,
                                     onSelectTopic: onSelectTopic)
                }
            }
            .padding(Theme.Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
        .glassCard(radius: Theme.Radius.card)
        .id(topic?.id ?? document.id)
        .transition(.opacity)
    }
}

// MARK: - Thema

private struct TopicSummary: View {
    let moduleID: UUID
    let document: IndexedDocument
    let topic: Topic
    let canJump: Bool
    var onJump: (Int) -> Void
    var onSelectTopic: (Topic) -> Void

    @Environment(AppModel.self) private var model
    @State private var aiText: String?
    @State private var aiLoading = false
    @State private var aiFailed = false

    var body: some View {
        let points = topic.keyPoints
        let summaries = points.filter { $0.kind == .summary }
        let definitions = points.filter { $0.kind == .definition }
        let formulas = points.filter { $0.kind == .formula }
        let bullets = points.filter { $0.kind == .keyPoint }

        CardHeader(eyebrow: ModuleOutline.displayTitle(of: document), title: topic.title,
                   pages: KeyPointCardText.pageRange(for: topic))
        TopicStatusPicker(moduleID: moduleID, documentPath: document.relativePath, topicTitle: topic.title)

        if model.settings.showAIContent, let digest = document.notes?.digests.first(where: { $0.topicID == topic.id }), let ai = digest.aiSummary {
            CardSection(title: "Zusammenfassung") {
                OverviewText(text: ai, isAI: true, source: document.notes?.aiModel)
            }
        }

        if !summaries.isEmpty {
            CardSection(title: "Kurzfassung") {
                ForEach(summaries) { point in
                    Text(point.text)
                        .font(.system(size: 13))
                        .lineSpacing(3)
                }
            }
        }

        if !definitions.isEmpty {
            CardSection(title: definitions.count == 1 ? "Definition" : "Definitionen") {
                ForEach(definitions) { point in
                    DefinitionBlock(point: point, canJump: canJump, onJump: onJump)
                }
            }
        }

        if !formulas.isEmpty {
            CardSection(title: "Formeln") {
                ForEach(formulas) { point in
                    FormulaBlock(point: point, canJump: canJump, onJump: onJump)
                }
            }
        }

        if !bullets.isEmpty {
            CardSection(title: "Stichpunkte") {
                ForEach(bullets) { point in
                    BulletRow(point: point, canJump: canJump, onJump: onJump)
                }
            }
        }

        if !topic.subtopics.isEmpty {
            CardSection(title: "Unterthemen") {
                ForEach(topic.subtopics) { sub in
                    SubtopicBlock(topic: sub, canJump: canJump, onJump: onJump, onSelectTopic: onSelectTopic)
                }
            }
        }

        if points.isEmpty && topic.subtopics.isEmpty {
            Text("Zu diesem Abschnitt wurden keine Stichpunkte gefunden – meist enthält er nur Abbildungen oder sehr wenig Text.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }

        let keywords = KeyPointCardText.keywords(for: topic, in: document)
        if !keywords.isEmpty {
            CardSection(title: "Schlüsselbegriffe") {
                KeywordChips(keywords: keywords)
            }
        }

        aiSection
    }

    @ViewBuilder
    private var aiSection: some View {
        if model.analysis.explanationsAvailable {
            CardSection(title: "Erklärung (lokale KI)") {
                if let text = aiText ?? topic.aiExplanation {
                    Text(text)
                        .font(.system(size: 13))
                        .lineSpacing(3)
                } else if aiLoading {
                    HStack(spacing: Theme.Spacing.xs) {
                        ProgressView().controlSize(.small)
                        Text("Wird auf deinem Mac formuliert …")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Button {
                        Task {
                            aiLoading = true
                            aiText = await model.analysis.aiExplanation(for: topic.id, in: moduleID)
                            aiFailed = aiText == nil
                            aiLoading = false
                        }
                    } label: {
                        Label("Erklärung erzeugen", systemImage: "text.bubble")
                    }
                    .controlSize(.small)
                    if aiFailed {
                        Text("Das lokale Modell konnte gerade keine Erklärung liefern.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

// MARK: - Dokument-Überblick

private struct DocumentOverview: View {
    let moduleID: UUID
    let document: IndexedDocument
    let canJump: Bool
    var onJump: (Int) -> Void
    var onSelectTopic: (Topic) -> Void

    var body: some View {
        CardHeader(eyebrow: document.resolvedKind.label, title: ModuleOutline.labeledTitle(of: document),
                   pages: KeyPointCardText.documentMeta(document))

        DocumentNotesView(moduleID: moduleID, document: document, canJump: canJump, onJump: onJump,
                          onSelectTopic: { topicID, _ in
                              if let topic = document.topics.flatMap(\.flattened).first(where: { $0.id == topicID }) {
                                  onSelectTopic(topic)
                              }
                          })

        if document.topics.isEmpty {
            Text("In dieser Datei wurden keine Themen erkannt.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Bausteine

struct CardHeader: View {
    let eyebrow: String
    let title: String
    let pages: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(eyebrow.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            Text(title)
                .font(.system(size: 19, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            if !pages.isEmpty {
                Text(pages)
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct CardSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @Environment(\.themeContext) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.xs) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Rectangle()
                    .fill(.primary.opacity(theme.hairline))
                    .frame(height: 0.75)
            }
            content
        }
    }
}

struct PageButton: View {
    let pageIndex: Int
    let canJump: Bool
    var onJump: (Int) -> Void

    var body: some View {
        if canJump {
            Button { onJump(pageIndex) } label: {
                Text("S. \(pageIndex + 1)")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(.primary.opacity(0.05)))
            }
            .buttonStyle(.plain)
            .help("Zu Seite \(pageIndex + 1) springen")
        } else {
            Text("S. \(pageIndex + 1)")
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(.tertiary)
        }
    }
}

struct BulletRow: View {
    let point: KeyPoint
    let canJump: Bool
    var onJump: (Int) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
            Circle()
                .fill(.primary.opacity(0.45))
                .frame(width: 4, height: 4)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            Text(point.text)
                .font(.system(size: 13))
                .lineSpacing(2.5)
                .frame(maxWidth: .infinity, alignment: .leading)
            PageButton(pageIndex: point.pageIndex, canJump: canJump, onJump: onJump)
        }
    }
}

private struct DefinitionBlock: View {
    let point: KeyPoint
    let canJump: Bool
    var onJump: (Int) -> Void
    @Environment(\.themeContext) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.s) {
            Capsule()
                .fill(theme.accent.opacity(0.7))
                .frame(width: 2.5)
            VStack(alignment: .leading, spacing: 4) {
                Text(point.text)
                    .font(.system(size: 13, weight: .medium))
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
                PageButton(pageIndex: point.pageIndex, canJump: canJump, onJump: onJump)
            }
        }
        .padding(Theme.Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.035)))
    }
}

private struct FormulaBlock: View {
    let point: KeyPoint
    let canJump: Bool
    var onJump: (Int) -> Void
    @Environment(\.themeContext) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(point.text)
                .font(.system(size: 12.5, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
            PageButton(pageIndex: point.pageIndex, canJump: canJump, onJump: onJump)
        }
        .padding(Theme.Spacing.s)
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(.primary.opacity(theme.hairline), lineWidth: 0.75))
    }
}

private struct SubtopicBlock: View {
    let topic: Topic
    let canJump: Bool
    var onJump: (Int) -> Void
    var onSelectTopic: (Topic) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button { onSelectTopic(topic) } label: {
                HStack(alignment: .firstTextBaseline) {
                    Text(topic.title)
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(KeyPointCardText.pageRange(for: topic))
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.tertiary)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Unterthema öffnen")
            ForEach(KeyPointCardText.previewPoints(of: topic)) { point in
                BulletRow(point: point, canJump: canJump, onJump: onJump)
            }
        }
        .padding(.vertical, 3)
    }
}

/// Schlüsselbegriffe als ruhige Hairline-Chips (umbrechend).
struct KeywordChips: View {
    let keywords: [String]
    @Environment(\.themeContext) private var theme

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(keywords, id: \.self) { keyword in
                Text(keyword)
                    .font(.system(size: 11.5))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .overlay(Capsule().stroke(.primary.opacity(theme.hairline * 1.4), lineWidth: 0.75))
            }
        }
    }
}

/// Einfaches Fließ-Layout (Zeilenumbruch, linksbündig).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}

/// Lernstatus eines Themas als ruhige Segment-Auswahl unter dem Titel.
private struct TopicStatusPicker: View {
    let moduleID: UUID
    let documentPath: String
    let topicTitle: String
    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme

    var body: some View {
        let current = model.study.progress(for: moduleID).status(documentPath: documentPath, topicTitle: topicTitle)
        HStack(spacing: 6) {
            ForEach(TopicStatus.allCases, id: \.self) { status in
                Button {
                    model.study.setStatus(status, documentPath: documentPath, topicTitle: topicTitle, in: moduleID)
                } label: {
                    Label(status.label, systemImage: status.systemImage)
                        .font(.system(size: 11, weight: current == status ? .semibold : .regular))
                        .foregroundStyle(current == status ? .primary : .secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(.primary.opacity(current == status ? 0.07 : 0)))
                        .overlay(Capsule().stroke(.primary.opacity(theme.hairline), lineWidth: 0.75))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
