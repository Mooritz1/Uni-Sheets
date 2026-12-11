import SwiftUI

/// Linke Seitenleiste des Modul-Viewers: Suchfeld, Sortier-Menü, Analysestatus und die
/// ausklappbaren Vorlesungen/Themengruppen mit ihren Themen.
struct ModuleSidebar: View {
    let moduleID: UUID
    let sections: [OutlineSection]
    /// Ausgewähltes Dokument und Thema (Thema folgt beim Scrollen der sichtbaren Seite).
    let selectedDocumentID: UUID?
    let selectedTopicID: UUID?
    @Binding var filter: String
    @Binding var expanded: Set<String>
    var onSelectDocument: (UUID) -> Void
    var onSelectRow: (OutlineRow) -> Void
    /// Kontextmenü einer Zeile (Umbenennen, Abschnitt anlegen, ausblenden …); `nil` = keins.
    var rowMenu: ((OutlineRow) -> [SidebarMenuAction])? = nil
    var onRename: ((OutlineRow) -> Void)? = nil
    /// Zusätzliche Einträge im Optionen-Menü der Seitenleiste.
    var extraOptions: [SidebarMenuAction] = []
    /// Anordnung per Ziehen und Rechtsklick (Dateien/Abschnitte verschieben, umbenennen, entfernen); `nil` = starr.
    var layoutHandlers: SidebarLayoutHandlers? = nil

    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme

    private var isFiltering: Bool { !ModuleOutline.normalize(filter).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Spacing.xs) {
                SidebarSearchField(text: $filter)
                ModuleOptionsMenu(moduleID: moduleID, extra: extraOptions)
            }
            .padding(.horizontal, Theme.Spacing.s)
            .padding(.top, Theme.Spacing.s)
            .padding(.bottom, Theme.Spacing.xs)

            AnalysisStatusRow(moduleID: moduleID)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                            if index > 0 {
                                // Feine Trennlinie zwischen Abschnitten → klare Gliederung.
                                Rectangle()
                                    .fill(.primary.opacity(theme.hairline * 0.9))
                                    .frame(height: 0.5)
                                    .padding(.horizontal, Theme.Spacing.xs)
                                    .padding(.vertical, 3)
                            }
                            sectionView(section)
                        }
                        if sections.isEmpty, isFiltering {
                            Text("Keine Treffer für „\(filter)“")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .padding(Theme.Spacing.m)
                        }
                    }
                    .padding(.horizontal, Theme.Spacing.xs)
                    .padding(.bottom, Theme.Spacing.m)
                }
                .scrollIndicators(.automatic)
                .onChange(of: selectedTopicID) { _, id in
                    guard let id else { return }
                    let rowID = "topic-\(id.uuidString)"
                    withAnimation(theme.reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                        proxy.scrollTo(rowID)
                    }
                }
            }
        }
    }

    // MARK: Abschnitte

    @ViewBuilder
    private func sectionView(_ section: OutlineSection) -> some View {
        let key = section.id.uuidString
        let isOpen = isFiltering || expanded.contains(key)
        let containsSelection = selectedDocumentID.map { section.documentIDs.contains($0) } ?? false
        VStack(alignment: .leading, spacing: 1) {
            SectionHeader(section: section, isOpen: isOpen, containsSelection: containsSelection, layoutHandlers: layoutHandlers) {
                let willOpen = !expanded.contains(key)
                withAnimation(theme.reduceMotion ? nil : Theme.Motion.hover) {
                    if willOpen { expanded.insert(key) } else { expanded.remove(key) }
                }
                if willOpen, !containsSelection, let first = section.primaryDocumentID { onSelectDocument(first) }
            }
            if isOpen, section.rows.isEmpty, section.isCustom {
                Text("Leer – Dateien hierher ziehen")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, Theme.Spacing.m)
                    .padding(.vertical, 4)
            }
            if isOpen {
                ForEach(section.rows) { row in
                    OutlineRowView(row: row, depth: 0, selectedDocumentID: selectedDocumentID,
                                   selectedTopicID: selectedTopicID, forceOpen: isFiltering,
                                   expanded: $expanded, onSelect: onSelectRow, rowMenu: rowMenu, onRename: onRename,
                                   layoutHandlers: layoutHandlers)
                }
                .transition(.opacity)
            }
        }
        .padding(.bottom, isOpen ? Theme.Spacing.xs : 0)
    }
}

/// Wohin beim Ablegen einsortiert wird.
enum SidebarDropPlacement { case before, after, into }

/// Rückrufe für Ziehen und Rechtsklick auf Abschnitte und Dateien der Seitenleiste.
struct SidebarLayoutHandlers {
    /// Rechtsklick auf einen Abschnitt.
    var sectionMenu: (OutlineSection) -> [SidebarMenuAction]
    /// Rechtsklick auf eine Datei-Zeile.
    var documentMenu: (UUID) -> [SidebarMenuAction]
    /// Ablage auf einem Abschnitt (`payload` = „sec:<id>“ oder „doc:<UUID>“).
    var dropOnSection: (String, OutlineSection, SidebarDropPlacement) -> Bool
    /// Ablage auf einer Datei-Zeile.
    var dropOnDocument: (String, UUID, SidebarDropPlacement) -> Bool
}

/// Menüeintrag für Kontextmenü und Optionen der Seitenleiste.
struct SidebarMenuAction: Identifiable {
    let id = UUID()
    var title: String
    var isDivider = false
    var isDestructive = false
    var run: () -> Void = {}

    static var divider: SidebarMenuAction { SidebarMenuAction(title: "", isDivider: true) }
}

/// Kopf eines Abschnitts: „VL 3“-Marke + Titel, Pfeil zum Auf-/Zuklappen.
private struct SectionHeader: View {
    let section: OutlineSection
    let isOpen: Bool
    let containsSelection: Bool
    var layoutHandlers: SidebarLayoutHandlers? = nil
    var action: () -> Void
    @Environment(\.themeContext) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 12)
                if section.number == nil, let kind = section.kind {
                    Image(systemName: kind.systemImage)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                }
                Text(section.numberedTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if section.documentIDs.count > 1 {
                    Text("\(section.documentIDs.count)")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, Theme.Spacing.xs)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(.primary.opacity(hovering ? 0.05 : (containsSelection && !isOpen ? 0.04 : 0))))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(section.number.map { "Vorlesung \($0): \(section.title)" } ?? section.title)
        .accessibilityValue(isOpen ? "ausgeklappt" : "eingeklappt")
        .modifier(SectionLayoutModifier(section: section, handlers: layoutHandlers))
    }
}

/// Eine Zeile (Dokument oder Thema), rekursiv mit Unterthemen.
private struct OutlineRowView: View {
    let row: OutlineRow
    let depth: Int
    let selectedDocumentID: UUID?
    let selectedTopicID: UUID?
    let forceOpen: Bool
    @Binding var expanded: Set<String>
    var onSelect: (OutlineRow) -> Void
    var rowMenu: ((OutlineRow) -> [SidebarMenuAction])? = nil
    var onRename: ((OutlineRow) -> Void)? = nil
    var layoutHandlers: SidebarLayoutHandlers? = nil
    @Environment(\.themeContext) private var theme
    @State private var hovering = false

    private var isOpen: Bool { forceOpen || expanded.contains(row.id) }

    private var isSelected: Bool {
        switch row.kind {
        case .topic(let id): id == selectedTopicID
        case .document: row.documentID == selectedDocumentID && selectedTopicID == nil
        }
    }

    /// Eingeklappte Zeile, in der die Auswahl steckt → leichte Markierung.
    private var containsSelection: Bool {
        guard !isOpen else { return false }
        if case .document = row.kind, row.documentID == selectedDocumentID { return true }
        guard let selectedTopicID else { return false }
        func contains(_ rows: [OutlineRow]) -> Bool {
            rows.contains { $0.topicID == selectedTopicID || contains($0.children) }
        }
        return contains(row.children)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                if row.children.isEmpty {
                    Color.clear.frame(width: 14)
                } else {
                    Button {
                        withAnimation(theme.reduceMotion ? nil : Theme.Motion.hover) {
                            if expanded.contains(row.id) { expanded.remove(row.id) } else { expanded.insert(row.id) }
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                            .frame(width: 14, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isOpen ? "Einklappen" : "Ausklappen")
                }
                Button { onSelect(row) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                        if case .document = row.kind {
                            if let badge = row.badge {
                                Text(badge)
                                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .overlay(Capsule().stroke(.primary.opacity(theme.hairline * 1.6), lineWidth: 0.75))
                                    .fixedSize()
                            } else {
                                Image(systemName: row.documentKind?.systemImage ?? "doc.text")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(row.title)
                            .font(.system(size: depth == 0 ? 12.5 : 12, weight: isSelected ? .medium : .regular))
                            .foregroundStyle(depth == 0 || isSelected ? .primary : .secondary)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if row.hasAnnotations {
                            HStack(spacing: 3) {
                                if row.bookmarkCount > 0 { Image(systemName: "bookmark.fill") }
                                if row.commentCount > 0 { Image(systemName: "text.bubble") }
                                if row.handnoteCount > 0 { Image(systemName: "paperclip") }
                            }
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Mit Lesezeichen, Kommentaren oder Mitschriften")
                        }
                        if let label = row.pageLabel {
                            Text(label)
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    .padding(.horizontal, Theme.Spacing.xs)
                    .padding(.vertical, 5)
                    .background(background)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .simultaneousGesture(TapGesture(count: 2).onEnded { if row.topicID != nil { onRename?(row) } })
                .contextMenu {
                    if let actions = rowMenu?(row) {
                        ForEach(actions) { action in
                            if action.isDivider { Divider() }
                            else { Button(action.title, role: action.isDestructive ? .destructive : nil, action: action.run) }
                        }
                    }
                }
                .modifier(DocumentRowLayoutModifier(row: row, handlers: layoutHandlers))
            }
            .padding(.leading, CGFloat(depth) * 14 + 6)
            .id(row.id)

            if isOpen {
                ForEach(row.children) { child in
                    OutlineRowView(row: child, depth: depth + 1, selectedDocumentID: selectedDocumentID,
                                   selectedTopicID: selectedTopicID, forceOpen: forceOpen,
                                   expanded: $expanded, onSelect: onSelect, rowMenu: rowMenu, onRename: onRename,
                                   layoutHandlers: layoutHandlers)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var background: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.primary.opacity(isSelected ? 0.08 : (hovering ? 0.045 : (containsSelection ? 0.035 : 0))))
            if isSelected {
                Capsule()
                    .fill(theme.accent.opacity(0.85))
                    .frame(width: 2.5, height: 14)
                    .padding(.leading, 1)
            }
        }
    }
}

/// Suchfeld im Glas-Stil.
private struct SidebarSearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            TextField("Themen filtern", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($focused)
                .onExitCommand { text = ""; focused = false }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Filter löschen")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .glassSurface(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

/// Menü: Sortierung (automatisch / Vorlesungen / Themen), Neu analysieren, Im Finder zeigen.
private struct ModuleOptionsMenu: View {
    let moduleID: UUID
    var extra: [SidebarMenuAction] = []
    @Environment(AppModel.self) private var model

    var body: some View {
        let index = model.analysis.index(for: moduleID)
        Menu {
            Section("Sortierung") {
                Toggle("Automatisch erkennen", isOn: Binding(
                    get: { index?.modeIsUserDefined != true },
                    set: { if $0 { Task { await model.analysis.setMode(nil, for: moduleID) } } }))
                Toggle("Nach Vorlesungen", isOn: Binding(
                    get: { index?.modeIsUserDefined == true && index?.mode == .structured },
                    set: { if $0 { Task { await model.analysis.setMode(.structured, for: moduleID) } } }))
                Toggle("Nach Themen gruppiert", isOn: Binding(
                    get: { index?.modeIsUserDefined == true && index?.mode == .unstructured },
                    set: { if $0 { Task { await model.analysis.setMode(.unstructured, for: moduleID) } } }))
            }
            if !extra.isEmpty {
                Divider()
                ForEach(extra) { action in
                    if action.isDivider { Divider() } else { Button(action.title, role: action.isDestructive ? .destructive : nil, action: action.run) }
                }
            }
            Divider()
            Button("Modul neu analysieren") { Task { await model.analysis.reanalyzeCompletely(moduleID) } }
            Button("Im Finder zeigen") { model.revealInFinder(moduleID) }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 12))
                .frame(width: 26, height: 26)
                .glassSurface(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Sortierung und Analyse")
    }
}

/// Analysefortschritt des Moduls (nur sichtbar, solange etwas zu tun ist).
struct AnalysisStatusRow: View {
    let moduleID: UUID
    @Environment(AppModel.self) private var model

    var body: some View {
        if let phase = model.analysis.phases[moduleID] {
            VStack(alignment: .leading, spacing: 4) {
                switch phase {
                case .queued:
                    Label("Analyse geplant …", systemImage: "clock")
                case .running(let completed, let total, let file):
                    if total > 0 {
                        ProgressView(value: Double(completed), total: Double(total))
                            .progressViewStyle(.linear)
                            .controlSize(.small)
                        Text("Analysiere \(min(completed + 1, total)) von \(total)\(file.map { " · \(($0 as NSString).lastPathComponent)" } ?? "")")
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Label("Analysiere …", systemImage: "sparkle.magnifyingglass")
                    }
                case .failed(let message):
                    HStack {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .lineLimit(2)
                        Spacer()
                        Button("Erneut") { model.analysis.enqueue(moduleID) }
                            .controlSize(.small)
                    }
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.Spacing.s)
            .padding(.vertical, Theme.Spacing.xs)
            .transition(.opacity)
        }
    }
}

// MARK: Ziehen & Ablegen, Rechtsklick (Anordnung)

/// Zeichnet die Ablage-Markierung und ordnet je nach Trefferhöhe davor, darauf oder danach ein.
private struct ReorderDropModifier: ViewModifier {
    var allowsInto: Bool
    var perform: (String, SidebarDropPlacement) -> Bool
    @State private var height: CGFloat = 24
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: { height = $0 })
            .dropDestination(for: String.self, action: { items, location in
                guard let payload = items.first else { return false }
                let fraction = height > 0 ? location.y / height : 0.5
                let placement: SidebarDropPlacement
                if allowsInto { placement = fraction < 0.3 ? .before : (fraction > 0.7 ? .after : .into) }
                else { placement = fraction < 0.5 ? .before : .after }
                return perform(payload, placement)
            }, isTargeted: { targeted = $0 })
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.accentColor.opacity(targeted ? 0.7 : 0), lineWidth: 1.5)
                    .allowsHitTesting(false)
            )
    }
}

private struct SectionLayoutModifier: ViewModifier {
    let section: OutlineSection
    let handlers: SidebarLayoutHandlers?

    func body(content: Content) -> some View {
        if let handlers {
            content
                .draggable("sec:\(section.id.uuidString.lowercased())")
                .modifier(ReorderDropModifier(allowsInto: true) { payload, placement in
                    handlers.dropOnSection(payload, section, placement)
                })
                .contextMenu {
                    ForEach(handlers.sectionMenu(section)) { action in
                        if action.isDivider { Divider() }
                        else { Button(action.title, role: action.isDestructive ? .destructive : nil, action: action.run) }
                    }
                }
        } else {
            content
        }
    }
}

private struct DocumentRowLayoutModifier: ViewModifier {
    let row: OutlineRow
    let handlers: SidebarLayoutHandlers?

    func body(content: Content) -> some View {
        if let handlers, case .document = row.kind {
            content
                .draggable("doc:\(row.documentID.uuidString.lowercased())")
                .modifier(ReorderDropModifier(allowsInto: false) { payload, placement in
                    handlers.dropOnDocument(payload, row.documentID, placement)
                })
        } else {
            content
        }
    }
}
