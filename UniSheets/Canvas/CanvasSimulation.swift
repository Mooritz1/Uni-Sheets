import AppKit
import CoreGraphics
import Foundation
import QuartzCore
import Observation

/// Treibt `BubblePhysics` auf dem Main Actor an: bildschirmsynchron (CADisplayLink) solange sich etwas bewegt,
/// angehalten, sobald alles ruht. Das leichte Schweben ist davon getrennt (`IdleFloat`, rein zeitabhängig).
@MainActor
@Observable
final class CanvasSimulation {
    private(set) var physics = BubblePhysics<CanvasKey>()
    /// Leichtes Schweben (rein zeitabhängig, wird von der Ansicht pro Bildschirmbild berechnet).
    private(set) var idleEnabled = true

    @ObservationIgnored private var clock: DisplayClock?
    @ObservationIgnored private var lastTimestamp: CFTimeInterval = 0

    /// Weiche, langsame Federn; bei „Animationen reduzieren“ kritisch gedämpft und schnell.
    func setMotion(reduced: Bool, idle: Bool) {
        var parameters = SpringParameters()
        if reduced {
            parameters.stiffness = 140
            parameters.damping = 2 * 140.0.squareRoot()
            parameters.edgeStiffness = 400
            parameters.edgeDamping = 40
        }
        physics.parameters = parameters
        idleEnabled = idle && !reduced
        wake()
    }

    func configure(_ targets: [BubblePhysics<CanvasKey>.Target],
                   edges: [CanvasScene.Edge],
                   bounds: CGRect,
                   spawn: (CanvasKey) -> CGPoint) {
        physics.bounds = bounds
        physics.configure(targets,
                          edges: edges.map { BubblePhysics<CanvasKey>.Edge(from: $0.from, to: $0.to) },
                          spawn: spawn)
        wake()
    }

    func position(of key: CanvasKey) -> CGPoint? { physics.position(of: key) }

    func isDragged(_ key: CanvasKey) -> Bool { physics.body(key)?.isDragged ?? false }

    func beginDrag(_ key: CanvasKey) { physics.beginDrag(key); wake() }
    func drag(_ key: CanvasKey, to point: CGPoint) { physics.drag(key, to: point); wake() }
    /// Legt die Bubble ab; gibt Ruhelage und ggf. Versatz zur Eltern-Bubble zum Speichern zurück.
    func endDrag(_ key: CanvasKey) -> (anchor: CGPoint, offset: CGVector?)? {
        defer { wake() }
        return physics.endDrag(key)
    }

    /// Startet den bildschirmsynchronen Takt, falls die Simulation ruht.
    func wake() {
        guard clock == nil else { return }
        lastTimestamp = 0
        let newClock = DisplayClock { [weak self] timestamp in self?.tick(timestamp) }
        clock = newClock
        newClock.start()
    }

    func stop() {
        clock?.stop()
        clock = nil
    }

    private func tick(_ timestamp: CFTimeInterval) {
        let dt = lastTimestamp == 0 ? 1.0 / 60.0 : timestamp - lastTimestamp
        lastTimestamp = timestamp
        physics.step(CGFloat(dt))
        if physics.isAtRest { stop() }
    }
}

/// Bildschirmsynchroner Takt (CADisplayLink, folgt der Bildwiederholrate inkl. ProMotion).
/// Rückfall ohne Bildschirm: Timer mit 60 Hz.
@MainActor
final class DisplayClock: NSObject {
    private var link: CADisplayLink?
    private var timer: Timer?
    private let handler: (CFTimeInterval) -> Void

    init(handler: @escaping (CFTimeInterval) -> Void) {
        self.handler = handler
        super.init()
    }

    func start() {
        if let screen = NSScreen.main {
            let newLink = screen.displayLink(target: self, selector: #selector(fire(_:)))
            newLink.add(to: .main, forMode: .common)
            link = newLink
        } else {
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.handler(CACurrentMediaTime()) }
            }
        }
    }

    func stop() {
        link?.invalidate()
        link = nil
        timer?.invalidate()
        timer = nil
    }

    @objc private func fire(_ sender: CADisplayLink) {
        handler(sender.timestamp)
    }
}

/// Sanftes Schweben als reine Funktion der Zeit: zwei langsame, verschieden schnelle Sinuswellen je Bubble.
/// Kein Zustand, keine Physik-Feder → gleichmäßig bei jeder Bildrate.
enum IdleFloat {
    static func offset(phase: Double, time: Double) -> CGVector {
        CGVector(dx: sin(time * 0.52 + phase) * 3.4 + sin(time * 0.21 + phase * 2.3) * 1.6,
                 dy: cos(time * 0.43 + phase * 1.7) * 3.0 + cos(time * 0.27 + phase * 0.6) * 1.4)
    }

    /// Stabile Phase je Schlüssel (innerhalb eines Programmlaufs).
    static func phase<Key: Hashable>(for key: Key) -> Double {
        Double(abs(key.hashValue % 6283)) / 1000.0
    }
}
