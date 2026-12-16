import SwiftUI

/// Schwebendes, verschiebbares Chat-Fenster über dem Modul: Fragen an die lokale KI im Kontext des Moduls.
/// Spiegel: `windows/src/renderer/components/ModuleChat.tsx`.
struct ModuleChatPanel: View {
    @Bindable var chat: ModuleChatController
    let index: ModuleIndex?
    /// Geöffnete Datei und Seite im Viewer (für „Geöffnete Datei“ und Fragen zur aktuellen Seite).
    let focusPath: String?
    let focusPage: Int?
    let onOpenSource: (ChatSource) -> Void
    let onClose: () -> Void
    /// Verschieben über die Kopfzeile (Versatz während des Ziehens).
    let onDrag: (CGSize) -> Void
    let onDragEnd: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme
    @State private var draft = ""
    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.5)
            messages
            Divider().opacity(0.5)
            composer
        }
        .frame(width: 400, height: 540)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(theme.hairline), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 24, y: 10)
        .onAppear { inputFocused = true }
        .onExitCommand { onClose() }
    }

    // MARK: Kopfzeile

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "bubble.left.and.text.bubble.right")
                .foregroundStyle(.secondary)
            Menu {
                Button("Neuer Chat", systemImage: "square.and.pencil") { chat.newChat(); inputFocused = true }
                if !chat.chats.isEmpty {
                    Divider()
                    ForEach(chat.chats) { c in
                        Button { chat.select(c.id) } label: {
                            if c.id == chat.currentChatID { Label(c.title, systemImage: "checkmark") } else { Text(c.title) }
                        }
                    }
                    Divider()
                    if let id = chat.currentChatID {
                        Button("Diesen Chat löschen", systemImage: "trash", role: .destructive) { chat.delete(id) }
                    }
                    Button("Alle Chats dieses Moduls löschen", role: .destructive) { chat.deleteAll() }
                }
            } label: {
                Text(chat.current?.title ?? "Neuer Chat")
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Chats dieses Moduls")
            Spacer(minLength: 4)
            Button { chat.newChat(); inputFocused = true } label: { Image(systemName: "square.and.pencil") }
                .buttonStyle(.borderless).help("Neuer Chat")
            Button(action: onClose) { Image(systemName: "xmark") }
                .buttonStyle(.borderless).help("Schließen (Esc)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2).onChanged { onDrag($0.translation) }.onEnded { _ in onDragEnd() })
        .onHover { inside in if inside { NSCursor.openHand.push() } else { NSCursor.pop() } }
    }

    // MARK: Verlauf

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if let current = chat.current, !current.messages.isEmpty {
                        ForEach(current.messages) { message in
                            bubble(message).id(message.id)
                        }
                    } else {
                        welcome
                    }
                    if let status = chat.status {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Text(status) }
                            .font(.caption).foregroundStyle(.secondary).id("status")
                    }
                }
                .padding(12)
            }
            .onChange(of: chat.current?.messages.last?.text) { _, _ in
                if let id = chat.current?.messages.last?.id { proxy.scrollTo(id, anchor: .bottom) }
            }
            .onChange(of: chat.currentChatID) { _, _ in
                if let id = chat.current?.messages.last?.id { proxy.scrollTo(id, anchor: .bottom) }
            }
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Frag die KI zu diesem Modul")
                .font(.system(size: 14, weight: .semibold))
            Text("Sie antwortet aus deinen Unterlagen und nennt die Stellen. Ein Klick auf eine Quelle öffnet die Seite. Die Chats bleiben auf deinem Rechner.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(suggestions, id: \.self) { s in
                Button { ask(s) } label: {
                    Text(s).font(.system(size: 12)).multilineTextAlignment(.leading)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
            if model.analysis.chatContextLoading.contains(chat.moduleID) {
                Text("Bereite die Unterlagen für den Chat vor …").font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    private var suggestions: [String] {
        var out = ["Worum geht es in diesem Modul?", "Was ist für die Klausur besonders wichtig?"]
        if let path = focusPath, let doc = index?.document(withRelativePath: path) {
            out.append("Fasse „\(doc.displayTitle ?? doc.title)“ kurz zusammen.")
            if let page = focusPage { out.append("Erkläre den Inhalt von Seite \(page + 1).") }
        }
        if let topic = index?.documents.lazy.flatMap(\.topics).first(where: { $0.level <= 1 })?.title {
            out.append("Erkläre „\(topic)“ mit einem Beispiel.")
        }
        return Array(out.prefix(5))
    }

    @ViewBuilder
    private func bubble(_ message: ChatMessage) -> some View {
        if message.role == .user {
            HStack {
                Spacer(minLength: 40)
                Text(message.text)
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                    .padding(.horizontal, 11).padding(.vertical, 7)
                    .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if !message.text.isEmpty {
                    Text(Self.markdown(message.text))
                        .font(.system(size: 13))
                        .lineSpacing(2)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let sources = message.sources, !sources.isEmpty {
                    FlowChips(sources: sources, onOpen: onOpenSource)
                }
                if let error = message.error {
                    HStack(spacing: 8) {
                        Text(error).font(.caption).foregroundStyle(.secondary)
                        if message.id == chat.current?.messages.last?.id {
                            Button("Erneut fragen") { chat.retry(focusPath: focusPath, focusPage: focusPage) }
                                .buttonStyle(.borderless).font(.caption)
                        }
                    }
                }
                if !message.text.isEmpty, message.error == nil, !(chat.answering && message.id == chat.current?.messages.last?.id) {
                    HStack(spacing: 10) {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(message.text, forType: .string)
                        } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless).help("Antwort kopieren")
                        if message.role == .assistant {
                            if message.remembered == true {
                                Label("Gemerkt", systemImage: "bookmark.fill").labelStyle(.titleAndIcon)
                            } else {
                                Button { chat.remember(message.id) } label: { Label("Merken", systemImage: "bookmark") }
                                    .buttonStyle(.borderless)
                                    .help("Als belegte Notiz ins Modul-Wissen übernehmen (Kontext-Ordner im Datenordner von Uni-Sheets)")
                            }
                        }
                        if let m = message.model { Text(m).font(.caption2).foregroundStyle(.tertiary) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// Kleine Markdown-Teilmenge: **fett**, `Code`, Aufzählungen (als „•“), Überschriften fett; Quellen [n] dezent.
    static func markdown(_ text: String) -> AttributedString {
        let lines = text.components(separatedBy: .newlines).map { line -> String in
            let t = line.trimmingCharacters(in: .whitespaces)
            if let r = t.range(of: #"^([-*•]|\d+[.)])\s+"#, options: .regularExpression) {
                let marker = t[r].trimmingCharacters(in: .whitespaces)
                return (marker.first?.isNumber == true ? marker + " " : "•  ") + t[r.upperBound...]
            }
            if let r = t.range(of: #"^#{1,4}\s+"#, options: .regularExpression) { return "**\(t[r.upperBound...])**" }
            return line
        }
        // Leerzeilen zwischen Aufzählungspunkten zusammenziehen, Absätze behalten.
        let joined = lines.joined(separator: "\n").replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        var out = (try? AttributedString(markdown: joined, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(joined)
        let plain = String(out.characters)
        for match in plain.matches(of: /\[\d+(?:[,;] ?\d+)*\]/) {
            let lower = plain.distance(from: plain.startIndex, to: match.range.lowerBound)
            let length = plain.distance(from: match.range.lowerBound, to: match.range.upperBound)
            let start = out.index(out.startIndex, offsetByCharacters: lower)
            let end = out.index(start, offsetByCharacters: length)
            out[start..<end].foregroundColor = .secondary
            out[start..<end].font = .system(size: 10.5, weight: .medium)
        }
        return out
    }

    // MARK: Eingabe

    private var composer: some View {
        VStack(spacing: 8) {
            Picker("Bezug", selection: $chat.scope) {
                ForEach(ModuleChatController.Scope.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .frame(maxWidth: .infinity)
            .disabled(focusPath == nil)
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Frage stellen …", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .lineLimit(1...5)
                    .focused($inputFocused)
                    .onSubmit { ask(draft) }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                if chat.answering {
                    Button { chat.stop() } label: { Image(systemName: "stop.fill") }
                        .buttonStyle(.accentProminent).help("Antwort abbrechen")
                } else {
                    Button { ask(draft) } label: { Image(systemName: "arrow.up") }
                        .buttonStyle(.accentProminent)
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .keyboardShortcut(.return, modifiers: [.command])
                        .help("Senden (Return)")
                }
            }
        }
        .padding(10)
    }

    private func ask(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        chat.send(text, focusPath: focusPath, focusPage: focusPage)
        draft = ""
    }
}

/// Quellen als kleine, anklickbare Kapseln („VL 3 · S. 12“).
private struct FlowChips: View {
    let sources: [ChatSource]
    let onOpen: (ChatSource) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(sources) { s in
                    Button { onOpen(s) } label: {
                        HStack(spacing: 4) {
                            Text("\(s.n)").font(.system(size: 10, weight: .bold))
                            Text(s.label).font(.system(size: 11)).lineLimit(1)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.primary.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Seite öffnen")
                }
            }
        }
    }
}
