import AppKit
import UniformTypeIdentifiers

/// Öffnet den nativen Finder-Dialog zur Auswahl eines Ordners oder einer Datei.
@MainActor
enum FinderPicker {
    enum Mode { case folder, file, any }

    static func pick(_ mode: Mode, message: String) async -> URL? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.prompt = "Verknüpfen"
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.canChooseDirectories = mode != .file
        panel.canChooseFiles = mode != .folder
        if mode != .folder {
            panel.allowedContentTypes = [.pdf, .image, .presentation, .item]
        }
        let response = await withCheckedContinuation { continuation in
            panel.begin { continuation.resume(returning: $0) }
        }
        return response == .OK ? panel.url : nil
    }
}
