import SwiftUI

/// Ebenen-Ansicht für „Unterlagen“, Ordner und Semester:
/// Überschrift oben, darunter alphabetisch sortierte Glas-Bubbles (5 pro Zeile),
/// unten links „App-Einstellungen“.
struct BubbleGridView: View {
    let node: BubbleNode
    @Environment(AppModel.self) private var model

    private let columns = Array(repeating: GridItem(.flexible(), spacing: Theme.Spacing.l),
                                count: Theme.Bubble.columns)

    var body: some View {
        let children = model.graph.sortedChildren(of: node.id)
        ZStack(alignment: .bottomLeading) {
            ScrollView {
                VStack(spacing: Theme.Spacing.xl) {
                    header
                    if children.isEmpty {
                        emptyState
                    } else {
                        LazyVGrid(columns: columns, spacing: Theme.Spacing.l) {
                            ForEach(children) { child in
                                BubbleView(node: child, diameter: Theme.Bubble.gridDiameter,
                                           isScanning: model.scanningNodeIDs.contains(child.id)) {
                                    model.open(child.id)
                                }
                                .contextMenu { BubbleContextMenu(node: child) }
                            }
                        }
                        .frame(maxWidth: 5 * (Theme.Bubble.gridDiameter + Theme.Spacing.l))
                    }
                }
                .padding(.top, 84)
                .padding(.bottom, 140)
                .padding(.horizontal, Theme.Spacing.xl)
                .frame(maxWidth: .infinity)
            }
            .contextMenu { BubbleContextMenu(node: node) }

            if let settingsNode = model.graph.systemNode(.settings) {
                BubbleView(node: settingsNode, diameter: Theme.Bubble.childDiameter * 0.7) {
                    model.open(settingsNode.id)
                }
                .padding(Theme.Spacing.l)
            }
        }
    }

    private var header: some View {
        VStack(spacing: Theme.Spacing.xs) {
            Text(node.title)
                .font(.system(size: 34, weight: .semibold))
                .ambientGlow()
            if let path = model.displayPath(for: node.id) {
                Text(path)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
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
                LinkFolderPrompt(parentID: node.id)
            } else {
                Button("Jetzt synchronisieren") { Task { await model.synchronize(nodeID: node.id) } }
            }
        }
        .padding(.top, Theme.Spacing.xxl)
    }
}
