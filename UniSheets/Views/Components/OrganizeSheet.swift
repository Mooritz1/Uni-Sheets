import SwiftUI

/// „Organisieren“: grobe Festlegung der Struktur (Art, Start-Canvas, sichtbar), neue Ordner, Dateien einspielen und
/// „Struktur von null anlegen“ aus einer eingerückten Liste. Spiegel von windows/src/renderer/components/Organize.tsx.
struct OrganizeSheet: View {
    let rootID: UUID
    @Environment(AppModel.self) private var model
    @Environment(BubbleEditCoordinator.self) private var editor
    @State private var expanded: Set<UUID> = []
    @State private var draft = ""
    @State private var targetID: UUID?
    @State private var message = ""

    private static let example = "Inhalt\n  1. Semester\n    Mathematik\n    Physik\n  2. Semester\nPraxissemester\n  Mercedes\nSonstiges"

    private func kids(_ id: UUID) -> [BubbleNode] {
        model.graph.sortedChildren(of: id).filter { $0.kind != .file && !$0.kind.isSystem }
    }

    private var targets: [BubbleNode] {
        var out: [BubbleNode] = []
        func walk(_ n: BubbleNode, _ depth: Int) {
            if n.link?.target == .folder, n.kind != .module { out.append(n) }
            if depth < 6 { for c in kids(n.id) { walk(c, depth + 1) } }
        }
        if let root = model.graph[rootID] { walk(root, 0) }
        return out
    }

    private var target: BubbleNode? {
        (targetID.flatMap { model.graph[$0] }) ?? targets.first
    }

    var body: some View {
        let parsed = StructurePlan.parse(draft)
        let kinds = StructurePlan.kinds(parsed.nodes)
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text("Organisieren: \(model.graph[rootID]?.title ?? "")").font(.headline)
            Text("Hier legst du grob fest, was ein Ordner ist (Semester, Modul, Ordner), was auf dem Start-Canvas erscheint und was ausgeblendet bleibt. Änderungen gelten sofort und bleiben bei jedem Scan erhalten. Dateien auf der Festplatte werden nie verschoben oder gelöscht.")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if let root = model.graph[rootID] { row(root, depth: 0) }
                }
            }
            .frame(minHeight: 160, maxHeight: 260)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))

            Text("Struktur von null anlegen").font(.subheadline.weight(.semibold))
            Text("Eine eingerückte Liste schreiben, die App legt die Ordner auf der Festplatte und die Bubbles in dieser Reihenfolge an. Am Zeilenende optional „(Semester)“, „(Modul)“ oder „(Ordner)“. Bestehende Ordner bleiben unberührt.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("Anlegen in").font(.caption)
                Picker("", selection: Binding(get: { target?.id }, set: { targetID = $0 })) {
                    ForEach(targets) { Text($0.title).tag(Optional($0.id)) }
                }
                .labelsHidden()
                .disabled(targets.isEmpty)
                if targets.isEmpty { Text("Zuerst eine Bubble mit einem Ordner verknüpfen.").font(.caption).foregroundStyle(.secondary) }
            }
            TextEditor(text: $draft)
                .font(.system(size: 12.5, design: .monospaced))
                .frame(height: 120)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
            if !parsed.nodes.isEmpty {
                Text("Vorschau: " + parsed.nodes.prefix(6).enumerated().map { i, n in
                    "\(String(repeating: "  ", count: n.depth))\(n.name) · \(Self.label(kinds[i]))"
                }.joined(separator: "  |  ") + (parsed.nodes.count > 6 ? " … (\(parsed.nodes.count) Ordner)" : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button("Beispiel einfügen") { draft = Self.example }
                Spacer()
                Button("Schließen") { editor.request = nil }.keyboardShortcut(.cancelAction)
                Button("Struktur anlegen") {
                    guard let t = target else { return }
                    Task {
                        if let r = await model.createStructure(under: t.id, text: draft) {
                            message = "\(r.created) Ordner angelegt" + (r.existing > 0 ? ", \(r.existing) gab es schon" : "")
                            draft = ""
                            expanded.insert(t.id)
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(parsed.nodes.isEmpty || target == nil)
            }
        }
        .padding(Theme.Spacing.l)
        .frame(width: 760)
        .onAppear { expanded.insert(rootID) }
    }

    private static func label(_ k: PlanKind) -> String {
        switch k { case .folder: "Ordner"; case .semester: "Semester"; case .module: "Modul" }
    }

    private func row(_ n: BubbleNode, depth: Int) -> AnyView {
        let cs = kids(n.id)
        let isOpen = expanded.contains(n.id)
        return AnyView(VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Button {
                    if isOpen { expanded.remove(n.id) } else { expanded.insert(n.id) }
                } label: {
                    Image(systemName: cs.isEmpty ? "circle.fill" : (isOpen ? "chevron.down" : "chevron.right"))
                        .font(.system(size: cs.isEmpty ? 3 : 10)).frame(width: 14)
                }
                .buttonStyle(.plain)
                .disabled(cs.isEmpty)
                Text(n.title + (n.isMissing == true ? " (fehlt)" : ""))
                    .lineLimit(1).truncationMode(.tail)
                    .opacity(n.isHidden == true ? 0.5 : 1)
                    .help(n.link != nil ? "Mit Ordner verknüpft" : "Virtuelle Bubble (kein Ordner)")
                Spacer(minLength: 8)
                if !n.kind.isSystem {
                    Picker("", selection: Binding(get: { n.kind }, set: { model.setKind(n.id, to: $0) })) {
                        Text("Ordner").tag(BubbleKind.folder)
                        Text("Semester").tag(BubbleKind.semester)
                        Text("Modul").tag(BubbleKind.module)
                    }
                    .labelsHidden().frame(width: 100)
                    Toggle("Canvas", isOn: Binding(get: { model.isShownOnCanvas(n.id) }, set: { model.setShownOnCanvas(n.id, $0) }))
                        .toggleStyle(.checkbox).font(.caption)
                    Toggle("sichtbar", isOn: Binding(get: { n.isHidden != true }, set: { $0 ? model.restore(n.id) : model.hide(n.id) }))
                        .toggleStyle(.checkbox).font(.caption)
                }
                if n.kind != .module {
                    Button("+ Ordner") { newFolder(in: n) }.controlSize(.small)
                }
                if n.link?.target == .folder {
                    Button("Dateien …") {
                        Task { let c = await model.importFiles(into: n.id); if c > 0 { message = "\(c) \(c == 1 ? "Datei" : "Dateien") eingespielt" } }
                    }
                    .controlSize(.small)
                }
            }
            .padding(.leading, CGFloat(depth) * 18 + 6)
            .padding(.vertical, 2)
            if isOpen { ForEach(cs) { row($0, depth: depth + 1) } }
        })
    }

    private func newFolder(in n: BubbleNode) {
        guard let name = TextPrompt.ask(title: "Neuer Ordner", message: "Name (wird in „\(n.title)“ angelegt)", confirm: "Anlegen"),
              !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        Task {
            if n.link?.target == .folder {
                if await model.createFolder(under: n.id, name: name, kind: n.kind == .semester ? .module : .folder) != nil { expanded.insert(n.id) }
            } else {
                _ = model.createVirtualBubble(named: name, kind: n.kind == .semester ? .module : .folder, under: n.id)
                expanded.insert(n.id)
            }
        }
    }
}
