import Foundation

/// Anordnung der Modul-Seitenleiste: Dateien und Abschnitte verschieben, umbenennen, entfernen, anlegen.
/// Alles nur Anzeige-Ebene (siehe `ModuleLayout`): Dateien auf der Festplatte und der Analyse-Index bleiben unberührt.
@MainActor
struct LayoutActions {
    let model: AppModel
    let moduleID: UUID
    /// Aktuell angezeigter Index (Anordnung bereits angewendet).
    let index: ModuleIndex

    private var raw: ModuleIndex? { model.analysis.index(for: moduleID) }
    private var sections: [ResolvedSection] { ModuleLayoutLogic.resolvedSections(index) }

    private func change(_ change: (inout ModuleLayout) -> Void) {
        model.annotations.changeLayout(moduleID, change)
    }

    private func path(of documentID: UUID) -> String? { index.documents.first { $0.id == documentID }?.relativePath }

    private func title(of path: String) -> String {
        index.document(withRelativePath: path).map { ModuleOutline.displayTitle(of: $0) } ?? path
    }

    // MARK: Menüs

    func sectionMenu(_ section: OutlineSection) -> [SidebarMenuAction] {
        let id = section.id.uuidString.lowercased()
        guard let info = sections.first(where: { $0.id == id }) else { return [] }
        let position = sections.firstIndex { $0.id == id } ?? 0
        let applied = index
        var items: [SidebarMenuAction] = [
            SidebarMenuAction(title: "Abschnitt umbenennen …") {
                guard let text = TextPrompt.ask(title: "Abschnitt umbenennen", message: "Leer lassen, um den erkannten Titel wiederherzustellen.",
                                                initial: info.title) else { return }
                change { $0.renameSection(id, to: text) }
            },
            SidebarMenuAction(title: "Nach oben") { if position > 0 { change { $0.shiftSection(id, by: -1, in: applied) } } },
            SidebarMenuAction(title: "Nach unten") { if position < sections.count - 1 { change { $0.shiftSection(id, by: 1, in: applied) } } },
            SidebarMenuAction(title: "Neuen Abschnitt davor anlegen …") { newSection(before: id) },
        ]
        if info.paths.count == 1, info.kind == nil, let only = info.paths.first {
            items.append(.divider)
            items.append(contentsOf: documentActions(path: only))
        }
        items.append(.divider)
        items.append(SidebarMenuAction(title: info.isCustom ? "Abschnitt löschen" : "Abschnitt aus der Zusammenfassung entfernen",
                                       isDestructive: info.isCustom) {
            change { $0.removeSection(id) }
        })
        return items
    }

    func documentMenu(_ documentID: UUID) -> [SidebarMenuAction] {
        guard let path = path(of: documentID) else { return [] }
        return documentActions(path: path)
    }

    func documentActions(path: String) -> [SidebarMenuAction] {
        let applied = index
        let current = sections.first { $0.paths.contains(path) }
        let position = current?.paths.firstIndex(of: path) ?? 0
        var items: [SidebarMenuAction] = [
            SidebarMenuAction(title: "Datei umbenennen …") {
                guard let text = TextPrompt.ask(title: "Datei umbenennen",
                                                message: "Titel in der Zusammenfassung. Leer lassen für den erkannten Titel. Die Datei selbst wird nicht umbenannt.",
                                                initial: title(of: path)) else { return }
                change { $0.renameDocument(path, to: text) }
            },
            SidebarMenuAction(title: "Nach oben") { if position > 0 { change { $0.shiftDocument(path, by: -1, in: applied) } } },
            SidebarMenuAction(title: "Nach unten") {
                if let count = current?.paths.count, position < count - 1 { change { $0.shiftDocument(path, by: 1, in: applied) } }
            },
            .divider,
        ]
        for target in sections where target.id != current?.id {
            let label = ModuleOutline.numbered(target.title, number: target.number)
            items.append(SidebarMenuAction(title: "Verschieben nach „\(label)“") {
                change { $0.moveDocument(path, to: target.id, before: nil, in: applied) }
            })
        }
        items.append(SidebarMenuAction(title: "In neuen Abschnitt verschieben …") {
            guard let text = TextPrompt.ask(title: "Neuer Abschnitt", message: "Titel des Abschnitts, in den die Datei kommt.",
                                            initial: "", confirm: "Anlegen"),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            change {
                let id = $0.addCustomSection(text, in: applied)
                var applied2 = applied
                applied2.groups.append(LectureGroup(id: UUID(uuidString: id) ?? UUID(), number: nil, title: text, documentIDs: [], kind: nil, isCustom: true))
                $0.moveDocument(path, to: id, before: nil, in: applied2)
            }
        })
        items.append(.divider)
        items.append(SidebarMenuAction(title: "Aus der Zusammenfassung entfernen") { change { $0.hideDocument(path) } })
        return items
    }

    // MARK: Aktionen für Optionen-Menü

    func newSection(before: String? = nil) {
        guard let text = TextPrompt.ask(title: "Neuer Abschnitt", message: "Titel, z. B. „Praktikum“ oder „Altklausuren“.",
                                        initial: "", confirm: "Anlegen"),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let applied = index
        change { $0.addCustomSection(text, before: before, in: applied) }
    }

    func optionItems() -> [SidebarMenuAction] {
        let layout = model.annotations.annotations(for: moduleID).layout
        var items: [SidebarMenuAction] = [SidebarMenuAction(title: "Neuen Abschnitt anlegen …") { newSection() }]
        if let layout, !layout.sectionOrder.isEmpty || !layout.docOrder.isEmpty {
            items.append(SidebarMenuAction(title: "Reihenfolge zurücksetzen") { change { $0.resetOrder() } })
        }
        if let raw {
            let hidden = ModuleLayoutLogic.hiddenItems(of: raw, layout: layout)
            for h in hidden.sections {
                items.append(SidebarMenuAction(title: "Abschnitt „\(h.title)“ wieder einblenden") { change { $0.restoreSection(h.id) } })
            }
            for h in hidden.documents {
                items.append(SidebarMenuAction(title: "„\(h.title)“ wieder einblenden") { change { $0.restoreDocument(h.path) } })
            }
        }
        let splitOff = layout?.splitSemesters == false
        items.append(SidebarMenuAction(title: splitOff ? "Nach Semester trennen (automatisch)" : "Nicht nach Semester trennen") {
            change { $0.setSplitSemesters(splitOff) }
        })
        if let layout, !layout.isEmpty {
            items.append(SidebarMenuAction(title: "Gesamte Anordnung zurücksetzen …", isDestructive: true) {
                guard TextPrompt.confirm(title: "Anordnung zurücksetzen?",
                                         message: "Verschiebungen, eigene Abschnitte, Umbenennungen und entfernte Dateien dieses Moduls werden zurückgesetzt. Die Dateien selbst bleiben unverändert.",
                                         confirm: "Zurücksetzen", destructive: true) else { return }
                change { $0 = ModuleLayout() }
            })
        }
        return items
    }

    // MARK: Ziehen & Ablegen

    func handlers() -> SidebarLayoutHandlers {
        SidebarLayoutHandlers(
            sectionMenu: { sectionMenu($0) },
            documentMenu: { documentMenu($0) },
            dropOnSection: { payload, section, placement in dropOnSection(payload, section, placement) },
            dropOnDocument: { payload, target, placement in dropOnDocument(payload, target, placement) })
    }

    private func dropOnSection(_ payload: String, _ section: OutlineSection, _ placement: SidebarDropPlacement) -> Bool {
        let key = section.id.uuidString.lowercased()
        let applied = index
        let all = sections
        if payload.hasPrefix("sec:") {
            let moving = String(payload.dropFirst(4))
            guard moving != key, let i = all.firstIndex(where: { $0.id == key }) else { return false }
            let before: String? = placement == .after ? (i + 1 < all.count ? all[i + 1].id : nil) : key
            if before == moving { return false }
            change { $0.moveSection(moving, before: before, in: applied) }
            return true
        }
        if payload.hasPrefix("doc:"), let id = UUID(uuidString: String(payload.dropFirst(4))), let path = path(of: id) {
            guard let info = all.first(where: { $0.id == key }) else { return false }
            if info.paths.contains(path), placement != .before { return false }
            let before: String? = info.paths.contains(path) ? info.paths.first : nil
            change { $0.moveDocument(path, to: key, before: before, in: applied) }
            return true
        }
        return false
    }

    private func dropOnDocument(_ payload: String, _ target: UUID, _ placement: SidebarDropPlacement) -> Bool {
        guard payload.hasPrefix("doc:"), let movingID = UUID(uuidString: String(payload.dropFirst(4))), movingID != target,
              let moving = path(of: movingID), let targetPath = path(of: target),
              let section = sections.first(where: { $0.paths.contains(targetPath) }),
              let i = section.paths.firstIndex(of: targetPath) else { return false }
        let applied = index
        let before: String? = placement == .after ? section.paths[(i + 1)...].first(where: { $0 != moving }) : targetPath
        change { $0.moveDocument(moving, to: section.id, before: before, in: applied) }
        return true
    }
}
