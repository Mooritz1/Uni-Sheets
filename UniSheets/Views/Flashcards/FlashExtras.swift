import SwiftUI

// MARK: Lesezeichen-Tab

/// Lesezeichen des Modul-Viewers. Format (siehe PROGRESS.md › Übergaben): `marks.json` = `{ "version": 1, "items": [...] }`.
struct FlashMark: Decodable, Identifiable, Sendable {
    var id: String
    var moduleID: String
    var documentPath: String
    var pageIndex: Int
    var title: String
    var note: String?
    var createdAt: Int?

    enum CodingKeys: String, CodingKey { case id, moduleID, documentPath, pageIndex, title, note, createdAt }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        moduleID = try c.decode(String.self, forKey: .moduleID)
        documentPath = c.value(.documentPath, "")
        pageIndex = c.value(.pageIndex, 0)
        title = c.value(.title, "Lesezeichen")
        note = try? c.decodeIfPresent(String.self, forKey: .note)
        createdAt = try? c.decodeIfPresent(Int.self, forKey: .createdAt)
    }
}

struct FlashMarksFile: Decodable, Sendable {
    var items: [FlashMark]
    enum CodingKeys: String, CodingKey { case items }
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var out: [FlashMark] = []
        if var list = try? c.nestedUnkeyedContainer(forKey: .items) {
            while !list.isAtEnd {
                if let m = try? list.decode(FlashMark.self) { out.append(m) } else { _ = try? list.decode(Skip.self) }
            }
        }
        items = out
    }
    private struct Skip: Decodable { init(from decoder: any Decoder) throws {} }
}

struct FlashMarksView: View {
    @Environment(AppModel.self) private var model
    let onCard: (CardPrefill) -> Void
    @State private var marks: [FlashMark]?

    var body: some View {
        Group {
            if let marks {
                if marks.isEmpty {
                    VStack(spacing: 8) {
                        Text("Keine Lesezeichen").font(.title3.weight(.semibold))
                        Text("Lesezeichen setzt du im Modul-Viewer an wichtigen Stellen. Sie erscheinen hier gesammelt und lassen sich mit einem Klick in Lernkarten verwandeln.")
                            .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 440)
                    }
                    .padding(Theme.Spacing.xl).frame(maxWidth: .infinity).glassCard()
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(grouped(marks), id: \.0) { moduleID, list in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(UUID(uuidString: moduleID).flatMap { model.graph[$0]?.title } ?? "Modul")
                                        .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8)
                                    ForEach(list) { m in row(m, moduleID: moduleID) }
                                }
                            }
                        }
                        .padding(12)
                    }
                    .glassCard()
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(40)
            }
        }
        .task { marks = (await model.files.load(FlashMarksFile.self, from: model.paths.marksFile))?.items ?? [] }
    }

    private func grouped(_ marks: [FlashMark]) -> [(String, [FlashMark])] {
        Dictionary(grouping: marks, by: \.moduleID).map { key, list in
            (key, list.sorted { ($0.documentPath, $0.pageIndex) < ($1.documentPath, $1.pageIndex) })
        }
        .sorted { $0.0 < $1.0 }
    }

    private func row(_ m: FlashMark, moduleID: String) -> some View {
        let file = (m.documentPath as NSString).lastPathComponent
        return HStack(spacing: 10) {
            Image(systemName: "bookmark").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                (Text(m.title).bold() + Text("  \(file) · S. \(m.pageIndex + 1)").font(.caption).foregroundStyle(.secondary))
                if let n = m.note, !n.isEmpty { Text(n).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if let id = UUID(uuidString: moduleID), model.graph[id] != nil { Button("Modul öffnen") { model.open(id) } }
            Button("Karte erstellen") {
                onCard(CardPrefill(front: m.title, back: m.note ?? "",
                                   source: FlashSource(moduleID: moduleID, documentPath: m.documentPath, title: file, pageIndex: m.pageIndex)))
            }
        }
        .buttonStyle(.bordered).controlSize(.small).padding(.horizontal, 8).padding(.vertical, 5)
    }
}

// MARK: Statistik

struct FlashStatsView: View {
    @Environment(AppModel.self) private var model
    @State private var deck = ""

    var body: some View {
        let store = model.flashcards.store
        let s = store.stats(deckID: deck.isEmpty ? nil : deck, now: Flash.nowMs(), tzMin: model.flashcards.tzMin)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Stapel", selection: $deck) {
                    Text("Alle").tag("")
                    ForEach(store.decks) { Text(store.deckPath($0.id)).tag($0.id) }
                }
                .frame(maxWidth: 360)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                    kpi("Karten", "\(s.total)"); kpi("Neu", "\(s.fresh)"); kpi("Lernen", "\(s.learning)")
                    kpi("Jung (<21 T)", "\(s.young)"); kpi("Reif (≥21 T)", "\(s.mature)"); kpi("Pausiert", "\(s.suspended)")
                    kpi("Heute gelernt", "\(s.reviewsToday)")
                    kpi("Behaltensquote (30 T)", s.retention.map { "\(Int(($0 * 100).rounded())) %" } ?? "–")
                    kpi("Serie (Tage)", "\(s.streak)")
                }
                bars("Fällig in den nächsten 14 Tagen", s.dueForecast)
                bars("Gelernt in den letzten 30 Tagen", s.last30)
            }
            .padding(18)
        }
        .glassCard()
    }

    private func kpi(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 22, weight: .semibold))
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.12)))
    }

    private func bars(_ title: String, _ values: [Int]) -> some View {
        let maxV = max(1, values.max() ?? 1)
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(values.enumerated()), id: \.offset) { _, v in
                    RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.65))
                        .frame(height: max(2, 90 * CGFloat(v) / CGFloat(maxV))).help("\(v)")
                }
            }
            .frame(height: 90, alignment: .bottom)
        }
    }
}
