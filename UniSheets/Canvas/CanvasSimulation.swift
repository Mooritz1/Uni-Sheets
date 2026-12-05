import CoreGraphics
import Foundation
import Observation

/// Treibt `BubblePhysics` auf dem Main Actor an (≈60 Hz in Bewegung, ≈30 Hz beim leichten Schweben,
/// angehalten, wenn alles ruht und das Schweben aus ist).
@MainActor
@Observable
final class CanvasSimulation {
    private(set) var physics = BubblePhysics<CanvasKey>()

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var time: Double = 0
    @ObservationIgnored private var idleEnabled = true
    @ObservationIgnored private var phases: [CanvasKey: Double] = [:]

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
        if !idleEnabled { physics.idleOffset = [:] }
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

    /// Startet die Simulationsschleife, falls sie ruht.
    func wake() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            await self?.run()
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    private func run() async {
        let clock = ContinuousClock()
        var last = clock.now
        while !Task.isCancelled {
            let now = clock.now
            let elapsed = last.duration(to: now)
            last = now
            let dt = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
            time += dt
            if idleEnabled { updateIdleOffsets() }
            physics.step(CGFloat(dt))
            let resting = physics.isAtRest
            if resting && !idleEnabled { break }
            try? await Task.sleep(for: .milliseconds(resting ? 33 : 16))
        }
        // Eine per `stop()` abgebrochene Schleife darf eine neu gestartete nicht austragen.
        if !Task.isCancelled { loop = nil }
    }

    /// Ganz leichtes Schweben (±2–3 pt, Perioden 12–18 s), je Bubble phasenversetzt.
    private func updateIdleOffsets() {
        var offsets: [CanvasKey: CGVector] = [:]
        for key in physics.order {
            let phase: Double
            if let known = phases[key] {
                phase = known
            } else {
                phase = Double.random(in: 0..<(2 * .pi))
                phases[key] = phase
            }
            offsets[key] = CGVector(dx: sin(time * 0.42 + phase) * 2.6,
                                    dy: cos(time * 0.35 + phase * 1.7) * 2.2)
        }
        physics.idleOffset = offsets
    }
}
