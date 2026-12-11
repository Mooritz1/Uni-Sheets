import AppKit
import SwiftUI

/// Alle runden Bubbles einer Ebene sind gleich groß (Moritz, 2026-12-09, gleicher Wert wie unter Windows).
/// Lange Titel laufen über bis zu vier Zeilen und werden bei Bedarf leicht verkleinert.
enum GridOrbSizing {
    static let diameter: CGFloat = 150
    static let fontSize: CGFloat = 13
    static func textWidth(in diameter: CGFloat) -> CGFloat { diameter * 0.74 }
}

/// Runde Glas-Bubble für Ebenen-Ansichten: Symbol über vollständig lesbarem Titel, Halo, Anheben bei Hover.
/// Bewegung nur beim Überfahren (Entscheidung Moritz 2026-12-07: ruhiges Raster).
struct GridOrb: View {
    let node: BubbleNode
    var isScanning = false

    @Environment(AppModel.self) private var model
    @Environment(\.rootSize) private var rootSize
    @Environment(\.themeContext) private var theme
    @State private var frame: CGRect = .zero
    @State private var isHovering = false
    @State private var dropZone: GridDropZone?

    var body: some View {
        let d = GridOrbSizing.diameter
        Button {
            model.open(node.id, from: origin)
        } label: {
            VStack(spacing: d * 0.04) {
                Image(systemName: node.symbol)
                    .font(.system(size: d * 0.17, weight: .light))
                    .foregroundStyle(.secondary)
                Text(node.title)
                    .font(.system(size: GridOrbSizing.fontSize, weight: .medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .minimumScaleFactor(0.8)
                    .frame(width: GridOrbSizing.textWidth(in: d))
                if !node.tagLabel.isEmpty {
                    Text(node.tagLabel)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .frame(width: GridOrbSizing.textWidth(in: d))
                }
                badge
            }
            .frame(width: d, height: d)
            .glassSurface(Circle(), interactive: true)
            .softHalo(isHovering ? Theme.Halo.lifted : Theme.Halo.bubble)
            .opacity(node.isMissing ? 0.45 : 1)
            .scaleEffect(isHovering && !theme.reduceMotion ? 1.04 : 1)
            .animation(Theme.Motion.hover, value: isHovering)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .overlay { dropIndicator }
        .draggable(node.id.uuidString) {
            Text(node.title).padding(8).glassCapsule()
        }
        .dropDestination(for: String.self) { items, location in
            guard let raw = items.first, let dragged = UUID(uuidString: raw) else { return false }
            dropZone = nil
            let zone = GridDropZone.zone(x: location.x / max(d, 1), canDropInto: model.graph.canDropInto(dragged, target: node.id))
            switch zone {
            case .into: return model.moveBubble(dragged, into: node.id)
            case .before: model.reorder(dragged, relativeTo: node.id, after: false)
            case .after: model.reorder(dragged, relativeTo: node.id, after: true)
            }
            return true
        } isTargeted: { targeted in
            dropZone = targeted ? .into : nil
        }
        .onHover { isHovering = $0 }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(RootView.coordinateSpace)) } action: { frame = $0 }
        .help(node.title)
        .accessibilityLabel(node.title)
        .accessibilityHint(node.isMissing ? "Ordner nicht gefunden" : "Öffnen")
    }

    /// Zeigt beim Ziehen, ob die Bubble in diesen Ordner wandert (Ring) oder daneben einsortiert wird.
    @ViewBuilder
    private var dropIndicator: some View {
        if dropZone != nil {
            Circle().strokeBorder(.primary.opacity(0.55), lineWidth: 2).padding(-4).allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var badge: some View {
        if isScanning {
            ProgressView().controlSize(.mini)
        } else if node.isMissing {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    private var origin: CanvasPoint? {
        guard rootSize.width > 0, rootSize.height > 0, frame != .zero else { return nil }
        return CanvasPoint(x: frame.midX / rootSize.width, y: frame.midY / rootSize.height)
    }
}

/// Wohin eine gezogene Bubble fällt: Mitte = in den Ordner hinein (nur Ordner/Semester), linker/rechter Rand = davor/dahinter
/// einsortieren (schaltet die Ebene auf „manuell“). Gleiche Schwellen wie unter Windows (28 % / 72 %).
enum GridDropZone {
    case before, after, into

    static func zone(x: Double, canDropInto: Bool) -> GridDropZone {
        if canDropInto, x >= 0.28, x <= 0.72 { return .into }
        return x < 0.5 ? .before : .after
    }
}

/// Zentriertes Umbruch-Layout für Bubbles unterschiedlicher Größe: Reihen werden gefüllt, jede Reihe mittig.
struct OrbWrapLayout: Layout {
    var spacing: CGFloat = 22

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func rows(_ subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var result: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let extra = result[result.count - 1].indices.isEmpty ? 0 : spacing
            if !result[result.count - 1].indices.isEmpty,
               result[result.count - 1].width + extra + size.width > maxWidth {
                result.append(Row())
            }
            var row = result[result.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            result[result.count - 1] = row
        }
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 900
        let layout = rows(subviews, maxWidth: maxWidth)
        let height = layout.reduce(0) { $0 + $1.height } + CGFloat(max(0, layout.count - 1)) * spacing
        return CGSize(width: maxWidth, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, maxWidth: bounds.width) {
            var x = bounds.minX + (bounds.width - row.width) / 2
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }
}
