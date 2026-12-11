import SwiftUI

/// Lernen wie in Anki: Frage → Antwort zeigen → Nochmal/Schwer/Gut/Leicht mit Intervallvorschau.
struct FlashStudyView: View {
    @Environment(AppModel.self) private var model
    let deckID: String
    let onExit: () -> Void

    @State private var revealed = false
    @State private var undoStack: [FlashUndo] = []
    @State private var editing: FlashCard?
    @State private var now = Date()
    @State private var done = 0

    var body: some View {
        let store = model.flashcards.store
        let tz = model.flashcards.tzMin
        let nowMs = Flash.nowMs(now)
        let card = store.nextCard(deckID, now: nowMs, tzMin: tz)
        let counts = store.counts(deckID, now: nowMs, tzMin: tz)
        VStack(spacing: Theme.Spacing.m) {
            HStack(spacing: 12) {
                Button("Zurück", systemImage: "chevron.left", action: onExit).buttonStyle(.bordered).controlSize(.small)
                    .keyboardShortcut(.escape, modifiers: [])
                Text(store.deckPath(deckID)).font(.headline)
                Spacer()
                HStack(spacing: 14) {
                    Text("\(counts.new)").foregroundStyle(.blue).help("Neu")
                    Text("\(counts.learning)").foregroundStyle(.red).help("Lernen")
                    Text("\(counts.review)").foregroundStyle(.green).help("Wiederholen")
                }
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                Button("Rückgängig", systemImage: "arrow.uturn.backward") { undo() }
                    .buttonStyle(.bordered).controlSize(.small).disabled(undoStack.isEmpty)
                    .keyboardShortcut("z", modifiers: .command)
            }
            if let card {
                face(card)
                controls(card, store: store, tz: tz, nowMs: nowMs)
            } else {
                VStack(spacing: Theme.Spacing.s) {
                    Text("Fertig für heute").font(.title2.weight(.semibold))
                    Text("\(done > 0 ? "\(done) Karten bearbeitet. " : "")Es sind gerade keine weiteren Karten fällig.").foregroundStyle(.secondary)
                    Button("Zur Übersicht", action: onExit).buttonStyle(.borderedProminent)
                }
                .padding(Theme.Spacing.xl).frame(maxWidth: .infinity).glassCard()
            }
            Spacer(minLength: 0)
        }
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(15)); now = Date() } }
        .sheet(item: $editing) { c in CardSheet(noteCardID: c.id, deckID: nil, prefill: nil) }
    }

    private func face(_ card: FlashCard) -> some View {
        let r = FlashStore.render(card)
        return VStack(spacing: 20) {
            Text(attributed(r.question)).font(.system(size: 21)).multilineTextAlignment(.center).textSelection(.enabled)
            if revealed {
                Divider()
                Text(attributed(r.answer)).font(.system(size: 19)).multilineTextAlignment(.center).textSelection(.enabled)
                if let extra = r.extra, !extra.isEmpty { Text(extra).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                if let src = card.source?.title {
                    HStack(spacing: 4) {
                        Text(src + (card.source?.pageIndex.map { " · S. \($0 + 1)" } ?? "")).font(.caption).foregroundStyle(.secondary)
                        if let mid = card.source?.moduleID.flatMap(UUID.init(uuidString:)), model.graph[mid] != nil {
                            Button("zum Modul") { model.open(mid) }.buttonStyle(.link).font(.caption)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 40).padding(.vertical, 38)
        .frame(maxWidth: .infinity, minHeight: 240)
        .glassCard()
        .overlay(alignment: .topTrailing) { if card.flag { Image(systemName: "flag.fill").foregroundStyle(.orange).padding(14) } }
        .contentShape(Rectangle())
        .onTapGesture { revealed = true }
    }

    private func attributed(_ segs: [ClozeSegment]) -> AttributedString {
        var out = AttributedString()
        for s in segs {
            var part = AttributedString(s.text)
            if s.kind != .plain {
                part.font = .system(size: 21, weight: .bold)
                part.foregroundColor = Color.accentColor
                if s.kind == .hidden { part.underlineStyle = .single }
            }
            out.append(part)
        }
        return out
    }

    @ViewBuilder
    private func controls(_ card: FlashCard, store: FlashStore, tz: Int, nowMs: Int) -> some View {
        VStack(spacing: 12) {
            if !revealed {
                Button { revealed = true } label: { Text("Antwort zeigen  ␣").frame(minWidth: 180) }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.space, modifiers: [])
            } else {
                let labels = store.deck(card.deckID).map { FlashScheduler.previewLabels(card, now: nowMs, cfg: $0.config, tzMin: tz) } ?? ["", "", "", ""]
                HStack(spacing: 10) {
                    ForEach(Array(["Nochmal", "Schwer", "Gut", "Leicht"].enumerated()), id: \.offset) { i, title in
                        Button { rate(card, i + 1) } label: {
                            VStack(spacing: 2) {
                                Text(labels[i]).font(.caption2).foregroundStyle(.secondary)
                                Text(title)
                                Text("\(i + 1)").font(.caption2).foregroundStyle(.tertiary)
                            }
                            .frame(minWidth: 96)
                        }
                        .buttonStyle(.bordered).controlSize(.large)
                        .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [])
                        .tint(i == 0 ? .red : i == 2 ? .green : i == 3 ? .blue : nil)
                    }
                }
                // Leertaste/Enter = „Gut“, wie in Anki.
                Button("") { rate(card, 3) }.keyboardShortcut(.space, modifiers: []).opacity(0).frame(width: 0, height: 0)
            }
            HStack(spacing: 14) {
                Button("Bearbeiten (E)") { editing = card }.keyboardShortcut("e", modifiers: [])
                Button("Heute ausblenden (−)") { bury(card, tz: tz) }.keyboardShortcut("-", modifiers: [])
                Button("Pausieren (!)") { suspend(card) }.keyboardShortcut("!", modifiers: [])
                Button("Markieren (F)") { model.flashcards.update { $0.setFlag(card.noteID, !card.flag) } }.keyboardShortcut("f", modifiers: [])
            }
            .buttonStyle(.link).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func rate(_ card: FlashCard, _ rating: Int) {
        var snap: FlashUndo?
        let t = Flash.nowMs(), tz = model.flashcards.tzMin
        model.flashcards.update { snap = $0.review(card.id, rating: rating, now: t, tzMin: tz) }
        if let snap { undoStack.append(snap); if undoStack.count > 50 { undoStack.removeFirst() } }
        revealed = false; now = Date(); done += 1
    }

    private func undo() {
        guard let u = undoStack.popLast() else { return }
        model.flashcards.update { $0.undo(u) }
        revealed = false; done = max(0, done - 1)
    }

    private func bury(_ card: FlashCard, tz: Int) {
        let t = Flash.nowMs()
        model.flashcards.update { $0.bury(card.noteID, now: t, tzMin: tz) }
        revealed = false
    }

    private func suspend(_ card: FlashCard) {
        model.flashcards.update { $0.setSuspended(card.noteID, true) }
        revealed = false
    }
}
