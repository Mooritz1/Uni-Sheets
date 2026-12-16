import Foundation

extension AppModel {
    /// Öffnet die Einstellungen in der App auf einem bestimmten Tab (z. B. „ai“ für „Lokale KI“).
    func openSettings(tab: String) {
        settings.settingsTab = tab
        if let node = graph.systemNode(.settings) { open(node.id) }
    }
}
