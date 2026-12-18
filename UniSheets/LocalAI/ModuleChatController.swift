import Foundation
import Observation

/// Zustand des Modul-Chats: gespeicherte Chats, laufende Antwort, Senden und Abbrechen.
/// Spiegel: `chat`-Funktionen in `windows/src/main/ai-service.ts`.
@MainActor
@Observable
final class ModuleChatController {
    enum Scope: String, CaseIterable, Identifiable {
        case module, document
        var id: String { rawValue }
        var label: String { self == .module ? "Ganzes Modul" : "Geöffnete Datei" }
    }

    let moduleID: UUID
    private(set) var file = ModuleChatFile()
    var currentChatID: String?
    var scope: Scope = .module
    private(set) var answering = false
    /// Hinweis während der Vorbereitung („Suche passende Stellen …“).
    private(set) var status: String?
    private(set) var lastError: String?

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var task: Task<Void, Never>?

    init(moduleID: UUID, model: AppModel) {
        self.moduleID = moduleID
        self.model = model
        file = store.loadChats(moduleID)
        currentChatID = file.sorted.first?.id
    }

    private var store: ModuleChatStore { ModuleChatStore(base: model?.paths.base ?? URL(fileURLWithPath: NSTemporaryDirectory())) }

    var chats: [ModuleChat] { file.sorted }
    var current: ModuleChat? { currentChatID.flatMap { id in file.chats.first { $0.id == id } } }

    /// Chat-Fähigkeit: lokaler KI-Server mit Modell eingerichtet.
    static func isAvailable(_ ai: LocalAISettings) -> Bool { ai.isServerConfigured }

    // MARK: Modul-Wissen

    private var knowledgeURL: URL? {
        guard let model else { return nil }
        return ModuleKnowledge.locate(base: model.paths.base, moduleID: moduleID, graph: model.graph)
    }

    /// Modul-Wissen (`Kontext/…/Modul.md`) für den Prompt, leer wenn es keins gibt.
    func knowledgeDigest(limit: Int) -> String {
        guard let url = knowledgeURL, let text = ModuleKnowledge.read(url) else { return "" }
        return ModuleKnowledge.digest(text, limit: limit)
    }

    /// „Merken“: Antwort als belegte Notiz ins Modul-Wissen übernehmen (legt die Datei an, wenn es noch keine gibt).
    @discardableResult
    func remember(_ messageID: String) -> Bool {
        guard let chatID = currentChatID, let ci = file.chats.firstIndex(where: { $0.id == chatID }),
              let mi = file.chats[ci].messages.firstIndex(where: { $0.id == messageID }), let url = knowledgeURL else { return false }
        let message = file.chats[ci].messages[mi]
        let date = ModuleKnowledge.today()
        let title = model?.graph[moduleID]?.title ?? "Modul"
        let text = ModuleKnowledge.read(url) ?? ModuleKnowledge.skeleton(title: title, moduleID: moduleID, date: date)
        let sources = (message.sources ?? []).prefix(3).map { "\(($0.documentPath as NSString).lastPathComponent), S. \($0.page + 1)" }
        let line = ModuleKnowledge.noteLine(ChatPrompt.noteText(message.text), sources: Array(sources), model: message.model ?? "KI", date: date)
        let result = ModuleKnowledge.appendingNotes([line], to: text)
        do {
            if result.added > 0 { try ModuleKnowledge.write(result.text, to: url) }
            file.chats[ci].messages[mi].remembered = true
            persist()
            return true
        } catch {
            lastError = "Notiz nicht gespeichert: \(error.localizedDescription)"
            return false
        }
    }

    func newChat() {
        stop()
        currentChatID = nil
        lastError = nil
    }

    func select(_ id: String) {
        stop()
        currentChatID = id
        lastError = nil
    }

    func delete(_ id: String) {
        if currentChatID == id { stop(); currentChatID = nil }
        file.chats.removeAll { $0.id == id }
        persist()
        if currentChatID == nil { currentChatID = file.sorted.first?.id }
    }

    func deleteAll() {
        stop()
        file.chats = []
        currentChatID = nil
        persist()
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    /// Frage stellen. `focusPath`/`focusPage` = geöffnete Datei und Seite im Viewer.
    func send(_ question: String, focusPath: String?, focusPage: Int?) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !answering, let model else { return }
        lastError = nil
        let ai = model.settings.localAI.forRole(.chat)
        var chat = current ?? ModuleChat(title: ChatPrompt.title(from: q))
        let history = chat.messages.filter { $0.error == nil }.map { ChatPrompt.Turn(fromUser: $0.role == .user, text: $0.text) }
        let previousQuestion = chat.messages.last { $0.role == .user }?.text ?? ""
        chat.messages.append(ChatMessage(role: .user, text: q))
        let answer = ChatMessage(role: .assistant, text: "", model: ai.model)
        chat.messages.append(answer)
        chat.updatedAt = (Date().timeIntervalSince1970 * 1_000).rounded()
        upsert(chat)
        currentChatID = chat.id
        answering = true
        status = "Suche passende Stellen …"
        let chatID = chat.id, answerID = answer.id
        let onlyFocus = scope == .document && focusPath != nil
        let moduleTitle = model.graph[moduleID]?.title ?? "Modul"
        task = Task { [weak self] in
            guard let self else { return }
            defer { self.answering = false; self.status = nil; self.task = nil; self.persist() }
            guard let index = await model.analysis.loadIndex(for: self.moduleID) else {
                self.fail(chatID, answerID, "Das Modul ist noch nicht analysiert.")
                return
            }
            let context = await model.analysis.ensureChatContext(for: self.moduleID)
            let snippets = ChatRetriever.snippets(index: index, context: context)
            let budget = min(14_000, max(5_000, Int(Double(ai.tuning.budget.charsPerCall) * 0.8)))
            let chosen = ChatRetriever.select(query: q + " " + previousQuestion, snippets: snippets, budget: budget,
                                              focusPath: focusPath, onlyFocus: onlyFocus, focusPage: focusPage)
            let sources = chosen.enumerated().map { i, s in
                ChatSource(n: i + 1, documentPath: s.documentPath, page: s.page, label: ChatRetriever.label(title: s.documentTitle, page: s.page))
            }
            let knowledge = self.knowledgeDigest(limit: onlyFocus ? 2_500 : 6_000)
            await model.annotations.load(self.moduleID)
            let marks = focusPath.flatMap { model.annotations.annotations(for: self.moduleID).documents[$0] }
                .map { AnnotationHints.text(AnnotationHints.hints($0), near: focusPage, limit: 1_500) } ?? ""
            let prompt = ChatPrompt.user(question: q, sources: zip(sources, chosen).map { ($0.n, $0.label, $1.text) },
                                         history: history, moduleOutline: onlyFocus || !knowledge.isEmpty ? "" : ChatPrompt.outline(index),
                                         knowledge: knowledge, annotations: marks)
            self.status = "Denkt nach …"
            let request = AIChatRequest(system: ChatPrompt.system(moduleTitle: moduleTitle), prompt: prompt, maxTokens: 1_200,
                                        temperature: 0.3, contextTokens: max(ai.tuning.contextTokens, 8_192))
            let box = DeltaBox()
            do {
                let result = try await LocalAIClient(settings: ai).chatStream(request) { piece in
                    box.append(piece)
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.status = nil
                        self.update(chatID, answerID) { $0.text = box.text }
                    }
                }
                let cited = ChatPrompt.citedNumbers(result.text)
                let kept = cited.isEmpty ? [] : cited.compactMap { n in sources.first { $0.n == n } }
                self.update(chatID, answerID) {
                    $0.text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    $0.sources = kept
                }
                if result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.fail(chatID, answerID, "Das Modell hat keine Antwort geliefert.")
                }
            } catch let error as LocalAIError where error.kind == .cancelled {
                self.update(chatID, answerID) { $0.text = box.text; $0.error = "Abgebrochen" }
            } catch {
                self.fail(chatID, answerID, (error as? LocalAIError)?.message ?? error.localizedDescription)
            }
        }
    }

    /// Letzte Frage erneut stellen (nach Fehler oder Abbruch).
    func retry(focusPath: String?, focusPage: Int?) {
        guard var chat = current, let lastUser = chat.messages.lastIndex(where: { $0.role == .user }) else { return }
        let question = chat.messages[lastUser].text
        chat.messages.removeSubrange(lastUser...)
        upsert(chat)
        send(question, focusPath: focusPath, focusPage: focusPage)
    }

    private func fail(_ chatID: String, _ answerID: String, _ message: String) {
        lastError = message
        update(chatID, answerID) { $0.error = message }
    }

    private func update(_ chatID: String, _ messageID: String, _ change: (inout ChatMessage) -> Void) {
        guard let c = file.chats.firstIndex(where: { $0.id == chatID }),
              let m = file.chats[c].messages.firstIndex(where: { $0.id == messageID }) else { return }
        change(&file.chats[c].messages[m])
    }

    private func upsert(_ chat: ModuleChat) {
        if let i = file.chats.firstIndex(where: { $0.id == chat.id }) { file.chats[i] = chat } else { file.chats.append(chat) }
    }

    private func persist() {
        let snapshot = file, id = moduleID, store = store
        Task.detached(priority: .utility) { try? store.saveChats(snapshot, for: id) }
    }
}

/// Sammelt den gestreamten Text threadsicher.
private final class DeltaBox: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = ""
    func append(_ s: String) { lock.lock(); buffer += s; lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return buffer }
}
