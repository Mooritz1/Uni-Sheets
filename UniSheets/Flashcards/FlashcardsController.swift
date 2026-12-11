import Foundation
import Observation
import OSLog
import UserNotifications

/// Hält den Lernkarten-Speicher (`flashcards.json`), sichert gebündelt und verschickt Erinnerungen.
@MainActor
@Observable
final class FlashcardsController {
    private(set) var store = FlashStore()
    private(set) var isLoaded = false
    /// Uhr (für Tests austauschbar).
    @ObservationIgnored var now: () -> Date = { Date() }

    @ObservationIgnored private let paths: AppSupportPaths
    @ObservationIgnored private let files: JSONFileStore
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var reminderTask: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "de.unisheets.app", category: "Flashcards")

    init(paths: AppSupportPaths, files: JSONFileStore) {
        self.paths = paths
        self.files = files
    }

    func load() async {
        if let loaded = await files.load(FlashStore.self, from: paths.flashcardsFile) { store = loaded }
        isLoaded = true
        startReminders()
    }

    var nowMs: Int { Flash.nowMs(now()) }
    var tzMin: Int { Flash.tzMinutes(now()) }

    /// Einzige Schreibstelle: ändert den Speicher und sichert gebündelt (500 ms).
    func update(_ change: (inout FlashStore) -> Void) {
        var copy = store
        change(&copy)
        guard copy != store else { return }
        store = copy
        scheduleSave()
    }

    func flush() async {
        saveTask?.cancel()
        saveTask = nil
        reminderTask?.cancel()
        guard isLoaded else { return }
        try? await files.save(store, to: paths.flashcardsFile)
    }

    /// Für die Übertragungsdatei: Stapel und Karten komplett, vom Protokoll nur die letzten 5000 Einträge, ohne Erinnerungsstand.
    func transferable() -> FlashStore? {
        guard !store.decks.isEmpty else { return nil }
        var copy = store
        copy.notified = [:]
        if copy.log.count > 5000 { copy.log = Array(copy.log.suffix(5000)) }
        return copy
    }

    /// Übernimmt importierte Lernkarten (ersetzt den lokalen Bestand) und sichert sofort.
    func replace(_ imported: FlashStore) {
        var copy = imported
        copy.notified = [:]
        store = copy
        scheduleSave()
    }

    /// Alles verwerfen (App zurücksetzen).
    func reset() {
        saveTask?.cancel()
        reminderTask?.cancel()
        store = FlashStore()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let snapshot = store
        let url = paths.flashcardsFile
        let files = self.files
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            do { try await files.save(snapshot, to: url) } catch {
                self?.logger.error("Lernkarten nicht gespeichert: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: Erinnerungen

    private func startReminders() {
        reminderTask?.cancel()
        reminderTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            while !Task.isCancelled {
                await self?.checkReminders()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// Fragt einmalig die Mitteilungs-Erlaubnis ab (z. B. beim Einschalten einer Erinnerung).
    func requestNotificationPermission() {
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }

    func checkReminders() async {
        guard isLoaded else { return }
        let due = FlashReminders.pending(store, now: nowMs, tzMin: tzMin)
        guard !due.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        for r in due {
            let content = UNMutableNotificationContent()
            content.title = "Lernkarten: \(r.title)"
            content.body = "\(r.due) \(r.due == 1 ? "Karte ist" : "Karten sind") zur Wiederholung fällig."
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: "flashcards-\(r.deckID)", content: content, trigger: nil))
        }
        update { FlashReminders.markNotified(&$0, deckIDs: due.map(\.deckID), now: nowMs, tzMin: tzMin) }
    }
}
