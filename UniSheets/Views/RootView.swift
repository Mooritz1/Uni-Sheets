import SwiftUI

/// Wurzel-View: Hintergrund, Breadcrumbs, Zoom-Übergang zwischen Ebenen und Fenster-Aufhellung
/// beim Timer-Signal.
struct RootView: View {
    nonisolated static let coordinateSpace = "root"

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var editor = BubbleEditCoordinator()
    /// Angezeigte Ebene. Folgt `model.currentNodeID` um einen Runloop-Schritt versetzt, damit die
    /// ausblendende Ebene bereits den neuen Zoom-Ursprung kennt (sonst nutzt SwiftUI den alten).
    @State private var displayedNodeID: UUID?
    @State private var transition = NavigationTransition(zoomingIn: true, anchor: CanvasPoint(x: 0.5, y: 0.5))
    @State private var rootSize: CGSize = .zero

    var body: some View {
        ZStack(alignment: .topLeading) {
            CalmBackground()
            content(for: displayedNode)
                .id(displayedNode.id)
                .transition(zoomTransition)
            BreadcrumbBar()
                .padding(.leading, Theme.Spacing.l)
                .padding(.top, Theme.Spacing.m)
            WindowSignalGlow()
            AnalysisStatusPill()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.trailing, Theme.Spacing.l)
                .padding(.top, Theme.Spacing.m)
        }
        .coordinateSpace(.named(Self.coordinateSpace))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { rootSize = $0 }
        .environment(\.rootSize, rootSize)
        .onChange(of: model.currentNodeID) { _, newID in
            transition = model.lastTransition
            Task { @MainActor in
                if reduceMotion {
                    displayedNodeID = newID
                } else {
                    withAnimation(Theme.Motion.zoom) { displayedNodeID = newID }
                }
            }
        }
        .modifier(BubbleEditingDialogs())
        .modifier(LegacyWakePrompt())
        .environment(editor)
        .environment(\.themeContext, themeContext)
        .tint(Theme.controlTint(model.settings.accent))
        .preferredColorScheme(Theme.colorScheme(model.settings.appearance))
        .frame(minWidth: 980, minHeight: 640)
        .alert(model.alert?.title ?? "",
               isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } }),
               presenting: model.alert) { alert in
            Button("OK", role: .cancel) {}
            if alert.reportable != nil {
                Button("Fehlerbericht …") { model.offerErrorReport(for: alert) }
            }
        } message: { alert in
            Text(alert.message)
        }
    }

    private var reduceMotion: Bool { systemReduceMotion || model.settings.reduceMotion }

    private var displayedNode: BubbleNode {
        displayedNodeID.flatMap { model.graph[$0] } ?? model.currentNode
    }

    private var themeContext: ThemeContext {
        ThemeContext(accent: Theme.accentColor(model.settings.accent),
                     accentIsMonochrome: model.settings.accent == .monochrome,
                     contrast: model.settings.contrast,
                     glowIntensity: model.settings.glowIntensity,
                     reduceMotion: reduceMotion,
                     idleMotion: model.settings.canvasIdleMotion)
    }

    /// Design-Entscheidung 3: Hinein = die alte Ebene vergrößert sich um die angeklickte Bubble und
    /// blendet aus, die neue wächst sanft heran. Heraus = umgekehrt, zurück auf die Ursprungs-Bubble.
    private var zoomTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let anchor = UnitPoint(x: transition.anchor.x, y: transition.anchor.y)
        if transition.zoomingIn {
            return .asymmetric(
                insertion: .modifier(active: ZoomEffect(scale: 0.86, anchor: anchor, blur: 4),
                                     identity: ZoomEffect(scale: 1, anchor: anchor, blur: 0)),
                removal: .modifier(active: ZoomEffect(scale: 2.6, anchor: anchor, blur: 8),
                                   identity: ZoomEffect(scale: 1, anchor: anchor, blur: 0)))
        } else {
            return .asymmetric(
                insertion: .modifier(active: ZoomEffect(scale: 2.2, anchor: anchor, blur: 6),
                                     identity: ZoomEffect(scale: 1, anchor: anchor, blur: 0)),
                removal: .modifier(active: ZoomEffect(scale: 0.5, anchor: anchor, blur: 4),
                                   identity: ZoomEffect(scale: 1, anchor: anchor, blur: 0)))
        }
    }

    @ViewBuilder
    private func content(for node: BubbleNode) -> some View {
        switch node.kind {
        case .root:
            StartCanvasView()
        case .timer:
            TimerOptionsView()
        case .settings:
            // Tab-Leiste bleibt stehen, der Inhalt jedes Tabs scrollt selbst.
            SettingsView()
                .frame(maxWidth: 660)
                .padding(.top, 80)
                .padding(.bottom, Theme.Spacing.m)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .flashcards:
            FlashcardsView()
        case .module:
            ModuleView(node: node)
        case .file:
            DocumentPreviewView(node: node)
        case .documents, .folder, .semester:
            BubbleGridView(node: node)
        }
    }
}

/// Skalierung + Ausblenden + leichte Unschärfe um einen Ankerpunkt.
private struct ZoomEffect: ViewModifier {
    var scale: CGFloat
    var anchor: UnitPoint
    var blur: CGFloat

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale, anchor: anchor)
            .blur(radius: blur)
            .opacity(scale == 1 ? 1 : 0)
    }
}

/// Design-Entscheidung 7: Beim Ende einer Lern- oder Pausenzeit hellt das ganze Fenster kurz und
/// weich auf (einmal ein- und ausatmen), nicht penetrant. Ergänzt das Aufleuchten der Timer-Pill.
private struct WindowSignalGlow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.themeContext) private var theme
    @State private var level: Double = 0

    var body: some View {
        ZStack {
            Color.white.opacity(level * (colorScheme == .dark ? 0.16 : 0.55))
            // Weicher Rand-Schein, damit das Aufhellen eher „Licht“ als „Fläche“ wirkt.
            RadialGradient(colors: [.clear, .white.opacity(level * (colorScheme == .dark ? 0.12 : 0.35))],
                           center: .center, startRadius: 120, endRadius: 900)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: model.timer.lastSignal) { _, signal in
            guard let signal, signal.showsVisual else { return }
            Task { @MainActor in
                withAnimation(.easeOut(duration: theme.reduceMotion ? 0.2 : 0.55)) { level = 1 }
                try? await Task.sleep(for: .milliseconds(theme.reduceMotion ? 400 : 750))
                withAnimation(.easeInOut(duration: theme.reduceMotion ? 0.4 : 1.4)) { level = 0 }
            }
        }
    }
}

/// Ruhiger, heller Hintergrund mit sehr weichem Verlauf.
struct CalmBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let light = colorScheme == .light
        ZStack {
            LinearGradient(
                colors: light
                    ? [Color(white: 0.99), Color(white: 0.955)]
                    : [Color(white: 0.10), Color(white: 0.05)],
                startPoint: .top, endPoint: .bottom)
            // Ein Hauch Licht von oben – „himmlisch“, ohne Farbe.
            RadialGradient(colors: [Color.white.opacity(light ? 0.9 : 0.05), .clear],
                           center: UnitPoint(x: 0.5, y: -0.1), startRadius: 0, endRadius: 700)
        }
        .ignoresSafeArea()
    }
}
