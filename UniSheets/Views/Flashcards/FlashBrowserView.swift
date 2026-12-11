import SwiftUI

/// Karten-Browser: Suche (`tag:`, `deck:`, `is:due` …), Detailansicht, Pausieren, Markieren, Verschieben, Löschen.
struct FlashBrowserView: View {
    @Environment(AppModel.self) private var model
    let initialDeck: String?
    let onSheet: (FlashcardsView.Sheet) -> Void

    @State private var query = ""
    @State private var deck = ""
    @State private var selection: String?
    @State private var confirmDelete: FlashCard?

    init(initialDeck: String?, onSheet: @escaping (FlashcardsView.Sheet) -> Void) {
        self.initialDeck = initialDeck
        self.onSheet = onSheet
        _deck = State(initialValue: initialDeck ?? "")
    }

    var body: some View {
        let store = model.flashcards.store
        let now = Flash.nowMs(), tz = model.flashcards.tzMin
        let rows = Array(store.search(query, now: now, tzMin: tz, scopeDeckID: deck.isEmpty ? nil : deck)
            .sorted { $0.createdAt != $1.createdAt ? $0.createdAt < $1.createdAt : $0.ord < $1.ord }.prefix(500))
        VStack(spacing: Theme.Spacing.s) {
            HStack {
                TextField("Suchen … (z. B. Hall tag:sensorik is:due -is:suspended)", text: $query).textFieldStyle(.roundedBorder)
                Picker("", selection: $deck) {
                    Text("Alle Stapel").tag("")
                    ForEach(store.decks) { Text(store.deckPath($0.id)).tag($0.id) }
                }
                .labelsHidden().frame(maxWidth: 240)
                Button("Karte", systemImage: "plus") { onSheet(.card(id: nil, deck: deck.isEmpty ? nil : deck, prefill: nil)) }
                    .buttonStyle(.borderedProminent)
            }
            HStack(alignment: .top, spacing: Theme.Spacing.s) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if rows.isEmpty { Text("Keine Karten gefunden.").foregroundStyle(.secondary).padding(16) }
                        ForEach(rows) { c in
                            VStack(alignment: .leading, spacing: 2) {
                                Text((c.flag ? "⚑ " : "") + (c.type == .cloze ? "[…] " : "") + String(FlashStore.plainFront(c).prefix(90)))
                                    .strikethrough(c.suspended).opacity(c.suspended ? 0.5 : 1).lineLimit(1)
                                Text("\(store.deckPath(c.deckID)) · \(c.suspended ? "pausiert" : phase(c)) · \(due(c, now))")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 9).fill(selection == c.id ? Color.primary.opacity(0.1) : Color.clear))
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { onSheet(.card(id: c.id, deck: nil, prefill: nil)) }
                            .onTapGesture { selection = c.id }
                        }
                    }
                    .padding(6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).glassCard()
                detail(store: store)
                    .frame(width: 340).frame(maxHeight: .infinity, alignment: .top).padding(16).glassCard()
            }
        }
        .alert("Karte löschen?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), presenting: confirmDelete) { c in
            Button("Löschen", role: .destructive) { model.flashcards.update { $0.deleteNote(c.noteID) }; selection = nil }
            Button("Abbrechen", role: .cancel) {}
        } message: { _ in Text("Die Karte und ihr Lernstand werden entfernt.") }
    }

    private func phase(_ c: FlashCard) -> String {
        switch c.phase { case .new: "neu"; case .learning: "lernen"; case .review: "fällig"; case .relearning: "neu lernen" }
    }

    private func due(_ c: FlashCard, _ now: Int) -> String {
        if c.phase == .new { return "–" }
        if c.due <= now { return "jetzt" }
        let d = Date(timeIntervalSince1970: Double(c.due) / 1000)
        return c.phase == .review ? d.formatted(date: .numeric, time: .omitted) : d.formatted(date: .omitted, time: .shortened)
    }

    @ViewBuilder
    private func detail(store: FlashStore) -> some View {
        if let id = selection, let c = store.cards.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(store.deckPath(c.deckID)) · \(c.type == .cloze ? "Lückentext" : c.type == .reversed ? "beidseitig" : "einfach") · \(origin(c))")
                    .font(.caption).foregroundStyle(.secondary)
                Text(c.front).textSelection(.enabled)
                if c.type != .cloze { Divider(); Text(c.back).textSelection(.enabled) }
                if let e = c.extra { Text(e).font(.caption).foregroundStyle(.secondary) }
                if !c.tags.isEmpty {
                    HStack { ForEach(c.tags, id: \.self) { t in Button(t) { query = "tag:\(t)" }.buttonStyle(.bordered).controlSize(.mini) } }
                }
                Text("Wiederholungen \(c.reps) · Fehlversuche \(c.lapses) · Intervall \(c.interval) T · Leichtigkeit \(Int((c.ease * 100).rounded())) %")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Bearbeiten") { onSheet(.card(id: c.id, deck: nil, prefill: nil)) }
                    Button(c.suspended ? "Fortsetzen" : "Pausieren") { model.flashcards.update { $0.setSuspended(c.noteID, !c.suspended) } }
                    Button(c.flag ? "Markierung weg" : "Markieren") { model.flashcards.update { $0.setFlag(c.noteID, !c.flag) } }
                }
                HStack {
                    Button("Zurücksetzen") { model.flashcards.update { $0.forget(c.id) } }
                    Picker("", selection: Binding(get: { c.deckID }, set: { new in model.flashcards.update { $0.moveNote(c.noteID, to: new) } })) {
                        ForEach(store.decks.filter { $0.kind == .set }) { Text(store.deckPath($0.id)).tag($0.id) }
                    }
                    .labelsHidden().frame(maxWidth: 150)
                    Button("Löschen", role: .destructive) { confirmDelete = c }
                }
            }
            .buttonStyle(.bordered).controlSize(.small)
        } else {
            Text("Karte wählen. Doppelklick bearbeitet.").foregroundStyle(.secondary)
        }
    }

    private func origin(_ c: FlashCard) -> String {
        switch c.origin { case .generated: "aus Unterlagen"; case .ai: "KI-Import"; case .imported: "Import"; case .manual: "manuell" }
    }
}
