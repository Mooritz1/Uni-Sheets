import SwiftUI

/// Eine einzelne Glas-Bubble.
struct BubbleView: View {
    let node: BubbleNode
    var diameter: CGFloat = Theme.Bubble.childDiameter
    var isScanning = false
    var action: () -> Void

    @Environment(\.themeContext) private var theme
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: Theme.Spacing.xxs) {
                Image(systemName: symbol)
                    .font(.system(size: diameter * 0.15, weight: .light))
                    .foregroundStyle(.secondary)
                Text(node.title)
                    .font(.system(size: max(11, diameter * 0.1), weight: .medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, diameter * 0.12)
            }
            .frame(width: diameter, height: diameter)
            .glassSurface(Circle(), interactive: true)
            .overlay(alignment: .topTrailing) { badge }
            .opacity(node.isMissing ? 0.45 : 1)
            .scaleEffect(isHovering && !theme.reduceMotion ? 1.04 : 1)
            .animation(Theme.Motion.hover, value: isHovering)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(helpText)
        .accessibilityLabel(node.title)
        .accessibilityHint(node.isMissing ? "Ordner nicht gefunden" : "Öffnen")
    }

    @ViewBuilder
    private var badge: some View {
        if isScanning {
            ProgressView().controlSize(.small)
                .padding(6).glassSurface(Circle())
        } else if node.isMissing {
            Image(systemName: "exclamationmark")
                .font(.system(size: 10, weight: .bold))
                .frame(width: 22, height: 22)
                .glassSurface(Circle())
        } else if !node.isVirtual {
            Image(systemName: "link")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .glassSurface(Circle())
        }
    }

    private var helpText: String {
        if node.isMissing { return "„\(node.title)“ wurde im Finder nicht gefunden" }
        return node.isVirtual ? "Virtuelle Bubble" : "Mit dem Finder verknüpft"
    }

    private var symbol: String {
        switch node.kind {
        case .root: "sparkles"
        case .timer: "timer"
        case .documents: "books.vertical"
        case .settings: "gearshape"
        case .folder: "folder"
        case .semester: "calendar"
        case .module: "book.closed"
        case .file:
            switch DocumentFileType.from(url: URL(filePath: node.title)) {
            case .pdf: "doc.richtext"
            case .pptx: "rectangle.on.rectangle"
            case .docx: "doc.text"
            case .image: "photo"
            case nil: "doc"
            }
        }
    }
}
