import SwiftUI

/// Rein visuelle Glas-Pille (Design-Entscheidung 1): Symbol + Titel, Breite folgt der Titellänge
/// bis `PillSize.maxWidth`, dezenter Schatten-Halo, leichtes Anheben bei Hover/Drag.
struct GlassPill: View {
    enum Badge: Equatable {
        case none, scanning, missing, linked
        case count(Int)
    }

    var title: String
    var symbol: String
    var size: PillSize
    var badge: Badge = .none
    var isDimmed = false
    /// Von außen erzwungenes Anheben (z. B. während des Ziehens).
    var isLifted = false

    @Environment(\.themeContext) private var theme
    @State private var isHovering = false

    var body: some View {
        let lifted = isLifted || isHovering
        HStack(spacing: size.height * 0.2) {
            Image(systemName: symbol)
                .font(.system(size: size.iconSize, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(minWidth: size.iconSize)
            Text(title)
                .font(.system(size: size.fontSize, weight: size == .large ? .semibold : .medium))
                .tracking(size == .large ? -0.2 : 0)
                .lineLimit(1)
                .truncationMode(.middle)
            badgeView
        }
        .padding(.horizontal, size.horizontalPadding)
        .frame(height: size.height)
        .frame(maxWidth: size.maxWidth)
        .glassSurface(Capsule(), interactive: true)
        .softHalo(lifted ? Theme.Halo.lifted : Theme.Halo.bubble)
        .opacity(isDimmed ? 0.45 : 1)
        .scaleEffect(lifted && !theme.reduceMotion ? (isLifted ? 1.05 : 1.025) : 1)
        .animation(Theme.Motion.hover, value: lifted)
        .contentShape(Capsule())
        .onHover { isHovering = $0 }
    }

    @ViewBuilder
    private var badgeView: some View {
        switch badge {
        case .none:
            EmptyView()
        case .scanning:
            ProgressView().controlSize(.mini)
        case .missing:
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: size.fontSize * 0.85, weight: .medium))
                .foregroundStyle(.secondary)
        case .linked:
            Image(systemName: "link")
                .font(.system(size: size.fontSize * 0.7, weight: .medium))
                .foregroundStyle(.tertiary)
        case .count(let value):
            Text("\(value)")
                .font(.system(size: size.fontSize * 0.78, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill(.primary.opacity(0.06)))
        }
    }
}

/// Runde Glas-Bubble für den Start-Canvas: Symbol über Titel (bis zu zwei Zeilen), Halo, Anheben bei Hover/Drag.
struct GlassOrb: View {
    var title: String
    var symbol: String
    var size: PillSize
    var badge: GlassPill.Badge = .none
    var isDimmed = false
    var isLifted = false

    @Environment(\.themeContext) private var theme
    @State private var isHovering = false

    var body: some View {
        let lifted = isLifted || isHovering
        let d = size.orbDiameter
        VStack(spacing: d * 0.05) {
            Image(systemName: symbol)
                .font(.system(size: d * 0.17, weight: .light))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: max(11, d * (size == .large ? 0.12 : 0.115)),
                              weight: size == .large ? .semibold : .medium))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, d * 0.13)
            badgeView
        }
        .frame(width: d, height: d)
        .glassSurface(Circle(), interactive: true)
        .softHalo(lifted ? Theme.Halo.lifted : Theme.Halo.bubble)
        .opacity(isDimmed ? 0.45 : 1)
        .scaleEffect(lifted && !theme.reduceMotion ? (isLifted ? 1.06 : 1.03) : 1)
        .animation(Theme.Motion.hover, value: lifted)
        .contentShape(Circle())
        .onHover { isHovering = $0 }
    }

    @ViewBuilder
    private var badgeView: some View {
        switch badge {
        case .scanning:
            ProgressView().controlSize(.mini)
        case .missing:
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
        case .count(let value):
            Text("\(value)")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill(.primary.opacity(0.06)))
        case .none, .linked:
            EmptyView()
        }
    }
}

/// Glas-Pille für eine Bubble des Graphen. Ein Klick zoomt in die Bubble hinein (Design-Entscheidung 3).
struct BubbleView: View {
    let node: BubbleNode
    var size: PillSize = .grid
    var isScanning = false
    /// Optional eigene Aktion; Standard: Ebene öffnen und aus der Bubble heraus zoomen.
    var action: (() -> Void)?

    @Environment(AppModel.self) private var model
    @Environment(\.rootSize) private var rootSize
    @State private var frame: CGRect = .zero

    var body: some View {
        Button {
            if let action { action() } else { model.open(node.id, from: origin) }
        } label: {
            GlassPill(title: node.title, symbol: node.symbol, size: size,
                      badge: badge, isDimmed: node.isMissing)
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(RootView.coordinateSpace)) } action: { frame = $0 }
        .help(node.helpText)
        .accessibilityLabel(node.title)
        .accessibilityHint(node.isMissing ? "Ordner nicht gefunden" : "Öffnen")
    }

    private var origin: CanvasPoint? {
        guard rootSize.width > 0, rootSize.height > 0, frame != .zero else { return nil }
        return CanvasPoint(x: frame.midX / rootSize.width, y: frame.midY / rootSize.height)
    }

    private var badge: GlassPill.Badge {
        if isScanning { return .scanning }
        if node.isMissing { return .missing }
        return node.isVirtual ? .none : .linked
    }
}

extension BubbleNode {
    /// SF-Symbol je Bubble-Art (monochrom, dünn).
    var symbol: String {
        switch kind {
        case .root: "book"
        case .timer: "timer"
        case .documents: isVirtual ? "books.vertical" : "graduationcap"
        case .settings: "gearshape"
        case .flashcards: "rectangle.stack"
        case .folder: "folder"
        case .semester: "calendar"
        case .module: "book.closed"
        case .file:
            switch DocumentFileType.from(url: URL(filePath: title)) {
            case .pdf: "doc.richtext"
            case .pptx: "rectangle.on.rectangle"
            case .docx: "doc.text"
            case .image: "photo"
            case nil: "doc"
            }
        }
    }

    var helpText: String {
        if isMissing { return "„\(title)“ wurde im Finder nicht gefunden" }
        return isVirtual ? "Virtuelle Bubble" : "Mit dem Finder verknüpft"
    }
}

extension EnvironmentValues {
    /// Größe des Fensterinhalts – für normalisierte Zoom-Ursprünge.
    @Entry var rootSize: CGSize = .zero
}
