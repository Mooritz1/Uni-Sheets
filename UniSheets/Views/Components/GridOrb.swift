import AppKit
import SwiftUI

/// Größenbestimmung der runden Bubbles in den Ebenen-Ansichten: Der Durchmesser wächst in Stufen mit dem Titel,
/// bis Titel vollständig (mehrzeilig, ohne Kürzung) hineinpasst.
enum GridOrbSizing {
    static let steps: [CGFloat] = [112, 128, 144, 160, 176, 192, 212]
    static let fontSize: CGFloat = 13

    static func diameter(for title: String) -> CGFloat {
        for d in steps where fits(title, in: d) { return d }
        return steps[steps.count - 1]
    }

    /// Breite, die der Text innerhalb der Bubble nutzen darf.
    static func textWidth(in diameter: CGFloat) -> CGFloat { diameter * 0.74 }

    private static func fits(_ title: String, in diameter: CGFloat) -> Bool {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let width = textWidth(in: diameter)
        // Kein Wort darf umbrochen werden müssen.
        for word in title.split(whereSeparator: { $0.isWhitespace }) {
            let w = (String(word) as NSString).size(withAttributes: attributes).width
            if w > width { return false }
        }
        let box = (title as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes)
        // Platz für Symbol (oben) und Abstand: Text darf etwa die untere 45 % der Kugel füllen.
        return box.height <= diameter * 0.46
    }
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

    var body: some View {
        let d = GridOrbSizing.diameter(for: node.title)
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
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: GridOrbSizing.textWidth(in: d))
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
        .onHover { isHovering = $0 }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(RootView.coordinateSpace)) } action: { frame = $0 }
        .help(node.title)
        .accessibilityLabel(node.title)
        .accessibilityHint(node.isMissing ? "Ordner nicht gefunden" : "Öffnen")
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
