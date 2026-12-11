import PDFKit
import SwiftUI

/// Schwebende Ansicht einer handschriftlichen Mitschrift (Foto/Scan/PDF) neben der Vorlesungs-PDF.
struct HandnotePanel: View {
    let moduleID: UUID
    let notes: [Handnote]
    let activeID: String
    let currentPage: Int
    var setActive: (String) -> Void
    var onClose: () -> Void
    var onRename: (Handnote) -> Void
    var onRelink: (Handnote) -> Void
    var onDelete: (Handnote) -> Void

    @Environment(AppModel.self) private var model
    @State private var zoom = 1.0

    private var note: Handnote? { notes.first { $0.id == activeID } ?? notes.first }

    var body: some View {
        if let note {
            let sameSpot = notes.filter { $0.pageIndex == note.pageIndex }
            let url = model.annotations.handnoteURL(note, moduleID: moduleID)
            VStack(spacing: 0) {
                HStack(spacing: Theme.Spacing.xs) {
                    Image(systemName: "paperclip").foregroundStyle(.secondary)
                    Text(note.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    if let page = note.pageIndex {
                        Text("zu S. \(page + 1)").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    iconButton("minus", "Verkleinern") { zoom = max(0.4, zoom / 1.2) }
                    iconButton("plus", "Vergrößern") { zoom = min(4, zoom * 1.2) }
                    iconButton("xmark", "Schließen", action: onClose)
                }
                .padding(.horizontal, Theme.Spacing.s)
                .frame(height: 38)
                if sameSpot.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(sameSpot) { other in
                                Button(other.title) { setActive(other.id) }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 11.5, weight: other.id == note.id ? .semibold : .regular))
                                    .padding(.horizontal, 10).padding(.vertical, 4)
                                    .background(Capsule().fill(.primary.opacity(other.id == note.id ? 0.1 : 0.04)))
                            }
                        }
                        .padding(.horizontal, Theme.Spacing.s)
                    }
                    .padding(.bottom, 4)
                }
                Divider().opacity(0.5)
                content(note: note, url: url)
                Divider().opacity(0.5)
                HStack(spacing: Theme.Spacing.xs) {
                    Button("Umbenennen") { onRename(note) }
                    Button("Zu S. \(currentPage + 1) verschieben") { onRelink(note) }
                        .help("Mit der aktuell sichtbaren Seite verknüpfen")
                    Spacer()
                    Button("Entfernen", role: .destructive) { onDelete(note) }
                }
                .controlSize(.small)
                .padding(Theme.Spacing.s)
            }
            .frame(minWidth: 280, idealWidth: 420, maxWidth: 520)
            .frame(maxHeight: .infinity)
            .glassCard(radius: Theme.Radius.card)
            .padding(Theme.Spacing.s)
            .shadow(color: .black.opacity(0.12), radius: 18, y: 6)
            .onChange(of: note.id) { _, _ in zoom = 1 }
        }
    }

    @ViewBuilder
    private func content(note: Handnote, url: URL) -> some View {
        switch note.kind {
        case .image:
            GeometryReader { proxy in
                ScrollView([.horizontal, .vertical]) {
                    if let image = NSImage(contentsOf: url) {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: max(100, proxy.size.width * zoom))
                    } else {
                        ContentUnavailableView("Datei fehlt", systemImage: "photo.badge.exclamationmark",
                                               description: Text("Die kopierte Mitschrift wurde nicht gefunden."))
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    }
                }
            }
        case .pdf:
            PDFKitView(url: url, config: nil)
        }
    }

    private func iconButton(_ image: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: image).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                .frame(width: 24, height: 24).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
