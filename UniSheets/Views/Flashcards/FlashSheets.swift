import AppKit
import SwiftUI
import UniformTypeIdentifiers

private func sheetFrame<V: View>(_ v: V, width: CGFloat = 460) -> some View {
    v.padding(22).frame(width: width)
}

// MARK: Stapel / Gruppe

struct DeckSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let deckID: String?
    let kind: FlashDeck.Kind
    let parentID: String?

    @State private var title = ""
    @State private var parent = ""
    @State private var newPerDay = 20
    @State private var reviewsPerDay = 200
    @State private var steps = "1 10"
    @State private var relearn = "10"
    @State private var notify = false
    @State private var time = Date()
    @State private var loaded = false

    var body: some View {
        let store = model.flashcards.store
        let existing = deckID.flatMap { store.deck($0) }
        let isGroup = (existing?.kind ?? kind) == .group
        let blocked = Set(deckID.map { store.deckAndDescendants($0).map(\.id) } ?? [])
        sheetFrame(VStack(alignment: .leading, spacing: 12) {
            Text(existing != nil ? (isGroup ? "Gruppe bearbeiten" : "Stapel bearbeiten") : (isGroup ? "Neue Gruppe" : "Neuer Stapel")).font(.title3.weight(.semibold))
            TextField("Titel", text: $title, prompt: Text(isGroup ? "z. B. 5. Semester" : "z. B. Sensorik – Begriffe")).textFieldStyle(.roundedBorder)
            Picker("In Gruppe", selection: $parent) {
                Text("(oberste Ebene)").tag("")
                ForEach(store.decks.filter { $0.kind == .group && !blocked.contains($0.id) }) { Text(store.deckPath($0.id)).tag($0.id) }
            }
            if !isGroup {
                HStack {
                    Stepper("Neue Karten pro Tag: \(newPerDay)", value: $newPerDay, in: 0...999)
                    Stepper("Wiederholungen pro Tag: \(reviewsPerDay)", value: $reviewsPerDay, in: 0...9999, step: 10)
                }
                HStack {
                    TextField("Lernschritte (Min.)", text: $steps).textFieldStyle(.roundedBorder)
                    TextField("Wiederlernschritte (Min.)", text: $relearn).textFieldStyle(.roundedBorder)
                }
            }
            Toggle("Täglich erinnern", isOn: $notify)
            DatePicker("Uhrzeit", selection: $time, displayedComponents: .hourAndMinute).disabled(!notify)
            Text("Erinnerungen erscheinen nur, wenn Karten fällig sind und Uni-Sheets läuft.\(isGroup ? " Eine Gruppe erinnert für alle Stapel darin gemeinsam." : "")")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Speichern") { save(existing) }.buttonStyle(.accentProminent).keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        })
        .onAppear {
            guard !loaded else { return }
            loaded = true
            parent = existing?.parentID ?? parentID ?? ""
            if let d = existing {
                title = d.title
                newPerDay = d.config.newPerDay; reviewsPerDay = d.config.reviewsPerDay
                steps = d.config.learningSteps.map { Self.fmt($0) }.joined(separator: " ")
                relearn = d.config.relearnSteps.map { Self.fmt($0) }.joined(separator: " ")
                notify = d.config.notify.enabled
                time = Calendar.current.date(bySettingHour: d.config.notify.hour, minute: d.config.notify.minute, second: 0, of: Date()) ?? Date()
            } else {
                time = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: Date()) ?? Date()
            }
        }
    }

    private static func fmt(_ x: Double) -> String { x == x.rounded() ? String(Int(x)) : String(x) }

    private func numbers(_ t: String, fallback: [Double]) -> [Double] {
        let v = t.split(whereSeparator: { " ,;".contains($0) }).compactMap { Double($0) }.filter { $0 > 0 }
        return v.isEmpty ? fallback : v
    }

    private func save(_ existing: FlashDeck?) {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: time)
        var config = existing?.config ?? FlashConfig()
        config.newPerDay = newPerDay; config.reviewsPerDay = reviewsPerDay
        config.learningSteps = numbers(steps, fallback: [1, 10]); config.relearnSteps = numbers(relearn, fallback: [10])
        config.notify = FlashNotify()
        config.notify.enabled = notify; config.notify.hour = comps.hour ?? 18; config.notify.minute = comps.minute ?? 0
        let now = model.flashcards.nowMs
        model.flashcards.update { s in
            if let existing {
                s.updateDeck(existing.id, title: title, config: config)
                if (existing.parentID ?? "") != parent { s.moveDeck(existing.id, to: parent.isEmpty ? nil : parent) }
            } else {
                let d = s.createDeck(title: title, kind: kind, parentID: parent.isEmpty ? nil : parent, now: now)
                s.updateDeck(d.id, config: config)
            }
        }
        if notify { model.flashcards.requestNotificationPermission() }
        dismiss()
    }
}

// MARK: Karte hinzufügen / bearbeiten

struct CardSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let noteCardID: String?
    let deckID: String?
    let prefill: CardPrefill?

    @State private var deck = ""
    @State private var type: FlashCardType = .basic
    @State private var front = ""
    @State private var back = ""
    @State private var extra = ""
    @State private var tags = ""
    @State private var again = false
    @State private var loaded = false

    var body: some View {
        let store = model.flashcards.store
        let existing = noteCardID.flatMap { id in store.cards.first { $0.id == id } }
        let sets = store.decks.filter { $0.kind == .set }
        let cloze = type == .cloze
        sheetFrame(VStack(alignment: .leading, spacing: 12) {
            Text(existing != nil ? "Karte bearbeiten" : "Karte hinzufügen").font(.title3.weight(.semibold))
            if sets.isEmpty { Text("Lege zuerst einen Stapel an.").foregroundStyle(.secondary) }
            HStack {
                Picker("Stapel", selection: $deck) { ForEach(sets) { Text(store.deckPath($0.id)).tag($0.id) } }.disabled(existing != nil)
                Picker("Kartentyp", selection: $type) { ForEach(FlashCardType.allCases, id: \.self) { Text($0.label).tag($0) } }
            }
            Text(cloze ? "Text mit Lücken" : "Vorderseite").font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $front).font(.body).frame(height: cloze ? 90 : 64).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
            if cloze {
                HStack {
                    Button("Lücke ergänzen {{c…}}") { addCloze() }.controlSize(.small)
                    Text("Tippe {{c1::Antwort}} oder {{c1::Antwort::Hinweis}}.").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Rückseite").font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $back).font(.body).frame(height: 64).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
            }
            TextField("Zusatz (optional, nach dem Aufdecken)", text: $extra).textFieldStyle(.roundedBorder)
            TextField("Tags (mit Leerzeichen getrennt)", text: $tags).textFieldStyle(.roundedBorder)
            HStack {
                if existing == nil { Toggle("Danach weitere Karte", isOn: $again) }
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(existing != nil ? "Speichern" : "Hinzufügen") { save(existing) }.buttonStyle(.accentProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(deck.isEmpty || front.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || (!cloze && back.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
        }, width: 560)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let c = existing {
                deck = c.deckID; type = c.type; front = c.front; back = c.back; extra = c.extra ?? ""; tags = c.tags.joined(separator: " ")
            } else {
                deck = deckID ?? sets.first?.id ?? ""
                front = prefill?.front ?? ""; back = prefill?.back ?? ""
            }
        }
    }

    private func addCloze() {
        let n = (front.components(separatedBy: "{{c").count - 1) + 1
        front += (front.isEmpty || front.hasSuffix(" ") ? "" : " ") + "{{c\(n)::Antwort}}"
    }

    private func save(_ existing: FlashCard?) {
        let now = model.flashcards.nowMs
        let tagList = FlashStore.parseTags(tags)
        let cloze = type == .cloze
        model.flashcards.update { s in
            if let existing {
                s.updateNote(existing.noteID, front: front, back: cloze ? "" : back, extra: .some(extra), tags: tagList, type: type, now: now)
            } else {
                s.addNote(NoteInput(deckID: deck, type: type, front: front, back: cloze ? "" : back, extra: extra, tags: tagList,
                                    source: prefill?.source), now: now)
            }
        }
        if again && existing == nil { front = ""; back = ""; extra = "" } else { dismiss() }
    }
}

// MARK: Datei importieren (Anki-Text, CSV)

struct ImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let onDone: (String) -> Void

    @State private var deck = "new"
    @State private var name = "Import"
    @State private var fileName = ""
    @State private var cards: [ImportedCard]?
    @State private var note = ""

    var body: some View {
        let store = model.flashcards.store
        sheetFrame(VStack(alignment: .leading, spacing: 12) {
            Text("Karten importieren").font(.title3.weight(.semibold))
            Text("Unterstützt Anki-Pakete (.apkg, Texte und Lückentext; Bilder als Platzhalter), Anki-Exporte „Notizen als Klartext“ (.txt), CSV und TSV: Spalte 1 = Vorderseite, 2 = Rückseite, 3 = Tags. Lückentext ({{c1::…}}) wird erkannt.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Datei wählen …") { pick() }
                Button("Anki-Paket (.apkg) wählen …") { pickPackage() }
                Text(fileName).font(.caption).foregroundStyle(.secondary)
            }
            if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary) }
            if let cards { Text("\(cards.count) Karten gefunden\(cards.first.map { " · z. B. „\($0.front.prefix(60))“" } ?? "")").font(.callout) }
            Picker("Ziel", selection: $deck) {
                Text("Neuer Stapel …").tag("new")
                ForEach(store.decks.filter { $0.kind == .set }) { Text(store.deckPath($0.id)).tag($0.id) }
            }
            if deck == "new" { TextField("Name des neuen Stapels", text: $name).textFieldStyle(.roundedBorder) }
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Importieren") { run() }.buttonStyle(.accentProminent).disabled(cards?.isEmpty ?? true)
            }
        })
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .commaSeparatedText, .tabSeparatedText, .json, .text]
        panel.allowsOtherFileTypes = true
        guard panel.runModal() == .OK, let url = panel.url, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        fileName = url.lastPathComponent
        name = url.deletingPathExtension().lastPathComponent
        cards = CardIO.parseDelimitedText(text)
    }

    private func pickPackage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip, .data]
        panel.allowsOtherFileTypes = true
        panel.message = "Anki-Paket (.apkg) wählen"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let r = AnkiPackage.read(url)
        if let error = r.error {
            model.alert = UserAlert(title: "Anki-Paket nicht importierbar", message: error)
            return
        }
        fileName = url.lastPathComponent
        name = url.deletingPathExtension().lastPathComponent
        cards = r.cards
        note = r.withMedia > 0 ? "\(r.withMedia) Karten enthalten Bilder oder Ton: sie werden als Text-Platzhalter „[Bild: …]“ importiert, die Medien selbst nicht." : ""
    }

    private func run() {
        guard let cards else { return }
        let now = model.flashcards.nowMs
        var result = (added: 0, duplicates: 0)
        model.flashcards.update { s in
            var target = deck
            if deck == "new" { target = s.createDeck(title: name, now: now).id }
            result = s.importCards(cards, into: target, origin: .imported, now: now)
        }
        onDone("\(result.added) Karten importiert" + (result.duplicates > 0 ? ", \(result.duplicates) Dubletten übersprungen" : ""))
        dismiss()
    }
}

// MARK: Aus Unterlagen erzeugen

struct GenerateSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let onDone: (String) -> Void

    enum Method: Hashable { case builtIn, localAI }

    @State private var selected = Set<UUID>()
    @State private var busy = false
    @State private var method: Method = .builtIn
    @State private var perFile = 0
    @State private var focus = ""
    @State private var status = ""
    @State private var fraction: Double = 0
    @State private var job: Task<Void, Never>?
    /// KI-Karten zur Ansicht; in den Stapel kommen sie erst mit „Übernehmen“.
    @State private var found: [FoundCard] = []
    @State private var skipped = Set<UUID>()
    @State private var confirmDiscard = false
    @State private var pendingRun: BatteryRun?

    private struct FoundCard: Identifiable {
        let id = UUID()
        let moduleID: UUID
        let generated: LocalAIEngine.GeneratedCard
    }

    private var aiReady: Bool { model.settings.localAI.isServerConfigured && model.settings.localAI.cards }

    var body: some View {
        Group {
            if found.isEmpty || busy { form } else { review }
        }
        .onAppear { if aiReady { method = .localAI } }
        .onDisappear { job?.cancel() }
        .modifier(BatteryRunDialog(pending: $pendingRun))
    }

    private var form: some View {
        let modules = model.graph.allNodes.filter { $0.kind == .module }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return sheetFrame(VStack(alignment: .leading, spacing: 12) {
            Text("Karten aus Unterlagen erzeugen").font(.title3.weight(.semibold))
            Picker("Verfahren", selection: $method) {
                Text("Eingebaute Analyse").tag(Method.builtIn)
                Text("Lokale KI ✦").tag(Method.localAI)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(busy)
            if method == .builtIn {
                Text("Erzeugt pro Modul einen Stapel aus erkannten Begriffen mit vollständiger Erklärung und benannten Formeln. Unsinnige Funde wie „Abb. 1“ werden aussortiert. Gelernte und von dir gelöschte Karten bleiben unberührt; erneutes Erzeugen ergänzt nur Neues.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if aiReady {
                Text("Die lokale KI (\(model.settings.localAI.model)) liest jede Datei samt Diagrammen und Scans und schreibt Frage-Antwort- und Lückentext-Karten mit Seitenangabe. Läuft nur auf diesem Mac und dauert je Datei etwa eine halbe bis eine Minute. Vorhandene Fragen werden nicht wiederholt. Du siehst alle Karten, bevor sie in den Stapel kommen.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Picker("Karten je Datei", selection: $perFile) {
                        Text("Automatisch").tag(0)
                        ForEach([5, 10, 15, 20, 30], id: \.self) { Text("\($0)").tag($0) }
                    }
                    .frame(maxWidth: 220)
                    TextField("Schwerpunkt (optional)", text: $focus)
                }
                .disabled(busy)
            } else {
                Text("Die lokale KI ist noch nicht eingerichtet. Einstellungen › Lokale KI führt dich in drei Schritten durch (Ollama installieren, Modell laden, testen).")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Einstellungen öffnen") { dismiss(); model.openSettings(tab: "ai") }
                    .controlSize(.small)
            }
            if modules.isEmpty { Text("Keine Module vorhanden. Verknüpfe zuerst deinen Uni-Ordner.").foregroundStyle(.secondary) }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(modules) { m in
                        Toggle(m.title, isOn: Binding(get: { selected.contains(m.id) },
                                                      set: { if $0 { selected.insert(m.id) } else { selected.remove(m.id) } }))
                    }
                }
            }
            .frame(maxHeight: 220)
            .disabled(busy)
            if method == .localAI, aiReady, !busy, let block = model.aiPower.block() {
                Label(AIPower.reason(block, percent: model.aiPower.state.percent)
                      + (model.aiPower.isLocked ? " Neue Karten gehen erst wieder am Netzteil." : " Neue Karten starten erst nach einer Rückfrage."),
                      systemImage: "battery.50percent")
                    .font(.caption).foregroundStyle(.orange)
            }
            if method == .localAI, !status.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    if busy { ProgressView(value: fraction) }
                    Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            HStack {
                Button("Alle") { selected = Set(modules.map(\.id)) }.controlSize(.small).disabled(busy)
                Spacer()
                Button(busy && method == .localAI ? "Stoppen" : "Abbrechen") {
                    if busy, let job { job.cancel() } else { dismiss() }
                }
                .keyboardShortcut(.cancelAction)
                if method == .localAI {
                    Button("Vorbereitete ansehen") { job = Task { await runAI(onlyPrepared: true) } }
                        .disabled(selected.isEmpty || busy || !aiReady)
                        .help("Zeigt nur die Karten, die der Nachtlauf schon vorbereitet hat, ohne Wartezeit")
                }
                Button(busy ? "Erzeuge …" : "Erzeugen") {
                    if method == .localAI {
                        pendingRun = model.aiPower.request(startAI)
                    } else {
                        Task { await run() }
                    }
                }
                .buttonStyle(.accentProminent)
                .disabled(selected.isEmpty || busy || (method == .localAI && (!aiReady || model.aiPower.isLocked)))
            }
        }, width: 500)
    }

    // MARK: Ansehen und übernehmen

    private var review: some View {
        let chosen = found.count - skipped.count
        // Reihenfolge der Dateien wie erzeugt.
        var files: [(key: String, title: String, cards: [FoundCard])] = []
        for c in found {
            let key = c.moduleID.uuidString + c.generated.documentPath
            if files.last?.key == key { files[files.count - 1].cards.append(c) } else {
                files.append((key, "\(model.graph[c.moduleID]?.title ?? "Modul") · \(c.generated.documentTitle)", [c]))
            }
        }
        return sheetFrame(VStack(alignment: .leading, spacing: 12) {
            Text("\(found.count) Karten ansehen").font(.title3.weight(.semibold))
            Text("Nimm den Haken bei Karten weg, die du nicht willst. Erst „Übernehmen“ legt die übrigen in die Modul-Stapel.")
                .font(.caption).foregroundStyle(.secondary)
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(files, id: \.key) { file in
                        Toggle(isOn: keep(file.cards)) { Text("\(file.title) (\(file.cards.count))").font(.headline) }
                            .padding(.top, 6)
                        ForEach(file.cards) { c in
                            Toggle(isOn: keep([c])) { cardText(c.generated.card) }
                                .padding(.leading, 18)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 440)
            HStack {
                Button(skipped.isEmpty ? "Alle abwählen" : "Alle auswählen") { skipped = skipped.isEmpty ? Set(found.map(\.id)) : [] }
                    .controlSize(.small)
                Spacer()
                Button("Verwerfen") { confirmDiscard = true }.keyboardShortcut(.cancelAction)
                Button("\(chosen) übernehmen") { accept() }
                    .buttonStyle(.accentProminent)
                    .disabled(chosen == 0)
            }
        }, width: 680)
        .confirmationDialog("Karten verwerfen?", isPresented: $confirmDiscard) {
            Button("Verwerfen", role: .destructive) { dismiss() }
            Button("Weiter ansehen", role: .cancel) {}
        } message: {
            Text("Es kommt nichts in deine Stapel. Im Nachtlauf vorbereitete Karten kannst du später wieder ansehen, gerade erzeugte sind weg.")
        }
    }

    private func keep(_ cards: [FoundCard]) -> Binding<Bool> {
        Binding(get: { cards.contains { !skipped.contains($0.id) } },
                set: { on in if on { skipped.subtract(cards.map(\.id)) } else { skipped.formUnion(cards.map(\.id)) } })
    }

    private func cardText(_ c: LocalAIPrompts.AICard) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if c.type == .cloze {
                Text(Cloze.render(c.front, ord: 0, reveal: false).map(\.text).joined()).fontWeight(.medium)
                Text(Cloze.numbers(c.front).map { n in
                    Cloze.render(c.front, ord: Cloze.numbers(c.front).firstIndex(of: n) ?? 0, reveal: true).filter { $0.kind == .revealed }.map(\.text).joined(separator: ", ")
                }.joined(separator: " · "))
            } else {
                Text(c.front).fontWeight(.medium)
                Text(c.back)
            }
            if let extra = c.extra, !extra.isEmpty { Text(extra).foregroundStyle(.secondary) }
            Text("Seite \(c.pageIndex + 1)" + (c.type == .cloze ? " · Lückentext" : c.type == .reversed ? " · beidseitig" : ""))
                .font(.caption).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func accept() {
        let now = model.flashcards.nowMs
        var added = 0, duplicates = 0
        for (id, cards) in Dictionary(grouping: found.filter { !skipped.contains($0.id) }, by: \.moduleID) {
            guard let node = model.graph[id] else { continue }
            let key = id.uuidString.lowercased(), group = groupTitle(for: node)
            model.flashcards.update { s in
                let deckID = s.ensureModuleDeck(moduleID: key, title: node.title, groupTitle: group, now: now)
                let r = s.addAICards(cards.map(\.generated), deckID: deckID, moduleID: key, now: now)
                added += r.added; duplicates += r.duplicates
            }
        }
        onDone("\(added) KI-Karten übernommen" + (duplicates > 0 ? ", \(duplicates) schon vorhandene oder gelöschte übersprungen" : ""))
        dismiss()
    }

    /// Index eines Moduls mit eigener Anordnung (entfernte Dateien, Abschnitte, Titel) – wie in der Seitenleiste.
    private func appliedIndex(_ id: UUID) async -> ModuleIndex? {
        let index: ModuleIndex?
        if let cached = model.analysis.index(for: id) { index = cached } else { index = await model.indexStore.load(moduleNodeID: id) }
        guard let rawIndex = index else { return nil }
        await model.annotations.load(id)
        return AnnotationLogic.apply(model.annotations.annotations(for: id), to: rawIndex)
    }

    private func groupTitle(for node: BubbleNode) -> String? {
        guard let p = node.parentID.flatMap({ model.graph[$0] }), p.kind == .semester || p.kind == .folder else { return nil }
        return p.title
    }

    private func run() async {
        busy = true
        var added = 0, removed = 0
        for id in selected {
            guard let node = model.graph[id], let appliedIndex = await appliedIndex(id) else { continue }
            let guide = StudyGuide.make(from: appliedIndex, moduleName: node.title, useAI: model.settings.showAIContent)
            let suggestions = CardQuality.suggestions(from: guide, moduleID: id.uuidString.lowercased())
            let group = groupTitle(for: node)
            let now = model.flashcards.nowMs
            model.flashcards.update { s in
                var parentID: String?
                if let group {
                    if let grp = s.decks.first(where: { $0.kind == .group && $0.title == group && $0.parentID == nil }) {
                        parentID = grp.id
                    } else {
                        parentID = s.createDeck(title: group, kind: .group, now: now).id
                    }
                }
                let r = s.syncModuleDeck(moduleID: id.uuidString.lowercased(), title: node.title, parentID: parentID, suggestions: suggestions, now: now)
                added += r.added; removed += r.removed
            }
        }
        busy = false
        onDone("\(added) Karten erzeugt" + (removed > 0 ? ", \(removed) veraltete entfernt" : ""))
        dismiss()
    }

    /// Neue Karten brauchen das Modell und damit das Netzteil (oder die bestätigte Warnung); vorbereitete kommen ohne aus.
    private func startAI(onBattery: Bool) {
        if onBattery { model.aiPower.allowOnBattery(.cards) }
        guard model.aiPower.block(for: .cards) == nil else { return }
        job = Task { await runAI() }
        model.aiPower.track(job, for: .cards)
    }

    /// Karten mit der lokalen KI: Datei für Datei, danach zur Ansicht (Stoppen zeigt das bis dahin Erzeugte).
    /// `onlyPrepared`: nur Karten aus dem Nachtlauf, ohne neue Anfragen an das Modell.
    private func runAI(onlyPrepared: Bool = false) async {
        busy = true
        found = []; skipped = []; status = ""
        defer { busy = false; job = nil }
        let engine = LocalAIEngine(settings: model.settings.localAI)
        var failed = 0
        var stopError: String?
        let ids = model.graph.allNodes.filter { selected.contains($0.id) }.map(\.id)
        var jobs: [(moduleID: UUID, node: BubbleNode, doc: IndexedDocument, url: URL)] = []
        for id in ids {
            guard let node = model.graph[id], let index = await appliedIndex(id), let moduleURL = model.resolveURL(for: id) else { continue }
            for doc in index.documents where doc.kind != .organisational && doc.pageCount > 0 {
                jobs.append((id, node, doc, moduleURL))
            }
        }
        for (i, j) in jobs.enumerated() {
            if Task.isCancelled { break }
            fraction = Double(i) / Double(max(1, jobs.count))
            status = "\(i + 1) von \(jobs.count): \(LocalAIEngine.title(of: j.doc)) · \(found.count) Karten bisher"
            let moduleKey = j.moduleID.uuidString.lowercased()
            let existing = model.flashcards.store.cards
                .filter { c in model.flashcards.store.deck(c.deckID)?.moduleID == moduleKey }.map(\.front)
                + found.filter { $0.moduleID == j.moduleID }.map(\.generated.card.front)
            if onlyPrepared, LocalAIEngine.unusedPrepared(j.doc, existingFronts: existing)?.isEmpty ?? true { continue }
            let access = SecurityScopedAccess(j.url)
            do {
                let cards = try await engine.cards(for: j.doc, fileURL: access.url.appending(path: j.doc.relativePath), moduleTitle: j.node.title,
                                                   wanted: perFile == 0 ? nil : perFile, focus: focus.isEmpty || onlyPrepared ? nil : focus, existingFronts: existing,
                                                   annotations: model.annotations.annotations(for: j.moduleID).documents[j.doc.relativePath] ?? DocAnnotations())
                found += cards.map { FoundCard(moduleID: j.moduleID, generated: $0) }
            } catch let e as LocalAIError where e.kind == .cancelled {
                break
            } catch let e as LocalAIError where e.kind == .unreachable || e.kind == .model {
                stopError = e.message
                break
            } catch {
                if Task.isCancelled { break }
                failed += 1
            }
            withExtendedLifetime(access) {}
        }
        if !onlyPrepared {
            if stopError == nil, let block = model.aiPower.block(for: .cards) {
                stopError = "Angehalten: \(AIPower.reason(block, percent: model.aiPower.state.percent))"
            }
            model.aiPower.track(nil, for: .cards)
            model.aiPower.end(.cards)
            // Eigene Aufgabe: Nach dem Stoppen ginge aus dieser keine Anfrage mehr hinaus.
            await Task { await engine.client.unload() }.value
        }
        if let stopError { status = "Lokale KI: \(stopError)" }
        else if failed > 0 { status = "\(failed) Datei(en) übersprungen" }
        else if found.isEmpty { status = onlyPrepared ? "Für diese Auswahl liegen keine neuen vorbereiteten Karten vor. Der Nachtlauf legt sie an." : "Keine neuen Karten gefunden." }
        else { status = "" }
    }
}

// MARK: KI-Import (versteckte Schaltfläche)

struct AIImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let onDone: (String) -> Void

    @State private var moduleID: UUID?
    @State private var title = ""
    @State private var count = 40
    @State private var focus = ""
    @State private var files: [String] = []
    @State private var response = ""
    @State private var target = "new"

    var body: some View {
        let store = model.flashcards.store
        let modules = model.graph.allNodes.filter { $0.kind == .module }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let prompt = CardIO.buildAIPrompt(title: title.isEmpty ? "Mein Thema" : title, files: files, count: count, focus: focus.isEmpty ? nil : focus)
        let parsed: AIParse? = response.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : CardIO.parseAIResponse(response)
        sheetFrame(ScrollView { VStack(alignment: .leading, spacing: 10) {
            Text("Karten mit einer KI erstellen (Import)").font(.title3.weight(.semibold))
            Text("1. Prompt kopieren und zusammen mit den genannten Dateien in ChatGPT, Claude, Gemini o. Ä. geben. 2. Die Antwort (JSON im Format \(CardIO.aiFormat)) hier einfügen oder als Datei laden. Uni-Sheets schickt selbst nichts ins Netz.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Picker("Modul (für die Dateiliste)", selection: $moduleID) {
                    Text("– keins –").tag(UUID?.none)
                    ForEach(modules) { Text($0.title).tag(UUID?.some($0.id)) }
                }
                .onChange(of: moduleID) { _, id in Task { await pickModule(id) } }
                TextField("Thema / Stapelname", text: $title).textFieldStyle(.roundedBorder)
            }
            HStack {
                Stepper("Karten (ca.): \(count)", value: $count, in: 5...200, step: 5)
                TextField("Schwerpunkt (optional)", text: $focus).textFieldStyle(.roundedBorder)
            }
            if !files.isEmpty {
                DisclosureGroup("\(files.count) Dateien dieses Moduls (im Prompt genannt)") {
                    Text(files.joined(separator: "\n")).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let moduleID { Button("Ordner im Finder zeigen") { model.revealInFinder(moduleID) }.controlSize(.small) }
                }
            }
            Text("Prompt").font(.caption).foregroundStyle(.secondary)
            Text(prompt).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).padding(8)
                .frame(maxWidth: .infinity, alignment: .leading).frame(maxHeight: 150)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
            Button("Prompt kopieren") {
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(prompt, forType: .string)
                onDone("Prompt kopiert")
            }
            .buttonStyle(.accentProminent).controlSize(.small)
            Text("Antwort der KI").font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $response).font(.system(size: 11, design: .monospaced)).frame(height: 110)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
            HStack {
                Button("Antwort aus Datei laden …") { loadFile() }.controlSize(.small)
                if let parsed {
                    Text(parsed.error ?? "\(parsed.cards.count) Karten erkannt" + (parsed.skipped > 0 ? ", \(parsed.skipped) unbrauchbar übersprungen" : ""))
                        .font(.caption).foregroundStyle(parsed.error == nil ? Color.secondary : Color.red)
                }
            }
            Picker("Ziel", selection: $target) {
                Text("Neuer Stapel „\(parsed?.deckTitle ?? (title.isEmpty ? "KI-Karten" : title))“").tag("new")
                ForEach(store.decks.filter { $0.kind == .set }) { Text(store.deckPath($0.id)).tag($0.id) }
            }
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Importieren") { run(parsed) }.buttonStyle(.accentProminent).disabled(parsed?.cards.isEmpty ?? true)
            }
        } }
        .frame(maxHeight: 640), width: 640)
    }

    private func pickModule(_ id: UUID?) async {
        guard let id, let node = model.graph[id] else { files = []; return }
        title = node.title
        let index: ModuleIndex?
        if let cached = model.analysis.index(for: id) { index = cached } else { index = await model.indexStore.load(moduleNodeID: id) }
        files = (index?.documents.map(\.relativePath) ?? []).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func loadFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .plainText, .text]
        panel.allowsOtherFileTypes = true
        guard panel.runModal() == .OK, let url = panel.url, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        response = text
    }

    private func run(_ parsed: AIParse?) {
        guard let parsed, !parsed.cards.isEmpty else { return }
        let now = model.flashcards.nowMs
        var result = (added: 0, duplicates: 0)
        let name = parsed.deckTitle ?? (title.isEmpty ? "KI-Karten" : title)
        model.flashcards.update { s in
            var id = target
            if target == "new" { id = s.createDeck(title: name, now: now).id }
            result = s.importCards(parsed.cards, into: id, origin: .ai, now: now)
        }
        onDone("\(result.added) Karten importiert" + (result.duplicates > 0 ? ", \(result.duplicates) Dubletten übersprungen" : ""))
        dismiss()
    }
}
