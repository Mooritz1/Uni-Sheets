import SwiftUI

/// Start-Canvas: Titel mit Ambient-Glow, links „Timer Optionen“ (+ Start ▷),
/// rechts „Unterlagen“ mit verknüpften Unter-Bubbles, unten links „App-Einstellungen“.
///
/// Vorläufiges Layout aus Phase 1 – Feinschliff (Bewegung, Verbindungen, Abstände) folgt in Phase 3
/// nach der Design-Abstimmung.
struct StartCanvasView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme
    @State private var arranged = false

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let graph = model.graph
            let documents = graph.systemNode(.documents)
            let docCenter = CGPoint(x: size.width * 0.66, y: size.height * 0.5)
            let children = documents.map { graph.sortedChildren(of: $0.id) } ?? []
            let childPositions = orbit(count: children.count, around: docCenter, in: size)

            ZStack {
                // Verbindungslinien Unterlagen → Unter-Bubbles (Hairlines).
                Canvas { context, _ in
                    for point in childPositions {
                        var path = Path()
                        path.move(to: docCenter)
                        path.addLine(to: point)
                        context.stroke(path, with: .color(.primary.opacity(theme.hairline)), lineWidth: 0.75)
                    }
                }
                .opacity(arranged ? 1 : 0)
                .allowsHitTesting(false)

                Text("Uni-Sheets")
                    .font(.system(size: 44, weight: .semibold, design: .default))
                    .tracking(-0.5)
                    .ambientGlow()
                    .position(x: size.width / 2, y: max(90, size.height * 0.14))

                if let timerNode = graph.systemNode(.timer) {
                    HStack(spacing: Theme.Spacing.s) {
                        bubble(timerNode, diameter: Theme.Bubble.systemDiameter)
                        Button { model.timer.toggle() } label: {
                            Image(systemName: model.timer.status == .running ? "pause.fill" : "play.fill")
                                .font(.system(size: 14, weight: .medium))
                                .frame(width: 40, height: 40)
                                .glassSurface(Circle(), interactive: true)
                        }
                        .buttonStyle(.plain)
                        .help(model.timer.status == .running ? "Timer pausieren" : "Timer starten")
                    }
                    .position(place(CGPoint(x: size.width * 0.2, y: size.height * 0.5), size))
                }

                if let documents {
                    bubble(documents, diameter: Theme.Bubble.systemDiameter)
                        .position(place(docCenter, size))
                    ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
                        bubble(child, diameter: Theme.Bubble.childDiameter * 0.85)
                            .position(arranged ? childPositions[index] : docCenter)
                            .opacity(arranged ? 1 : 0)
                    }
                    if children.isEmpty {
                        LinkFolderPrompt(parentID: documents.id)
                            .position(x: docCenter.x, y: docCenter.y + Theme.Bubble.systemDiameter / 2 + 56)
                    }
                }

                if let settingsNode = graph.systemNode(.settings) {
                    bubble(settingsNode, diameter: Theme.Bubble.childDiameter * 0.8)
                        .position(place(CGPoint(x: 90, y: size.height - 90), size))
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .onAppear {
            if theme.reduceMotion { arranged = true } else {
                withAnimation(Theme.Motion.arrange.delay(0.05)) { arranged = true }
            }
        }
    }

    private func bubble(_ node: BubbleNode, diameter: CGFloat) -> some View {
        BubbleView(node: node, diameter: diameter,
                   isScanning: model.scanningNodeIDs.contains(node.id)) {
            model.open(node.id)
        }
        .contextMenu { BubbleContextMenu(node: node) }
    }

    /// Vor dem Arrangieren starten alle Bubbles leicht zur Mitte versetzt.
    private func place(_ target: CGPoint, _ size: CGSize) -> CGPoint {
        guard !arranged else { return target }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        return CGPoint(x: target.x + (center.x - target.x) * 0.18, y: target.y + (center.y - target.y) * 0.18)
    }

    /// Positionen der Unter-Bubbles auf einer Ellipse um „Unterlagen“, innerhalb des Fensters.
    private func orbit(count: Int, around center: CGPoint, in size: CGSize) -> [CGPoint] {
        guard count > 0 else { return [] }
        let radiusX = min(size.width - center.x - 80, 260)
        let radiusY = min(center.y - 140, size.height - center.y - 80, 230)
        let start = -Double.pi / 2
        return (0..<count).map { i in
            let angle = start + 2 * .pi * Double(i) / Double(count)
            return CGPoint(x: center.x + CGFloat(cos(angle)) * radiusX,
                           y: center.y + CGFloat(sin(angle)) * radiusY)
        }
    }
}

/// Hinweis + Aktion, wenn noch kein Uni-Ordner verknüpft ist.
struct LinkFolderPrompt: View {
    let parentID: UUID
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            Task {
                guard let url = await FinderPicker.pick(.folder, message: "Wähle deinen Uni-Ordner. Uni-Sheets liest ihn nur und ändert nichts.") else { return }
                await model.createLinkedBubble(for: url, under: parentID, autoScan: true)
            }
        } label: {
            Label("Uni-Ordner verknüpfen", systemImage: "folder.badge.plus")
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.vertical, Theme.Spacing.xs)
                .glassCapsule(interactive: true)
        }
        .buttonStyle(.plain)
    }
}
