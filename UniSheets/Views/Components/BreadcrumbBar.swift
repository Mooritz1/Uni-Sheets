import SwiftUI

/// Breadcrumbs im Liquid-Glass-Stil: „Uni-Sheets › Inhalt › 5. Semester › Modul A“.
struct BreadcrumbBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.themeContext) private var theme

    var body: some View {
        let path = model.breadcrumb
        HStack(spacing: Theme.Spacing.xs) {
            if model.canGoBack {
                Button { model.goBack() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .help("Zurück (⌘[)")
                Divider().frame(height: 12)
            }
            ForEach(Array(path.enumerated()), id: \.element.id) { index, node in
                if index > 0 {
                    Text("›").foregroundStyle(.secondary)
                }
                let isLast = index == path.count - 1
                Button { model.open(node.id) } label: {
                    Text(node.title)
                        .fontWeight(isLast ? .semibold : .regular)
                        .foregroundStyle(isLast ? .primary : .secondary)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .disabled(isLast)
            }
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.xs)
        .glassCapsule()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Navigationspfad")
    }
}
