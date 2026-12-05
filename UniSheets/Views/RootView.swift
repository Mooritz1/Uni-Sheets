import SwiftUI

/// Wurzel-View: Hintergrund, Breadcrumbs und die Ansicht der aktuellen Ebene.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var editor = BubbleEditCoordinator()

    var body: some View {
        ZStack(alignment: .topLeading) {
            CalmBackground()
            content
                .id(model.currentNodeID)
                .transition(.opacity.combined(with: .scale(scale: 0.985)))
            BreadcrumbBar()
                .padding(.leading, Theme.Spacing.l)
                .padding(.top, Theme.Spacing.m)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: model.currentNodeID)
        .modifier(BubbleEditingDialogs())
        .environment(editor)
        .environment(\.themeContext, themeContext)
        .tint(Theme.accentColor(model.settings.accent))
        .preferredColorScheme(Theme.colorScheme(model.settings.appearance))
        .frame(minWidth: 980, minHeight: 640)
        .alert(model.alert?.title ?? "",
               isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } }),
               presenting: model.alert) { _ in
            Button("OK", role: .cancel) {}
        } message: { alert in
            Text(alert.message)
        }
    }

    private var reduceMotion: Bool { systemReduceMotion || model.settings.reduceMotion }

    private var themeContext: ThemeContext {
        ThemeContext(accent: Theme.accentColor(model.settings.accent),
                     contrast: model.settings.contrast,
                     glowIntensity: model.settings.glowIntensity,
                     reduceMotion: reduceMotion)
    }

    @ViewBuilder
    private var content: some View {
        let node = model.currentNode
        switch node.kind {
        case .root:
            StartCanvasView()
        case .timer:
            TimerOptionsView()
        case .settings:
            SettingsView()
                .frame(maxWidth: 620)
                .padding(.top, 80)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        case .module:
            ModuleView(node: node)
        case .file:
            DocumentPreviewView(node: node)
        case .documents, .folder, .semester:
            BubbleGridView(node: node)
        }
    }
}

/// Ruhiger, heller Hintergrund mit sehr weichem Verlauf.
struct CalmBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let light = colorScheme == .light
        LinearGradient(
            colors: light
                ? [Color(white: 0.985), Color(white: 0.955)]
                : [Color(white: 0.09), Color(white: 0.05)],
            startPoint: .top, endPoint: .bottom)
        .ignoresSafeArea()
    }
}
