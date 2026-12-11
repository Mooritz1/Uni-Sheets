import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Lernkarten-Bereich (Bubble „Lernkarten“): Stapel, Lernen, Karten-Browser, Lesezeichen, Statistik.
struct FlashcardsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case today = "Heute", browse = "Karten", marks = "Lesezeichen", stats = "Statistik"
        var id: String { rawValue }
    }

    enum Sheet: Identifiable {
        case deck(id: String?, kind: FlashDeck.Kind, parent: String?)
        case card(id: String?, deck: String?, prefill: CardPrefill?)
        case importFile, generate, ai
        var id: String {
            switch self {
            case .deck(let id, let kind, let parent): "deck-\(id ?? "new")-\(kind.rawValue)-\(parent ?? "")"
            case .card(let id, let deck, _): "card-\(id ?? "new")-\(deck ?? "")"
            case .importFile: "import"
            case .generate: "generate"
            case .ai: "ai"
            }
        }
    }

    @Environment(AppModel.self) private var model
    @State private var tab: Tab = .today
    @State private var studyDeck: String?
    @State private var browseDeck: String?
    @State private var sheet: Sheet?
    @State private var toast: String?

    var body: some View {
        Group {
            if let studyDeck {
                FlashStudyView(deckID: studyDeck) { self.studyDeck = nil }
            } else {
                content
            }
        }
        .padding(.top, 78)
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.bottom, Theme.Spacing.l)
        .frame(maxWidth: 1100)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .deck(let id, let kind, let parent): DeckSheet(deckID: id, kind: kind, parentID: parent)
            case .card(let id, let deck, let prefill): CardSheet(noteCardID: id, deckID: deck, prefill: prefill)
            case .importFile: ImportSheet { toast = $0 }
            case .generate: GenerateSheet { toast = $0 }
            case .ai: AIImportSheet { toast = $0 }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast).font(.callout).padding(.horizontal, 16).padding(.vertical, 9).glassCapsule()
                    .padding(.bottom, 24).transition(.opacity)
                    .task { try? await Task.sleep(for: .seconds(3)); self.toast = nil }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: toast)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            header
            switch tab {
            case .today: FlashTodayView(onStudy: { studyDeck = $0 }, onBrowse: { browseDeck = $0; tab = .browse }, onSheet: { sheet = $0 })
            case .browse: FlashBrowserView(initialDeck: browseDeck, onSheet: { sheet = $0 }).id(browseDeck ?? "")
            case .marks: FlashMarksView(onCard: { sheet = .card(id: nil, deck: nil, prefill: $0) })
            case .stats: FlashStatsView()
            }
        }
    }

    private var header: some View {
        HStack(spacing: Theme.Spacing.s) {
            Text("Lernkarten").font(.system(size: 24, weight: .semibold))
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 340)
            Spacer()
            Button("Karte", systemImage: "plus") { sheet = .card(id: nil, deck: nil, prefill: nil) }
            Button("Stapel", systemImage: "plus") { sheet = .deck(id: nil, kind: .set, parent: nil) }
            Button("Gruppe", systemImage: "plus") { sheet = .deck(id: nil, kind: .group, parent: nil) }
            Button("Aus Unterlagen …") { sheet = .generate }
            Button("Importieren …") { sheet = .importFile }
            // Kleine, versteckte Schaltfläche: Prompt für eine Frontier-KI erzeugen und deren Antwort importieren.
            Button { sheet = .ai } label: { Image(systemName: "sparkle").font(.system(size: 11)) }
                .buttonStyle(.plain).opacity(0.22).help("Karten mit einer KI erstellen (Prompt und Import)")
        }
        .buttonStyle(.bordered).controlSize(.small)
    }
}

struct CardPrefill: Sendable {
    var front = ""
    var back = ""
    var source: FlashSource?
}

// MARK: Heute (Stapelübersicht)

struct FlashTodayView: View {
    @Environment(AppModel.self) private var model
    let onStudy: (String) -> Void
    let onBrowse: (String) -> Void
    let onSheet: (FlashcardsView.Sheet) -> Void
    @State private var confirmDelete: FlashDeck?
    @State private var tick = Date()

    var body: some View {
        let store = model.flashcards.store
        let tree = store.deckTree(now: Flash.nowMs(tick), tzMin: model.flashcards.tzMin)
        Group {
            if store.decks.isEmpty {
                VStack(spacing: Theme.Spacing.s) {
                    Text("Noch keine Lernkarten").font(.title3.weight(.semibold))
                    Text("Lege einen Stapel an, importiere Karten aus Anki oder erzeuge Karten aus deinen Unterlagen. Gruppen (z. B. „5. Semester“) bündeln mehrere Stapel.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
                    HStack {
                        Button("Stapel anlegen") { onSheet(.deck(id: nil, kind: .set, parent: nil)) }.buttonStyle(.borderedProminent)
                        Button("Aus Unterlagen erzeugen") { onSheet(.generate) }
                        Button("Anki-Import") { onSheet(.importFile) }
                    }
                }
                .padding(Theme.Spacing.xl).frame(maxWidth: .infinity).glassCard()
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        HStack {
                            Text("Stapel").frame(maxWidth: .infinity, alignment: .leading)
                            Text("Neu").frame(width: 54); Text("Lernen").frame(width: 54); Text("Fällig").frame(width: 54)
                            Spacer().frame(width: 150)
                        }
                        .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.bottom, 4)
                        ForEach(tree) { node in row(node, depth: 0, store: store) }
                    }
                    .padding(8)
                }
                .glassCard()
            }
        }
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(30)); tick = Date() } }
        .alert("Stapel löschen?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), presenting: confirmDelete) { d in
            Button("Löschen", role: .destructive) { model.flashcards.update { $0.deleteDeck(d.id) } }
            Button("Abbrechen", role: .cancel) {}
        } message: { d in
            Text("„\(d.title)“ mit allen Karten\(d.kind == .group ? " und Unterstapeln" : "") wird gelöscht.")
        }
    }

    private func row(_ node: FlashDeckNode, depth: Int, store: FlashStore) -> AnyView {
        let d = node.deck
        return AnyView(VStack(spacing: 2) {
            HStack(spacing: 10) {
                Image(systemName: d.kind == .group ? "folder" : "rectangle.stack").foregroundStyle(.secondary).frame(width: 22)
                HStack(spacing: 4) {
                    Text(d.title)
                    if d.config.notify.enabled { Image(systemName: "bell").font(.caption2).foregroundStyle(.secondary) }
                    if d.moduleID != nil { Text("· Modul").font(.caption).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { onStudy(d.id) }
                count(node.counts.new, .blue); count(node.counts.learning, .red); count(node.counts.review, .green)
                Button("Lernen") { onStudy(d.id) }.disabled(node.counts.due == 0).controlSize(.small).frame(width: 90)
                Menu { menu(for: d, store: store) } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).frame(width: 40)
            }
            .padding(.vertical, 7).padding(.leading, 14 + CGFloat(depth) * 22).padding(.trailing, 14)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.0001)))
            .contextMenu { menu(for: d, store: store) }
            ForEach(node.children) { child in row(child, depth: depth + 1, store: store) }
        })
    }

    private func count(_ n: Int, _ color: Color) -> some View {
        Text(n == 0 ? "·" : "\(n)").font(.system(size: 14, weight: .semibold).monospacedDigit())
            .foregroundStyle(n == 0 ? .secondary : color).frame(width: 54)
    }

    @ViewBuilder
    private func menu(for d: FlashDeck, store: FlashStore) -> some View {
        if d.kind == .set {
            Button("Lernen") { onStudy(d.id) }
            Button("Karte hinzufügen …") { onSheet(.card(id: nil, deck: d.id, prefill: nil)) }
        } else {
            Button("Alle Stapel darin lernen") { onStudy(d.id) }
            Button("Stapel in dieser Gruppe anlegen …") { onSheet(.deck(id: nil, kind: .set, parent: d.id)) }
        }
        Button("Karten durchsuchen") { onBrowse(d.id) }
        Divider()
        Button("Umbenennen / Optionen / Erinnerung …") { onSheet(.deck(id: d.id, kind: d.kind, parent: nil)) }
        if d.parentID != nil { Button("Aus Gruppe lösen") { model.flashcards.update { $0.moveDeck(d.id, to: nil) } } }
        let targets = store.decks.filter { g in
            g.kind == .group && g.id != d.parentID && !store.deckAndDescendants(d.id).contains { $0.id == g.id }
        }
        if !targets.isEmpty {
            Menu("In Gruppe verschieben") {
                ForEach(targets) { g in Button(store.deckPath(g.id)) { model.flashcards.update { $0.moveDeck(d.id, to: g.id) } } }
            }
        }
        Button("Exportieren (Anki-Text) …") { exportDeck(d, store: store) }
        Divider()
        Button("Löschen …", role: .destructive) { confirmDelete = d }
    }

    private func exportDeck(_ d: FlashDeck, store: FlashStore) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(d.title).txt"
        panel.allowedContentTypes = [.plainText]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? CardIO.exportDelimitedText(store, deckID: d.id).write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
