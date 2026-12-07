import SwiftUI

/// Start-Canvas: frei schwebende Glas-Pillen mit Feder-Physik.
///
/// - Oben Mitte der Titel *Uni-Sheets* mit Halo, oben links (auf Titelhöhe) „Timer Optionen“ mit ▷.
/// - Mitte: Haupt-Bubble (Uni-Ordner, z. B. „Köln Studium“) mit den manuell gewählten Unter-Bubbles
///   und der Sammel-Bubble „Dateien“, verbunden durch träge schwingende Linien.
/// - Unten links „App-Einstellungen“.
/// - Jede Bubble ist per Klicken + Halten frei verschiebbar und bleibt dort liegen (gespeichert);
///   Unter-Bubbles folgen ihrer Eltern-Bubble federnd, Bubbles weichen einander sanft aus.
struct StartCanvasView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme
    @State private var simulation = CanvasSimulation()
    @State private var measured: [CanvasKey: CGSize] = [:]
    @State private var grabOffsets: [CanvasKey: CGVector] = [:]
    @State private var showsFiles = false

    private static let space = "canvas"

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let scene = CanvasScene.make(graph: model.graph,
                                         showsLooseFiles: model.settings.canvasShowsLooseFiles,
                                         looseFilesPosition: model.settings.canvasLooseFilesOffset)
            TimelineView(.animation(minimumInterval: nil, paused: !simulation.idleEnabled)) { context in
                let time = context.date.timeIntervalSinceReferenceDate
                layers(scene: scene, size: size, time: simulation.idleEnabled ? time : nil)
            }
            .frame(width: size.width, height: size.height)
            .coordinateSpace(.named(Self.space))
            .onAppear {
                simulation.setMotion(reduced: theme.reduceMotion, idle: model.settings.canvasIdleMotion)
                configure(scene: scene, size: size)
            }
            .onChange(of: LayoutInput(scene: scene, size: size, measured: measured)) { _, input in
                configure(scene: input.scene, size: input.size)
            }
            .onChange(of: MotionInput(reduced: theme.reduceMotion, idle: model.settings.canvasIdleMotion)) { _, motion in
                simulation.setMotion(reduced: motion.reduced, idle: motion.idle)
            }
            .onDisappear { simulation.stop() }
        }
    }

    // MARK: Bubbles

    /// Alle Ebenen des Canvas. `time` ≠ nil → leichtes Schweben (rein zeitabhängig, bildschirmsynchron).
    @ViewBuilder
    private func layers(scene: CanvasScene, size: CGSize, time: Double?) -> some View {
            ZStack {
                ConnectionLayer(simulation: simulation, hairline: theme.hairline, time: time)
                    .allowsHitTesting(false)

                Text("Uni-Sheets")
                    .font(.system(size: 40, weight: .semibold))
                    .tracking(-0.6)
                    .ambientGlow()
                    .position(x: size.width / 2, y: CanvasLayout.titleCenterY)
                    .accessibilityAddTraits(.isHeader)

                ForEach(scene.items) { item in
                    itemView(item, scene: scene, canvasSize: size)
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { measured[item.key] = $0 }
                        .position(displayPosition(of: item.key, scene: scene, size: size, time: time))
                        .opacity(simulation.position(of: item.key) == nil ? 0 : 1)
                        .gesture(dragGesture(for: item, canvasSize: size))
                        .zIndex(simulation.isDragged(item.key) ? 10 : (item.role == .main ? 2 : 1))
                }

                if let main = scene.mainKey, let mainPoint = simulation.position(of: main),
                   let documents = model.graph.systemNode(.documents), documents.isVirtual,
                   documents.childIDs.isEmpty {
                    LinkFolderPrompt(nodeID: documents.id)
                        .position(x: mainPoint.x, y: mainPoint.y + 64)
                }
            }
        .frame(width: size.width, height: size.height)
    }

    private func displayPosition(of key: CanvasKey, scene: CanvasScene, size: CGSize, time: Double?) -> CGPoint {
        let base = simulation.position(of: key)
            ?? CanvasLayout.spawnPoint(for: key, scene: scene, anchors: [:], size: size)
        guard let time, !simulation.isDragged(key) else { return base }
        return base + IdleFloat.offset(phase: IdleFloat.phase(for: key), time: time)
    }


    @ViewBuilder
    private func itemView(_ item: CanvasScene.Item, scene: CanvasScene, canvasSize: CGSize) -> some View {
        let lifted = simulation.isDragged(item.key)
        switch item.role {
        case .timer:
            if let node = item.nodeID.flatMap({ model.graph[$0] }) {
                GlassOrb(title: node.title, symbol: node.symbol, size: item.pillSize, isLifted: lifted)
                    .onTapGesture { open(node.id, key: item.key, canvasSize: canvasSize) }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { open(node.id, key: item.key, canvasSize: canvasSize) }
                    // Start-Symbol ▷ direkt an der Timer-Bubble.
                    .overlay(alignment: .bottomTrailing) {
                        TimerStartButton(height: 34)
                            .offset(x: 14, y: 4)
                    }
                .contextMenu { canvasMenu(for: item) }
            }
        case .looseFiles:
            GlassOrb(title: item.title, symbol: "doc.on.doc", size: item.pillSize,
                      badge: .count(scene.looseFileIDs.count), isLifted: lifted)
                .onTapGesture { showsFiles = true }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Dateien, \(scene.looseFileIDs.count)")
                .accessibilityAction { showsFiles = true }
                .popover(isPresented: $showsFiles, arrowEdge: .bottom) {
                    LooseFilesList(fileIDs: scene.looseFileIDs) { id in
                        showsFiles = false
                        open(id, key: item.key, canvasSize: canvasSize)
                    }
                }
                .contextMenu { canvasMenu(for: item) }
        case .main, .child, .settings:
            if let node = item.nodeID.flatMap({ model.graph[$0] }) {
                GlassOrb(title: node.title, symbol: node.symbol, size: item.pillSize,
                          badge: badge(for: node), isDimmed: node.isMissing, isLifted: lifted)
                    .onTapGesture { open(node.id, key: item.key, canvasSize: canvasSize) }
                    .help(node.helpText)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(node.title)
                    .accessibilityAction { open(node.id, key: item.key, canvasSize: canvasSize) }
                    .contextMenu { canvasMenu(for: item) }
            }
        }
    }

    @ViewBuilder
    private func canvasMenu(for item: CanvasScene.Item) -> some View {
        if let id = item.nodeID, let node = model.graph[id] {
            if item.role == .main {
                CanvasSelectionMenu(mainID: id)
                Divider()
            }
            BubbleContextMenu(node: node)
            Divider()
        } else if item.role == .looseFiles {
            Button("„Dateien“ vom Canvas ausblenden") { model.settings.canvasShowsLooseFiles = false }
            Divider()
        }
        Button("Position zurücksetzen") { resetPosition(item) }
            .disabled(item.savedPosition == nil)
    }

    private func badge(for node: BubbleNode) -> GlassPill.Badge {
        if model.scanningNodeIDs.contains(node.id) { return .scanning }
        if node.isMissing { return .missing }
        return .none
    }

    private func open(_ id: UUID, key: CanvasKey, canvasSize: CGSize) {
        guard let point = simulation.position(of: key), canvasSize.width > 0, canvasSize.height > 0 else {
            model.open(id)
            return
        }
        model.open(id, from: CanvasPoint(x: point.x / canvasSize.width, y: point.y / canvasSize.height))
    }

    // MARK: Ziehen

    private func dragGesture(for item: CanvasScene.Item, canvasSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if grabOffsets[item.key] == nil {
                    let center = simulation.position(of: item.key) ?? value.startLocation
                    grabOffsets[item.key] = center - value.startLocation
                    simulation.beginDrag(item.key)
                }
                simulation.drag(item.key, to: value.location + (grabOffsets[item.key] ?? .zero))
            }
            .onEnded { _ in
                grabOffsets[item.key] = nil
                guard let rest = simulation.endDrag(item.key) else { return }
                persist(item, anchor: rest.anchor, offset: rest.offset, canvasSize: canvasSize)
            }
    }

    private func persist(_ item: CanvasScene.Item, anchor: CGPoint, offset: CGVector?, canvasSize: CGSize) {
        let point: CanvasPoint
        if let offset {
            point = CanvasPoint(x: offset.dx, y: offset.dy)
        } else {
            guard canvasSize.width > 0, canvasSize.height > 0 else { return }
            point = CanvasPoint(x: anchor.x / canvasSize.width, y: anchor.y / canvasSize.height)
        }
        switch item.key {
        case .node(let id): model.setCanvasPosition(id, to: point)
        case .looseFiles: model.settings.canvasLooseFilesOffset = point
        }
    }

    private func resetPosition(_ item: CanvasScene.Item) {
        switch item.key {
        case .node(let id): model.setCanvasPosition(id, to: nil)
        case .looseFiles: model.settings.canvasLooseFilesOffset = nil
        }
    }

    // MARK: Layout → Physik

    private func configure(scene: CanvasScene, size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        var halfSizes: [CanvasKey: CGSize] = [:]
        for item in scene.items {
            if let measuredSize = measured[item.key], measuredSize.width > 0 {
                halfSizes[item.key] = CGSize(width: measuredSize.width / 2, height: measuredSize.height / 2)
            } else {
                halfSizes[item.key] = CanvasLayout.estimatedHalfSize(title: item.title, size: item.pillSize)
            }
        }
        let targets = CanvasLayout.targets(for: scene, in: size, halfSizes: halfSizes)
        let anchors = Dictionary(uniqueKeysWithValues: targets.map { ($0.key, $0.anchor) })
        simulation.configure(targets, edges: scene.edges,
                             bounds: CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 8)) { key in
            theme.reduceMotion
                ? anchors[key] ?? .zero
                : CanvasLayout.spawnPoint(for: key, scene: scene, anchors: anchors, size: size)
        }
    }

    private struct LayoutInput: Equatable {
        var scene: CanvasScene
        var size: CGSize
        var measured: [CanvasKey: CGSize]
    }

    private struct MotionInput: Equatable {
        var reduced: Bool
        var idle: Bool
    }
}

// MARK: - Verbindungslinien

/// Hairline-Kurven zwischen Eltern- und Unter-Bubbles. Der Kontrollpunkt jeder Kurve hängt an einer
/// eigenen, schwach gedämpften Feder → die Linien schwingen bei Bewegungen leicht nach (Entscheidung 2).
private struct ConnectionLayer: View {
    let simulation: CanvasSimulation
    let hairline: Double
    var time: Double?

    private func shifted(_ key: CanvasKey, _ point: CGPoint, physics: BubblePhysics<CanvasKey>) -> CGPoint {
        guard let time, !(physics.body(key)?.isDragged ?? false) else { return point }
        return point + IdleFloat.offset(phase: IdleFloat.phase(for: key), time: time)
    }

    var body: some View {
        // Im `body` lesen, damit Observation jede Physik-Änderung als Neuzeichnen registriert.
        let physics = simulation.physics
        Canvas { context, _ in
            for edge in physics.edgeOrder {
                guard let a = physics.body(edge.from), let b = physics.body(edge.to),
                      let control = physics.controlPoint(of: edge) else { continue }
                let centerA = shifted(edge.from, a.position, physics: physics)
                let centerB = shifted(edge.to, b.position, physics: physics)
                let start = BubblePhysics<CanvasKey>.capsuleBoundary(center: centerA, halfSize: a.halfSize, toward: control)
                let end = BubblePhysics<CanvasKey>.capsuleBoundary(center: centerB, halfSize: b.halfSize, toward: control)
                var path = Path()
                path.move(to: start)
                path.addQuadCurve(to: end, control: control)
                context.stroke(path, with: .color(.primary.opacity(min(0.6, hairline * 1.9))),
                               style: StrokeStyle(lineWidth: 1, lineCap: .round))
                // Kleine Ankerpunkte an den Enden.
                for point in [start, end] {
                    let dot = Path(ellipseIn: CGRect(x: point.x - 1.75, y: point.y - 1.75, width: 3.5, height: 3.5))
                    context.fill(dot, with: .color(.primary.opacity(min(0.7, hairline * 2.4))))
                }
            }
        }
    }
}

// MARK: - Bausteine

/// Runder Start-/Pause-Knopf an „Timer Optionen“; zeigt bei laufendem Timer die Restzeit.
private struct TimerStartButton: View {
    var height: CGFloat
    @Environment(AppModel.self) private var model

    var body: some View {
        let timer = model.timer
        let active = timer.status != .idle
        Button { timer.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: timer.status == .running ? "pause.fill" : "play.fill")
                    .font(.system(size: height * 0.3, weight: .medium))
                if active {
                    Text(timer.formattedRemaining)
                        .font(.system(size: height * 0.32, weight: .semibold).monospacedDigit())
                        .contentTransition(.numericText(countsDown: true))
                }
            }
            .padding(.horizontal, active ? height * 0.36 : 0)
            .frame(minWidth: height, minHeight: height)
            .glassSurface(Capsule(), interactive: true)
            .softHalo()
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(Theme.Motion.hover, value: active)
        .help(timer.status == .running ? "Timer pausieren" : "Timer starten")
        .accessibilityLabel(timer.status == .running ? "Timer pausieren" : "Timer starten")
    }
}

/// Inhalt der Sammel-Bubble „Dateien“: lose Dateien direkt im Uni-Ordner.
private struct LooseFilesList: View {
    let fileIDs: [UUID]
    var open: (UUID) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(fileIDs, id: \.self) { id in
                    if let node = model.graph[id] {
                        Button { open(id) } label: {
                            Label(node.title, systemImage: node.symbol)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, Theme.Spacing.s)
                                .padding(.vertical, 7)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(HoverRowStyle())
                        .opacity(node.isMissing ? 0.45 : 1)
                    }
                }
            }
            .padding(Theme.Spacing.xs)
        }
        .frame(width: 320)
        .frame(maxHeight: 360)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Zeile mit sanfter Hover-Fläche (Listen in Popovern).
struct HoverRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverRow(configuration: configuration)
    }

    private struct HoverRow: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 13))
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.primary.opacity(configuration.isPressed ? 0.1 : (hovering ? 0.06 : 0)))
                )
                .onHover { hovering = $0 }
        }
    }
}

/// Menü der Haupt-Bubble: welche Ordner auf dem Canvas erscheinen (manuelle Auswahl, Entscheidung 5).
struct CanvasSelectionMenu: View {
    let mainID: UUID
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu("Auf dem Canvas zeigen") {
            let children = model.graph.sortedChildren(of: mainID).filter { $0.kind != .file }
            if children.isEmpty {
                Text("Noch keine Ordner")
            }
            ForEach(children) { child in
                Toggle(child.title, isOn: Binding(
                    get: { model.isShownOnCanvas(child.id) },
                    set: { model.setShownOnCanvas(child.id, $0) }))
            }
            Divider()
            Toggle("Sammel-Bubble „Dateien“", isOn: Binding(
                get: { model.settings.canvasShowsLooseFiles },
                set: { model.settings.canvasShowsLooseFiles = $0 }))
        }
    }
}

/// Hinweis + Aktion, solange noch kein Uni-Ordner verknüpft ist: verknüpft die Haupt-Bubble selbst.
struct LinkFolderPrompt: View {
    let nodeID: UUID
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            Task {
                guard let url = await FinderPicker.pick(.folder, message: "Wähle deinen Uni-Ordner. Uni-Sheets liest ihn nur und ändert nichts.") else { return }
                await model.link(nodeID, to: url, autoScan: true)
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
