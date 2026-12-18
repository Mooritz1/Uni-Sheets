import SwiftUI

/// Werkzeugleiste über der PDF: Seiten blättern, Zoom, Textmarker/Stift/Radierer/Kommentar, Farben,
/// Lesezeichen, Mitschrift, Rückgängig.
struct ViewerToolbar: View {
    @Binding var tool: ViewerTool
    @Binding var color: MarkColor
    @Binding var zoom: Double
    @Binding var fit: ViewerFit
    let page: Int
    let pageCount: Int
    let bookmarked: Bool
    let canUndo: Bool
    var onGoto: (Int) -> Void
    var onBookmark: () -> Void
    var onHandnote: () -> Void
    var onUndo: () -> Void

    @Environment(\.themeContext) private var theme

    private var showsColors: Bool { tool == .highlight || tool == .pen }
    private var palette: [MarkColor] { tool == .pen ? MarkColor.penColors : MarkColor.highlightColors }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.s) {
                group {
                    iconButton("chevron.left", help: "Vorherige Seite (←)", disabled: page <= 0) { onGoto(page - 1) }
                    Text(pageCount > 0 ? "\(page + 1) / \(pageCount)" : "–")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 48)
                    iconButton("chevron.right", help: "Nächste Seite (→)", disabled: page >= pageCount - 1) { onGoto(page + 1) }
                }
                group {
                    ForEach(ViewerFit.allCases, id: \.self) { mode in
                        fitButton(mode)
                    }
                }
                group {
                    iconButton("minus", help: "Verkleinern (⌘−)") { zoom = ViewerZoom.clamp(zoom / 1.15) }
                        .keyboardShortcut("-", modifiers: [.command])
                    Button { zoom = 1 } label: {
                        Text("\(Int((zoom * 100).rounded())) %")
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 46)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("0", modifiers: [.command])
                    .help(fit == .page ? "Ganze Seite einpassen (⌘0)" : "Auf Seitenbreite (⌘0)")
                    iconButton("plus", help: "Vergrößern (⌘+)") { zoom = ViewerZoom.clamp(zoom * 1.15) }
                        .keyboardShortcut("+", modifiers: [.command])
                    // ⌘= ist auf vielen Tastaturen dieselbe Taste wie ⌘+
                    Button("") { zoom = ViewerZoom.clamp(zoom * 1.15) }
                        .keyboardShortcut("=", modifiers: [.command])
                        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
                }
                group {
                    ForEach(ViewerTool.allCases, id: \.self) { item in
                        toolButton(item)
                    }
                }
                if showsColors {
                    group {
                        ForEach(palette, id: \.self) { swatch in
                            Button { color = swatch } label: {
                                Circle()
                                    .fill(Color(nsColor: swatch.nsColor))
                                    .frame(width: 15, height: 15)
                                    .overlay(Circle().stroke(.primary.opacity(color == swatch ? 0.85 : 0.15), lineWidth: color == swatch ? 2 : 0.75))
                                    .padding(4)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help(swatch.label)
                            .accessibilityLabel(swatch.label)
                        }
                    }
                    .transition(.opacity)
                }
                Spacer(minLength: Theme.Spacing.s)
                group {
                    toggleButton("bookmark", filledImage: "bookmark.fill", on: bookmarked, title: "Lesezeichen",
                                 help: "Lesezeichen auf dieser Seite setzen/entfernen", action: onBookmark)
                    toggleButton("paperclip", filledImage: "paperclip", on: false, title: "Mitschrift",
                                 help: "Handschriftliche Mitschrift (Foto, Scan, PDF) mit dieser Seite verknüpfen – oder Datei auf eine Seite ziehen",
                                 action: onHandnote)
                    iconButton("arrow.uturn.backward", help: "Rückgängig (⌘Z)", disabled: !canUndo, action: onUndo)
                }
            }
            .padding(.horizontal, Theme.Spacing.s)
            .padding(.vertical, 6)
        }
        .animation(theme.reduceMotion ? nil : Theme.Motion.hover, value: showsColors)
    }

    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 2) { content() }
            .padding(.horizontal, 3)
            .padding(.vertical, 2)
            .glassCapsule()
    }

    private func iconButton(_ systemImage: String, help: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(disabled ? .quaternary : .secondary)
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
        .accessibilityLabel(help)
    }

    private func toolButton(_ item: ViewerTool) -> some View {
        let isOn = tool == item
        return Button {
            tool = isOn && item != .select ? .select : item
            if tool == .pen, !MarkColor.penColors.contains(color) { color = .black }
            if tool == .highlight, !MarkColor.highlightColors.contains(color) { color = .yellow }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: item.systemImage).font(.system(size: 11.5))
                Text(item.label).font(.system(size: 11.5, weight: isOn ? .semibold : .regular))
            }
            .foregroundStyle(isOn ? .primary : .secondary)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(Capsule().fill(.primary.opacity(isOn ? 0.09 : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("\(item.label): \(item.hint)")
        .accessibilityLabel(item.label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func fitButton(_ mode: ViewerFit) -> some View {
        let isOn = fit == mode
        return Button { fit = mode } label: {
            Text(mode.label)
                .font(.system(size: 11.5, weight: isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? .primary : .secondary)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(Capsule().fill(.primary.opacity(isOn ? 0.09 : 0)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("\(mode.label): \(mode.hint)")
        .accessibilityLabel(mode.label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func toggleButton(_ image: String, filledImage: String, on: Bool, title: String, help: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: on ? filledImage : image).font(.system(size: 11.5))
                Text(title).font(.system(size: 11.5, weight: on ? .semibold : .regular))
            }
            .foregroundStyle(on ? .primary : .secondary)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(Capsule().fill(.primary.opacity(on ? 0.09 : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
