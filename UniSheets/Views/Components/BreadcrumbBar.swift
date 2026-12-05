import SwiftUI

/// Breadcrumbs im Liquid-Glass-Stil oben links: „Uni-Sheets › Köln Studium › Inhalt › 5. Semester“.
/// Klick auf einen Vorfahren zoomt zurück heraus (die Richtung erkennt `AppModel` selbst).
struct BreadcrumbBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme

    var body: some View {
        let path = model.breadcrumb
        HStack(spacing: 2) {
            if model.canGoBack {
                CrumbButton(isCurrent: false, help: "Zurück (⌘[)") { model.goBack() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 10.5, weight: .semibold))
                }
                Rectangle()
                    .fill(.primary.opacity(theme.hairline))
                    .frame(width: 0.75, height: 14)
                    .padding(.horizontal, 4)
            }
            ForEach(Array(path.enumerated()), id: \.element.id) { index, node in
                if index > 0 {
                    Image(systemName: "chevron.compact.right")
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(.tertiary)
                        .transition(.opacity)
                }
                let isLast = index == path.count - 1
                CrumbButton(isCurrent: isLast, help: isLast ? nil : "Zu „\(node.title)“") {
                    model.open(node.id)
                } label: {
                    HStack(spacing: 5) {
                        if node.kind == .root {
                            Image(systemName: "book").font(.system(size: 11, weight: .regular))
                        }
                        Text(node.title)
                            .fontWeight(isLast ? .semibold : .regular)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 180, alignment: .leading)
                            .fixedSize(horizontal: !isLast, vertical: false)
                    }
                    .foregroundStyle(isLast ? .primary : .secondary)
                }
                .transition(.opacity.combined(with: .move(edge: .leading)))
            }
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .glassCapsule()
        .softHalo(Theme.Halo.bubble)
        .animation(theme.reduceMotion ? nil : Theme.Motion.hover, value: path.map(\.id))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Navigationspfad")
    }
}

/// Ein Breadcrumb-Element mit sanfter Hover-Fläche.
private struct CrumbButton<Label: View>: View {
    var isCurrent: Bool
    var help: String?
    var action: () -> Void
    @ViewBuilder var label: Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(.primary.opacity(hovering && !isCurrent ? 0.06 : 0)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isCurrent)
        .onHover { hovering = $0 }
        .help(help ?? "")
    }
}
