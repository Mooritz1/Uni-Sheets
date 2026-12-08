import SwiftUI

/// Ebenen-Ansicht für Haupt-Ordner, Ordner und Semester:
/// Überschrift mit Halo oben, darunter runde Glas-Bubbles (Größe nach Titel, voll lesbar, Reihen zentriert; Ordner/Module
/// natürlich-alphabetisch, danach Dateien), unten links „App-Einstellungen“.
struct BubbleGridView: View {
    let node: BubbleNode
    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme
    @State private var appeared = false
    /// Höhe der oberen Leiste (`BreadcrumbBar` samt Abstand), unter der das Raster beginnt.
    static let topBarHeight: CGFloat = 64

    var body: some View {
        let children = Self.ordered(model.graph.sortedChildren(of: node.id))
        ZStack(alignment: .bottomLeading) {
            ScrollView {
                VStack(spacing: Theme.Spacing.xl) {
                    header(count: children.count)
                    if children.isEmpty {
                        emptyState
                    } else {
                        // Runde Bubbles, Größe folgt dem Titel (voll lesbar), jede Reihe zentriert.
                        OrbWrapLayout(spacing: Theme.Bubble.gridSpacing + 6) {
                            ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
                                GridOrb(node: child, isScanning: model.scanningNodeIDs.contains(child.id))
                                    .contextMenu { BubbleContextMenu(node: child) }
                                    .opacity(appeared ? 1 : 0)
                                    .offset(y: appeared ? 0 : 10)
                                    .animation(theme.reduceMotion ? nil
                                               : Theme.Motion.gridAppear.delay(Double(min(index, 20)) * 0.025),
                                               value: appeared)
                            }
                        }
                        .frame(maxWidth: 980)
                    }
                }
                .padding(.top, 20)
                .padding(.bottom, 120)
                .padding(.horizontal, Theme.Spacing.xl)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.automatic)
            // Eigene Zeile für die Leiste oben (Pfad, Timer): Der Inhalt beginnt darunter und scrollt nicht
            // unter die Pillen, damit die erste Bubble-Reihe nie verdeckt wird (wie in der Windows-App).
            .clipped()
            .padding(.top, Self.topBarHeight)
            .contextMenu { BubbleContextMenu(node: node) }

            if let settingsNode = model.graph.systemNode(.settings) {
                BubbleView(node: settingsNode, size: .compact)
                    .padding(Theme.Spacing.l)
            }
        }
        .onAppear { appeared = true }
    }

    /// Ordner, Semester und Module zuerst (natürlich sortiert), danach Dateien.
    static func ordered(_ nodes: [BubbleNode]) -> [BubbleNode] {
        nodes.filter { $0.kind != .file } + nodes.filter { $0.kind == .file }
    }

    static func rows(_ nodes: [BubbleNode]) -> [[BubbleNode]] {
        stride(from: 0, to: nodes.count, by: Theme.Bubble.columns).map {
            Array(nodes[$0..<min($0 + Theme.Bubble.columns, nodes.count)])
        }
    }

    private func header(count: Int) -> some View {
        VStack(spacing: Theme.Spacing.xs) {
            Text(node.title)
                .font(.system(size: 34, weight: .semibold))
                .tracking(-0.4)
                .ambientGlow()
            if let path = model.displayPath(for: node.id) {
                Text(path)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .frame(maxWidth: 520)
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.m) {
            Text(node.isVirtual
                 ? "Noch leer. Verknüpfe einen Finder-Ordner oder lege per Rechtsklick virtuelle Bubbles an."
                 : "Dieser Ordner enthält noch keine Unterordner oder Dokumente.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if node.isVirtual {
                LinkFolderPrompt(nodeID: node.id)
            } else {
                Button("Jetzt synchronisieren") { Task { await model.synchronize(nodeID: node.id) } }
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, Theme.Spacing.m)
                    .padding(.vertical, Theme.Spacing.xs)
                    .glassCapsule(interactive: true)
            }
        }
        .padding(.top, Theme.Spacing.xxl)
    }
}
