import AppKit
import IOKit.ps
import Observation
import SwiftUI

/// Stromquelle und Akkustand.
struct PowerState: Equatable, Sendable {
    /// Hängt der Mac am Netzteil? nil = nicht lesbar.
    var onAC: Bool?
    /// Akkustand 0…100, nil = nicht lesbar (oder kein Akku).
    var percent: Int?
    /// Lädt der Akku gerade (oder ist er voll)?
    var charging = false

    /// Liest den aktuellen Stand aus IOKit.
    static func current() -> PowerState {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return PowerState(onAC: nil, percent: nil) }
        let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        var state = PowerState(onAC: type.map { $0 == kIOPSACPowerValue }, percent: nil)
        guard let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() else { return state }
        let sources = (list as [AnyObject]).compactMap { IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] }
        // MacBook: eingebauter Akku. Sonst die erste andere Quelle (USV am Desktop-Mac).
        guard let battery = sources.first(where: { $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType }) ?? sources.first else { return state }
        if let now = battery[kIOPSCurrentCapacityKey] as? Int, let full = battery[kIOPSMaxCapacityKey] as? Int, full > 0 {
            state.percent = min(100, max(0, now * 100 / full))
        }
        state.charging = battery[kIOPSIsChargingKey] as? Bool == true || battery[kIOPSIsChargedKey] as? Bool == true
        return state
    }
}

/// Regeln des Stromschutzes (Spiegel: `windows/src/core/localai/power.ts`).
/// Die KI-Auswertung läuft nur, solange Uni-Sheets offen ist **und** der Mac am Netzteil hängt. Der Nutzer darf das nach
/// einer Warnung für genau einen Lauf übergehen; ohne Netzteil ist bei `lowBatteryPercent` trotzdem Schluss.
/// Im Zweifel (Stromquelle oder Akkustand nicht lesbar) wird nicht ausgewertet.
enum AIPower {
    static let lowBatteryPercent = 20

    /// Warum die KI gerade nicht laufen darf.
    enum Block: Equatable, Sendable { case appClosed, battery, lowBattery, unknownLevel }
    /// Wofür ein Override gilt: immer nur für einen Lauf dieser Art.
    enum Scope: Hashable, Sendable { case analysis, benchmark, cards }

    static func block(_ power: PowerState, appOpen: Bool, override: Bool) -> Block? {
        guard appOpen else { return .appClosed }
        let low = power.percent.map { $0 <= lowBatteryPercent } ?? false
        // Am Netzteil, aber der fast leere Akku lädt nicht: Das Netzteil ist zu schwach für die Last.
        if power.onAC == true { return low && !power.charging ? .lowBattery : nil }
        if low { return .lowBattery }
        guard override else { return .battery }
        return power.percent == nil ? .unknownLevel : nil
    }

    static func canOverride(_ power: PowerState, appOpen: Bool) -> Bool {
        power.onAC != true && block(power, appOpen: appOpen, override: true) == nil
    }

    /// Grund für Anzeige und Protokoll.
    static func reason(_ block: Block, percent: Int?) -> String {
        let level = percent.map { " (\($0) %)" } ?? ""
        return switch block {
        case .appClosed: "Das Fenster von Uni-Sheets ist geschlossen."
        case .battery: "Der Mac läuft auf Akku\(level)."
        case .lowBattery: "Der Akku ist fast leer\(level) und lädt nicht."
        case .unknownLevel: "Der Akkustand lässt sich nicht lesen."
        }
    }

    /// Hinweis in den Einstellungen, solange die Auswertung wartet.
    static func pausedText(_ block: Block, percent: Int?) -> String {
        "Pausiert: \(reason(block, percent: percent)) Am Netzteil geht es von selbst weiter."
    }

    static let overrideTitle = "Lokale KI auf Akku laufen lassen?"
    static let overrideButton = "Trotzdem auf Akku starten"
    static func overrideWarning(percent: Int?) -> String {
        "Der Mac hängt nicht am Netzteil\(percent.map { " (Akku \($0) %)" } ?? ""). Die lokale KI lastet ihn voll aus und kann den Akku in kurzer Zeit leeren. "
            + "Das gilt nur für diesen einen Lauf. Bei \(lowBatteryPercent) % stoppt Uni-Sheets automatisch; was bis dahin ausgewertet ist, bleibt erhalten."
    }
}

/// Überwacht Netzteil, Akkustand und offene Fenster und bricht KI-Läufe ab, die nicht mehr laufen dürfen.
/// macOS meldet Änderungen sofort; `AIScheduler` prüft zusätzlich alle 30 Sekunden.
@MainActor
@Observable
final class AIPowerGuard {
    private(set) var state = PowerState(onAC: nil, percent: nil)
    private(set) var windowOpen = false
    /// Nur im Arbeitsspeicher und nur für einen Lauf: Der Nutzer hat der Akku-Warnung zugestimmt.
    private(set) var override: AIPower.Scope?

    /// Quelle des Stromstands, in Tests ersetzbar.
    @ObservationIgnored var read: @MainActor () -> PowerState = PowerState.current
    /// Nach jeder Prüfung (mehrfacher Aufruf ohne Änderung ist erlaubt).
    @ObservationIgnored var onChange: (@MainActor () -> Void)?
    @ObservationIgnored private var windows: Set<ObjectIdentifier> = []
    @ObservationIgnored private var jobs: [AIPower.Scope: Task<Void, Never>] = [:]
    @ObservationIgnored private var observing = false

    /// Sperre für einen Lauf dieser Art (mit Override), ohne `scope` für alles, was von selbst startet.
    func block(for scope: AIPower.Scope? = nil) -> AIPower.Block? {
        AIPower.block(state, appOpen: windowOpen, override: scope != nil && scope == override)
    }

    var canOverride: Bool { AIPower.canOverride(state, appOpen: windowOpen) }

    /// Ab jetzt auf Änderungen der Stromquelle hören.
    func start() {
        if !observing {
            observing = true
            // Der C-Rückruf lebt so lange wie die App; er hält den Wächter nur schwach.
            let box = Unmanaged.passRetained(WeakPowerGuard(self)).toOpaque()
            let source = IOPSNotificationCreateRunLoopSource({ context in
                guard let context else { return }
                let box = Unmanaged<WeakPowerGuard>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated { box.value?.refresh() }
            }, box)?.takeRetainedValue()
            if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        }
        refresh()
    }

    func refresh() {
        let next = read()
        if next != state { state = next }
        settle()
    }

    func windowOpened(_ id: ObjectIdentifier) {
        windows.insert(id)
        updateWindows()
    }

    func windowClosed(_ id: ObjectIdentifier) {
        windows.remove(id)
        updateWindows()
    }

    private func updateWindows() {
        guard windowOpen == windows.isEmpty else { return }
        windowOpen = !windows.isEmpty
        refresh()
    }

    /// Nach bestätigter Warnung: genau einen Lauf dieser Art auf Akku erlauben.
    func allowOnBattery(_ scope: AIPower.Scope) {
        state = read()
        if canOverride { override = scope }
        settle()
    }

    /// Lauf auf Knopfdruck: am Netzteil sofort (`start(false)`), auf Akku erst nach der Warnung. Das Ergebnis gehört in
    /// `BatteryRunDialog`; nil = schon gestartet oder gesperrt.
    func request(_ start: @escaping @MainActor (_ onBattery: Bool) -> Void) -> BatteryRun? {
        refresh()
        if block() == nil {
            start(false)
            return nil
        }
        return canOverride ? BatteryRun { start(true) } : nil
    }

    /// Gesperrt und auch nicht übergehbar (Akku fast leer oder Akkustand unbekannt).
    var isLocked: Bool { block() != nil && !canOverride }

    /// Der Lauf ist zu Ende: Der Override gilt nicht für den nächsten.
    func end(_ scope: AIPower.Scope) {
        guard override == scope else { return }
        override = nil
        settle()
    }

    /// Bricht `task` ab, sobald diese Art Lauf nicht mehr erlaubt ist.
    func track(_ task: Task<Void, Never>?, for scope: AIPower.Scope) {
        jobs[scope] = task
        if block(for: scope) != nil { task?.cancel() }
    }

    private func settle() {
        // Ein Override endet, sobald er nicht mehr nötig (Netzteil) oder nicht mehr erlaubt ist (Akku leer, Fenster zu).
        if let scope = override, block() == nil || block(for: scope) != nil { override = nil }
        for (scope, job) in jobs where block(for: scope) != nil { job.cancel() }
        onChange?()
    }
}

private final class WeakPowerGuard: @unchecked Sendable {
    @MainActor weak var value: AIPowerGuard?
    @MainActor init(_ value: AIPowerGuard) { self.value = value }
}

/// Meldet dem Wächter, ob das Fenster dieser Ansicht offen ist (im Dock abgelegt oder ausgeblendet zählt als offen).
struct WindowPresence: NSViewRepresentable {
    let power: AIPowerGuard

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.power = power
        return view
    }

    func updateNSView(_ view: TrackingView, context: Context) {}

    final class TrackingView: NSView {
        var power: AIPowerGuard?

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            guard let window, window !== newWindow else { return }
            NotificationCenter.default.removeObserver(self)
            power?.windowClosed(ObjectIdentifier(window))
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(closed(_:)), name: NSWindow.willCloseNotification, object: window)
            // Ein geschlossenes Fenster kann macOS wieder hervorholen, ohne die Ansicht neu anzulegen.
            NotificationCenter.default.addObserver(self, selector: #selector(shown(_:)), name: NSWindow.didBecomeKeyNotification, object: window)
            power?.windowOpened(ObjectIdentifier(window))
        }

        @objc private func closed(_ note: Notification) {
            if let window { power?.windowClosed(ObjectIdentifier(window)) }
        }

        @objc private func shown(_ note: Notification) {
            if let window { power?.windowOpened(ObjectIdentifier(window)) }
        }
    }
}

/// Warnung vor einem Lauf auf Akku. `pending` startet den Lauf nach der Bestätigung.
struct BatteryRunDialog: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var pending: BatteryRun?

    func body(content: Content) -> some View {
        content.confirmationDialog(AIPower.overrideTitle, isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                                   titleVisibility: .visible, presenting: pending) { run in
            Button(AIPower.overrideButton, role: .destructive) { run.start() }
            Button("Abbrechen", role: .cancel) {}
        } message: { _ in
            Text(AIPower.overrideWarning(percent: model.aiPower.state.percent))
        }
    }
}

/// Ein Lauf, der auf die Bestätigung der Akku-Warnung wartet.
struct BatteryRun {
    let start: @MainActor () -> Void
}
