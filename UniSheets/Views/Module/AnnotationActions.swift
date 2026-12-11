import Foundation

/// Bearbeitungen der eigenen Ergänzungen (Titel, Abschnitte, Lesezeichen) für Seitenleiste und Viewer.
/// Alles nur Anzeige-Ebene: der Analyse-Index bleibt unverändert, Neuanalysen überschreiben nichts.
@MainActor
struct AnnotationActions {
    let model: AppModel
    let moduleID: UUID

    private var rawIndex: ModuleIndex? { model.analysis.index(for: moduleID) }

    private func rawTopic(_ id: UUID) -> Topic? { rawIndex?.topic(withID: id)?.0 }

    private func change(_ path: String, undoable: Bool = true, _ change: (inout DocAnnotations) -> Void) {
        model.annotations.change(moduleID, path: path, undoable: undoable, change)
    }

    // MARK: Themen

    /// Fragt einen neuen Titel ab. Leer = Originaltitel wiederherstellen (bei eigenen Abschnitten: nichts ändern).
    func renameTopic(path: String, topicID: UUID, shownTitle: String) {
        guard let text = TextPrompt.ask(title: "Titel ändern", message: "Leer lassen, um den erkannten Titel wiederherzustellen.",
                                        initial: shownTitle) else { return }
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let idString = topicID.uuidString.lowercased()
        if model.annotations.annotations(for: moduleID).doc(path).customTopics.contains(where: { $0.id.lowercased() == idString }) {
            guard !title.isEmpty else { return }
            change(path) { d in
                for i in d.customTopics.indices where d.customTopics[i].id.lowercased() == idString { d.customTopics[i].title = title }
            }
            return
        }
        guard let original = rawTopic(topicID) else { return }
        let key = AnnotationLogic.topicKey(original)
        change(path) { d in
            if !title.isEmpty, title != original.title { d.topicTitles[key] = title } else { d.topicTitles[key] = nil }
        }
    }

    func restoreTitle(path: String, topicID: UUID) {
        guard let original = rawTopic(topicID) else { return }
        change(path) { $0.topicTitles[AnnotationLogic.topicKey(original)] = nil }
    }

    func hasCustomTitle(path: String, topicID: UUID) -> Bool {
        guard let original = rawTopic(topicID) else { return false }
        return model.annotations.annotations(for: moduleID).doc(path).topicTitles[AnnotationLogic.topicKey(original)] != nil
    }

    func isCustomTopic(path: String, topicID: UUID) -> Bool {
        let idString = topicID.uuidString.lowercased()
        return model.annotations.annotations(for: moduleID).doc(path).customTopics.contains { $0.id.lowercased() == idString }
    }

    /// Legt einen eigenen Abschnitt an. `parent`: `nil` = automatisch, `.topLevel` = oberste Ebene, `.key` = unter einem Thema.
    @discardableResult
    func addSection(path: String, page: Int, parent: CustomTopic.Parent = .auto) -> UUID? {
        guard let text = TextPrompt.ask(title: "Neuer Abschnitt", message: "Beginnt auf Seite \(page + 1).", initial: "", confirm: "Anlegen") else { return nil }
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let id = UUID()
        change(path) { $0.customTopics.append(CustomTopic(id: id.uuidString.lowercased(), title: title, pageIndex: page, parent: parent)) }
        return id
    }

    /// Eigene Abschnitte werden gelöscht, erkannte ausgeblendet (wiederherstellbar).
    func removeTopic(path: String, topicID: UUID) {
        let idString = topicID.uuidString.lowercased()
        if isCustomTopic(path: path, topicID: topicID) {
            change(path) { $0.customTopics.removeAll { $0.id.lowercased() == idString } }
        } else if let original = rawTopic(topicID) {
            let key = AnnotationLogic.topicKey(original)
            change(path) { if !$0.hiddenTopics.contains(key) { $0.hiddenTopics.append(key) } }
        }
    }

    func topicKeyForParent(path: String, topicID: UUID) -> String {
        isCustomTopic(path: path, topicID: topicID) ? topicID.uuidString.lowercased()
            : (rawTopic(topicID).map(AnnotationLogic.topicKey) ?? topicID.uuidString.lowercased())
    }

    func restoreHidden(path: String) { change(path) { $0.hiddenTopics = [] } }

    func resetTitles(path: String) {
        guard TextPrompt.confirm(title: "Eigene Titel zurücksetzen?",
                                 message: "Umbenennungen, ausgeblendete und selbst angelegte Abschnitte dieser Datei werden entfernt.",
                                 confirm: "Zurücksetzen", destructive: true) else { return }
        change(path) { $0.topicTitles = [:]; $0.hiddenTopics = []; $0.customTopics = [] }
    }

    // MARK: Lesezeichen

    func hasBookmark(path: String, page: Int) -> Bool {
        model.annotations.annotations(for: moduleID).doc(path).bookmarks.contains { $0.pageIndex == page }
    }

    func toggleBookmark(path: String, page: Int, title: String) {
        change(path) { d in
            if d.bookmarks.contains(where: { $0.pageIndex == page }) {
                d.bookmarks.removeAll { $0.pageIndex == page }
            } else {
                d.bookmarks.append(AnnotationBookmark(id: AnnotationLogic.newID(), pageIndex: page, title: title, note: nil,
                                                     color: nil, markID: nil, createdAt: AnnotationLogic.nowISO()))
            }
        }
    }

    func renameBookmark(path: String, id: String) {
        guard let current = model.annotations.annotations(for: moduleID).doc(path).bookmarks.first(where: { $0.id == id }),
              let text = TextPrompt.ask(title: "Lesezeichen", initial: current.title) else { return }
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        change(path, undoable: false) { d in
            for i in d.bookmarks.indices where d.bookmarks[i].id == id { d.bookmarks[i].title = title }
        }
    }

    func removeBookmark(path: String, id: String) { change(path) { $0.bookmarks.removeAll { $0.id == id } } }

    // MARK: Mitschriften

    /// Importiert Dateien (oder öffnet die Auswahl) und verknüpft sie mit Seite/Markierung. Gibt die erste neue ID zurück.
    @discardableResult
    func addHandnotes(path: String, page: Int, markID: String? = nil, urls: [URL]? = nil) -> String? {
        let files = urls ?? TextPrompt.pickHandnotes()
        guard !files.isEmpty else { return nil }
        let notes = model.annotations.importHandnotes(files, moduleID: moduleID, pageIndex: page, markID: markID)
        guard !notes.isEmpty else { return nil }
        change(path) { $0.handnotes.append(contentsOf: notes) }
        return notes.first?.id
    }

    func renameHandnote(path: String, note: Handnote) {
        guard let text = TextPrompt.ask(title: "Mitschrift umbenennen", initial: note.title) else { return }
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        change(path, undoable: false) { d in
            for i in d.handnotes.indices where d.handnotes[i].id == note.id { d.handnotes[i].title = title }
        }
    }

    func relinkHandnote(path: String, note: Handnote, to page: Int) {
        change(path) { d in
            for i in d.handnotes.indices where d.handnotes[i].id == note.id {
                d.handnotes[i].pageIndex = page
                d.handnotes[i].markID = nil
            }
        }
    }

    /// Entfernt den Verweis und die kopierte Datei (das Original bleibt, wo es war). Rückgängig ist hier nicht möglich.
    @discardableResult
    func removeHandnote(path: String, note: Handnote) -> Bool {
        guard TextPrompt.confirm(title: "Mitschrift entfernen?",
                                 message: "„\(note.title)“ wird aus Uni-Sheets entfernt. Die Originaldatei bleibt, wo sie war.",
                                 confirm: "Entfernen", destructive: true) else { return false }
        change(path, undoable: false) { $0.handnotes.removeAll { $0.id == note.id } }
        model.annotations.deleteHandnoteFile(note, moduleID: moduleID)
        return true
    }
}
