import QuickLookUI
import SwiftUI

/// Modul-Ansicht (Phase-1-Stand): Header mit Modulname + Timer-Pill, links alle Dokumente
/// des Modulordners, rechts der Viewer. Themen-Seitenleiste, Stichpunkt-Karte (Split-Screen)
/// und Klausurtermin folgen in Phase 2/4 auf Basis von `ModuleIndex`.
struct ModuleView: View {
    let node: BubbleNode
    @Environment(AppModel.self) private var model
    @State private var documents: [ScannedItem] = []
    @State private var selection: String?
    @State private var moduleURL: URL?
    @State private var loadError: String?

    var body: some View {
        VStack(spacing: 0) {
            header
            HStack(spacing: 0) {
                sidebar
                    .frame(width: 280)
                Divider().opacity(0.4)
                viewer
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: node.id) { await loadDocuments() }
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text(node.title)
                    .font(.system(size: 26, weight: .semibold))
                if let mode = model.pendingAnalysis[node.id] {
                    Text(mode == .structured ? "Vorlesungen erkannt · Analyse ausstehend" : "Dateisammlung · Analyse ausstehend")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            TimerPill()
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.top, 64)
        .padding(.bottom, Theme.Spacing.m)
    }

    private var sidebar: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(documents, id: \.relativePath) { item in
                    Button { selection = item.relativePath } label: {
                        HStack(spacing: Theme.Spacing.xs) {
                            Image(systemName: item.fileType == .pdf ? "doc.richtext" : "doc")
                                .foregroundStyle(.secondary)
                            Text(item.relativePath)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.system(size: 12.5))
                        .padding(.horizontal, Theme.Spacing.s)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(selection == item.relativePath ? Color.primary.opacity(0.07) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(Theme.Spacing.s)
        }
        .glassCard(radius: 0)
    }

    @ViewBuilder
    private var viewer: some View {
        if let loadError {
            ContentUnavailableView("Modulordner nicht erreichbar", systemImage: "folder.badge.questionmark",
                                   description: Text(loadError))
        } else if let selection, let base = moduleURL {
            let url = base.appending(path: selection)
            if DocumentFileType.from(url: url) == .pdf {
                PDFKitView(url: url)
            } else {
                QuickLookPreview(url: url)
            }
        } else if node.isVirtual {
            ContentUnavailableView("Virtuelles Modul", systemImage: "link.badge.plus",
                                   description: Text("Verknüpfe das Modul per Rechtsklick mit einem Finder-Ordner."))
        } else {
            ContentUnavailableView("Dokument wählen", systemImage: "doc.text.magnifyingglass",
                                   description: Text("Wähle links eine Datei aus."))
        }
    }

    private func loadDocuments() async {
        guard !node.isVirtual else { documents = []; return }
        guard let url = model.resolveURL(for: node.id) else {
            loadError = "„\(node.title)“ wurde im Finder nicht gefunden."
            return
        }
        moduleURL = url
        let access = SecurityScopedAccess(url)
        let scanned = await Task.detached(priority: .userInitiated) {
            (try? FolderScanner(maxDepth: 6).scan(root: access.url)) ?? ScannedItem(
                name: "", relativePath: "", isDirectory: true, fileType: nil, children: [])
        }.value
        documents = Self.flattenFiles(scanned)
        if selection == nil { selection = documents.first?.relativePath }
    }

    static func flattenFiles(_ item: ScannedItem) -> [ScannedItem] {
        item.children.flatMap { $0.isDirectory ? flattenFiles($0) : [$0] }
    }
}

/// Quick-Look-Vorschau für Nicht-PDF-Formate (PPTX, DOCX, Bilder).
struct QuickLookPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view: QLPreviewView = QLPreviewView(frame: .zero, style: .normal)
        view.autostarts = true
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if view.previewItem?.previewItemURL != url {
            view.previewItem = url as NSURL
        }
    }
}

/// Einzelne Datei-Bubble: zeigt die Datei direkt an.
struct DocumentPreviewView: View {
    let node: BubbleNode
    @Environment(AppModel.self) private var model
    @State private var url: URL?
    @State private var resolved = false

    var body: some View {
        Group {
            if let url {
                if DocumentFileType.from(url: url) == .pdf {
                    PDFKitView(url: url)
                } else {
                    QuickLookPreview(url: url)
                }
            } else if resolved {
                ContentUnavailableView("Datei nicht gefunden", systemImage: "doc.badge.ellipsis")
            }
        }
        .padding(.top, 60)
        .task(id: node.id) {
            url = model.resolveURL(for: node.id)
            resolved = true
        }
    }
}
