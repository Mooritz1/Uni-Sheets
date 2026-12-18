import Foundation

/// Schreibt Datei-Kontexte für den Modul-Chat nacheinander (Analyse und Nachholen können gleichzeitig laufen).
actor ModuleChatContextWriter {
    let store: ModuleChatStore

    init(store: ModuleChatStore) { self.store = store }

    /// Neue Kontexte übernehmen, Kontexte entfernter Dateien löschen.
    func merge(_ fresh: [String: DocumentChatContext], keeping paths: Set<String>, moves: [ChatContextMove] = [], moduleID: UUID) {
        var context = store.loadContext(moduleID)
        let before = context
        context.merge(fresh, keeping: paths, moves: moves)
        guard context != before else { return }
        try? store.saveContext(context, for: moduleID)
    }

    func load(_ moduleID: UUID) -> ModuleChatContext { store.loadContext(moduleID) }
}

extension AnalysisCoordinator {
    var chatStore: ModuleChatStore? { model.map { ModuleChatStore(base: $0.paths.base) } }

    /// Nach der Analyse: Seitentexte der gelesenen Dateien für den Chat speichern.
    func saveChatContexts(_ contexts: [String: DocumentChatContext], moves: [ChatContextMove] = [], index: ModuleIndex, moduleID: UUID) async {
        guard let writer = chatContextWriter else { return }
        await writer.merge(contexts, keeping: Set(index.documents.map(\.relativePath)), moves: moves, moduleID: moduleID)
    }

    /// Kontext für Dateien nachholen, die vor dieser Version analysiert wurden (nur Textebene, ohne Texterkennung;
    /// gescannte Seiten steuern weiter Themen und Stichpunkte aus dem Index bei). Liefert den aktuellen Kontext.
    func ensureChatContext(for moduleID: UUID) async -> ModuleChatContext {
        guard let writer = chatContextWriter, let model, let index = await loadIndex(for: moduleID) else { return ModuleChatContext() }
        let current = await writer.load(moduleID)
        let missing = current.missing(in: index).filter { $0.fileType != .image }
        guard !missing.isEmpty, let moduleURL = model.resolveURL(for: moduleID) else { return current }
        chatContextLoading.insert(moduleID)
        defer { chatContextLoading.remove(moduleID) }
        let access = SecurityScopedAccess(moduleURL)
        let root = access.url
        let fresh: [String: DocumentChatContext] = await Task.detached(priority: .utility) {
            var out: [String: DocumentChatContext] = [:]
            for doc in missing {
                if Task.isCancelled { break }
                let url = root.appending(path: doc.relativePath)
                let extractor: any TextExtracting = doc.fileType == .pdf
                    ? PDFTextExtractor(ocrThreshold: 0) : DocumentAnalyzer.extractor(for: doc.fileType)
                // Nicht lesbar: leeren Kontext merken, damit die Datei nicht bei jedem Start erneut versucht wird
                // (der Chat nutzt dann Themen und Notizen aus dem Index).
                guard let extracted = try? autoreleasepool(invoking: { try extractor.extract(from: url) }) else {
                    // Einen vorhandenen (gekürzten) Kontext dabei behalten.
                    var kept = DocumentChatContext(fingerprint: doc.fingerprint, pages: [])
                    if let old = current.documents[doc.relativePath], old.matches(doc.fingerprint) { kept.passages = old.passages }
                    out[doc.relativePath] = kept
                    continue
                }
                out[doc.relativePath] = DocumentChatContext(fingerprint: doc.fingerprint,
                                                            pages: extracted.pages.map { ($0.index, $0.plainText) })
            }
            return out
        }.value
        withExtendedLifetime(access) {}
        await writer.merge(fresh, keeping: Set(index.documents.map(\.relativePath)), moduleID: moduleID)
        return await writer.load(moduleID)
    }
}
