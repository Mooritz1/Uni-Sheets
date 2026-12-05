import CoreGraphics
import Foundation

/// Parameter der Feder-Physik auf dem Start-Canvas (Design-Entscheidungen 2 und 6, aktualisiert nach
/// Moritz' Test: Bubbles bleiben dort, wo man sie ablegt; Unter-Bubbles folgen ihrer Eltern-Bubble federnd;
/// Bewegungen leicht, weich, gedämpft; sanfte Kollisionen).
struct SpringParameters: Sendable, Equatable {
    /// Rückstellkraft zum Anker (pro Masseneinheit). Klein = langsames Zurückfallen.
    var stiffness: CGFloat = 24
    /// Dämpfung. ζ = damping / (2·√stiffness) ≈ 0,73 → ein kaum sichtbares Nachschwingen.
    var damping: CGFloat = 7.2
    /// Federhärte der Kollision. Weich, damit Bubbles sich gegenseitig schieben statt abzuprallen.
    var collisionStiffness: CGFloat = 240
    /// Dämpfung entlang der Kollisionsnormalen (verhindert Zittern bei Kontakt).
    var collisionDamping: CGFloat = 14
    /// Mindestabstand zwischen zwei Pillen.
    var collisionPadding: CGFloat = 14
    /// Verbindungslinien: Kontrollpunkt folgt der Mitte mit eigener, schwächer gedämpfter Feder → Schwingung.
    var edgeStiffness: CGFloat = 60
    var edgeDamping: CGFloat = 4.2
    var maxSpeed: CGFloat = 2600
    /// Unterhalb dieser Geschwindigkeit (pt/s) gilt ein Körper als ruhend.
    var restSpeed: CGFloat = 2
    /// Größter einzelner Integrationsschritt (Stabilität).
    var maxSubstep: CGFloat = 1.0 / 120.0
}

/// Deterministische 2D-Feder-Physik für Glas-Pillen. Wertetyp ohne UI-Abhängigkeit → testbar.
///
/// - Jeder Körper hängt an einer Feder zu seinem Anker. Hat er eine Eltern-Bubble, ist der Anker
///   `Position der Eltern + offset` → Kinder werden beim Ziehen der Eltern federnd mitgezogen.
/// - Gezogene Körper folgen dem Mauszeiger exakt und schieben andere weg (unendliche Masse).
///   Beim Loslassen wird die Ablageposition zum neuen Anker (die Bubble bleibt liegen).
/// - Kollisionen: Pillen als Rechtecke mit Abstand `collisionPadding`; Auflösung entlang der Achse
///   mit der geringeren Überlappung über eine weiche Feder.
/// - Verbindungen: quadratische Kurven, deren Kontrollpunkt träge der Mitte folgt und dabei schwingt.
struct BubblePhysics<Key: Hashable & Sendable>: Sendable {
    struct Body: Sendable, Equatable {
        var position: CGPoint
        var velocity: CGVector = .zero
        var anchor: CGPoint
        /// Halbe Breite/Höhe der Pille.
        var halfSize: CGSize
        /// Eltern-Körper, relativ zu dem der Anker gilt (`nil` = absoluter Anker).
        var parent: Key?
        /// Versatz zur Eltern-Position (nur mit `parent`).
        var offset: CGVector = .zero
        var isDragged = false
    }

    /// Ziel einer `configure`-Runde.
    struct Target: Sendable {
        var key: Key
        /// Absoluter Anker (ohne Eltern) bzw. Anker zum Konfigurationszeitpunkt (mit Eltern).
        var anchor: CGPoint
        var halfSize: CGSize
        var parent: Key?
        var offset: CGVector = .zero
    }

    struct Edge: Hashable, Sendable {
        var from: Key
        var to: Key
    }

    struct EdgeState: Sendable, Equatable {
        var control: CGPoint
        var velocity: CGVector = .zero
    }

    var parameters: SpringParameters
    private(set) var bodies: [Key: Body] = [:]
    /// Feste Reihenfolge für deterministische Kollisionsauflösung.
    private(set) var order: [Key] = []
    private(set) var edges: [Edge: EdgeState] = [:]
    private(set) var edgeOrder: [Edge] = []
    /// Zusätzlicher Versatz pro Körper (z. B. leichtes Schweben im Ruhezustand), wird zum Anker addiert.
    var idleOffset: [Key: CGVector] = [:]
    /// Sichtbarer Bereich; gezogene Bubbles bleiben darin.
    var bounds: CGRect?
    private var dragTargets: [Key: CGPoint] = [:]

    init(parameters: SpringParameters = SpringParameters()) {
        self.parameters = parameters
    }

    // MARK: Aufbau

    /// Gleicht die Körper mit dem aktuellen Layout ab. Neue Körper starten an `spawn(key)`,
    /// bestehende behalten Position und Geschwindigkeit und federn zum neuen Anker.
    mutating func configure(
        _ targets: [Target],
        edges newEdges: [Edge],
        spawn: (Key) -> CGPoint
    ) {
        var next: [Key: Body] = [:]
        var nextOrder: [Key] = []
        let keys = Set(targets.map(\.key))
        for target in targets where next[target.key] == nil {
            let parent = target.parent.flatMap { keys.contains($0) && $0 != target.key ? $0 : nil }
            if var body = bodies[target.key] {
                // Während des Ziehens bestimmt der Mauszeiger die Position, nicht das Layout.
                if !body.isDragged {
                    body.anchor = target.anchor
                    body.parent = parent
                    body.offset = target.offset
                }
                body.halfSize = target.halfSize
                next[target.key] = body
            } else {
                next[target.key] = Body(position: spawn(target.key), anchor: target.anchor,
                                        halfSize: target.halfSize, parent: parent, offset: target.offset)
            }
            nextOrder.append(target.key)
        }
        bodies = next
        order = nextOrder
        dragTargets = dragTargets.filter { next[$0.key] != nil }
        idleOffset = idleOffset.filter { next[$0.key] != nil }

        var nextEdges: [Edge: EdgeState] = [:]
        var nextEdgeOrder: [Edge] = []
        for edge in newEdges where nextEdges[edge] == nil {
            guard let a = next[edge.from], let b = next[edge.to] else { continue }
            nextEdges[edge] = edges[edge] ?? EdgeState(control: Self.midpoint(a.position, b.position))
            nextEdgeOrder.append(edge)
        }
        edges = nextEdges
        edgeOrder = nextEdgeOrder
    }

    // MARK: Ziehen

    mutating func beginDrag(_ key: Key) {
        guard bodies[key] != nil else { return }
        bodies[key]?.isDragged = true
        bodies[key]?.velocity = .zero
        dragTargets[key] = bodies[key]?.position
    }

    /// Setzt das Ziel des gezogenen Körpers (Mittelpunkt), begrenzt auf `bounds`.
    mutating func drag(_ key: Key, to point: CGPoint) {
        guard let body = bodies[key], body.isDragged else { return }
        dragTargets[key] = clampToBounds(point, halfSize: body.halfSize)
    }

    /// Loslassen: Die Ablageposition wird zum neuen Anker – die Bubble bleibt dort liegen.
    /// - Returns: Die neue Ruhelage (absolut) und, bei Kindern, den Versatz zur Eltern-Bubble.
    @discardableResult
    mutating func endDrag(_ key: Key) -> (anchor: CGPoint, offset: CGVector?)? {
        guard var body = bodies[key], body.isDragged else { return nil }
        if let target = dragTargets[key] { body.position = target }
        body.isDragged = false
        body.velocity = .zero
        body.anchor = body.position
        var offset: CGVector?
        if let parent = body.parent, let parentBody = bodies[parent] {
            body.offset = body.position - parentBody.position
            offset = body.offset
        }
        bodies[key] = body
        dragTargets[key] = nil
        return (body.anchor, offset)
    }

    /// Aktueller Anker eines Körpers (bei Kindern relativ zur aktuellen Eltern-Position).
    func effectiveAnchor(of key: Key) -> CGPoint? {
        guard let body = bodies[key] else { return nil }
        if let parent = body.parent, let parentBody = bodies[parent] {
            return parentBody.position + body.offset
        }
        return body.anchor
    }

    private func clampToBounds(_ point: CGPoint, halfSize: CGSize) -> CGPoint {
        guard let bounds else { return point }
        let minX = bounds.minX + halfSize.width, maxX = max(minX, bounds.maxX - halfSize.width)
        let minY = bounds.minY + halfSize.height, maxY = max(minY, bounds.maxY - halfSize.height)
        return CGPoint(x: min(max(point.x, minX), maxX), y: min(max(point.y, minY), maxY))
    }

    var isDragging: Bool { !dragTargets.isEmpty }

    // MARK: Simulation

    /// Integriert die Simulation um `dt` Sekunden (in stabilen Teilschritten).
    mutating func step(_ dt: CGFloat) {
        var remaining = min(max(dt, 0), 1.0 / 15.0) // nach langen Pausen nicht „springen“
        while remaining > 0.000_001 {
            let h = min(remaining, parameters.maxSubstep)
            substep(h)
            remaining -= h
        }
    }

    private mutating func substep(_ h: CGFloat) {
        let p = parameters
        var acceleration: [Key: CGVector] = [:]

        // 1. Federn zum Anker + Dämpfung.
        for key in order {
            guard let body = bodies[key], !body.isDragged else { continue }
            let target = (effectiveAnchor(of: key) ?? body.anchor) + (idleOffset[key] ?? .zero)
            acceleration[key] = (target - body.position) * p.stiffness - body.velocity * p.damping
        }

        // 2. Sanfte Kollisionen.
        for i in order.indices {
            for j in order.indices where j > i {
                let ka = order[i], kb = order[j]
                guard let a = bodies[ka], let b = bodies[kb] else { continue }
                if a.isDragged && b.isDragged { continue }
                guard let contact = Self.contact(a, b, padding: p.collisionPadding) else { continue }
                let relative = Self.dot(b.velocity - a.velocity, contact.normal)
                let magnitude = contact.depth * p.collisionStiffness - min(0, relative) * p.collisionDamping
                let push = contact.normal * magnitude
                switch (a.isDragged, b.isDragged) {
                case (true, false): acceleration[kb, default: .zero] += push * 2
                case (false, true): acceleration[ka, default: .zero] -= push * 2
                default:
                    acceleration[ka, default: .zero] -= push
                    acceleration[kb, default: .zero] += push
                }
            }
        }

        // 3. Integration (semi-implizites Euler-Verfahren).
        for key in order {
            guard var body = bodies[key] else { continue }
            if body.isDragged {
                let target = dragTargets[key] ?? body.position
                let velocity = (target - body.position) / h
                body.velocity = Self.clamp(velocity, to: p.maxSpeed * 4)
                body.position = target
            } else {
                body.velocity = Self.clamp(body.velocity + (acceleration[key] ?? .zero) * h, to: p.maxSpeed)
                body.position = body.position + body.velocity * h
            }
            bodies[key] = body
        }

        // 4. Verbindungen schwingen träge hinterher.
        for edge in edgeOrder {
            guard var state = edges[edge], let a = bodies[edge.from], let b = bodies[edge.to] else { continue }
            let mid = Self.midpoint(a.position, b.position)
            let accel = (mid - state.control) * p.edgeStiffness - state.velocity * p.edgeDamping
            state.velocity = state.velocity + accel * h
            state.control = state.control + state.velocity * h
            edges[edge] = state
        }
    }

    /// `true`, wenn sich nichts mehr sichtbar bewegt (Simulation darf pausieren).
    var isAtRest: Bool {
        guard dragTargets.isEmpty else { return false }
        let restSpeed = parameters.restSpeed
        for body in bodies.values where body.velocity.length > restSpeed { return false }
        for state in edges.values where state.velocity.length > restSpeed { return false }
        return true
    }

    func position(of key: Key) -> CGPoint? { bodies[key]?.position }

    func body(_ key: Key) -> Body? { bodies[key] }

    func controlPoint(of edge: Edge) -> CGPoint? { edges[edge]?.control }

    // MARK: Geometrie

    struct Contact: Equatable {
        /// Einheitsvektor von a nach b.
        var normal: CGVector
        var depth: CGFloat
    }

    static func contact(_ a: Body, _ b: Body, padding: CGFloat) -> Contact? {
        let dx = b.position.x - a.position.x
        let dy = b.position.y - a.position.y
        // Runde Bubbles (quadratische Halbgröße): echte Kreis-Kollision entlang der Verbindungslinie.
        if abs(a.halfSize.width - a.halfSize.height) < 0.5, abs(b.halfSize.width - b.halfSize.height) < 0.5 {
            let distance = (dx * dx + dy * dy).squareRoot()
            let depth = a.halfSize.width + b.halfSize.width + padding - distance
            guard depth > 0 else { return nil }
            let normal = distance > 0.001 ? CGVector(dx: dx / distance, dy: dy / distance) : CGVector(dx: 0, dy: 1)
            return Contact(normal: normal, depth: depth)
        }
        let overlapX = a.halfSize.width + b.halfSize.width + padding - abs(dx)
        let overlapY = a.halfSize.height + b.halfSize.height + padding - abs(dy)
        guard overlapX > 0, overlapY > 0 else { return nil }
        if overlapY <= overlapX {
            // Exakt übereinander: deterministisch nach unten schieben.
            return Contact(normal: CGVector(dx: 0, dy: dy >= 0 ? 1 : -1), depth: overlapY)
        } else {
            return Contact(normal: CGVector(dx: dx >= 0 ? 1 : -1, dy: 0), depth: overlapX)
        }
    }

    /// Punkt auf dem Rand einer Pille (Kapsel) mit Mittelpunkt `center` in Richtung `direction`.
    /// Wird genutzt, damit Verbindungslinien am Glasrand enden und nicht durch die Pille scheinen.
    static func capsuleBoundary(center: CGPoint, halfSize: CGSize, toward point: CGPoint) -> CGPoint {
        var d = point - center
        let length = d.length
        guard length > 0.001 else { return center }
        d = d / length
        let r = min(halfSize.height, halfSize.width)
        let straight = max(0, halfSize.width - r)
        var t: CGFloat
        if abs(d.dy) > 0.000_1, abs(d.dx * (r / abs(d.dy))) <= straight {
            t = r / abs(d.dy)
        } else {
            // Schnitt mit dem Halbkreis am Ende: |t·d − c| = r.
            let c = CGVector(dx: d.dx >= 0 ? straight : -straight, dy: 0)
            let dc = dot(d, c)
            let discriminant = dc * dc - (c.length * c.length - r * r)
            t = dc + sqrt(max(0, discriminant))
        }
        t = min(t, length)
        return center + d * t
    }

    static func midpoint(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }

    static func dot(_ a: CGVector, _ b: CGVector) -> CGFloat { a.dx * b.dx + a.dy * b.dy }

    static func clamp(_ v: CGVector, to maxLength: CGFloat) -> CGVector {
        let length = v.length
        guard length > maxLength, length > 0 else { return v }
        return v * (maxLength / length)
    }
}

// MARK: - Vektor-Hilfen

extension CGVector {
    var length: CGFloat { (dx * dx + dy * dy).squareRoot() }

    static func + (a: CGVector, b: CGVector) -> CGVector { CGVector(dx: a.dx + b.dx, dy: a.dy + b.dy) }
    static func - (a: CGVector, b: CGVector) -> CGVector { CGVector(dx: a.dx - b.dx, dy: a.dy - b.dy) }
    static func * (a: CGVector, s: CGFloat) -> CGVector { CGVector(dx: a.dx * s, dy: a.dy * s) }
    static func / (a: CGVector, s: CGFloat) -> CGVector { CGVector(dx: a.dx / s, dy: a.dy / s) }
    static func += (a: inout CGVector, b: CGVector) { a = a + b }
    static func -= (a: inout CGVector, b: CGVector) { a = a - b }
}

extension CGPoint {
    static func - (a: CGPoint, b: CGPoint) -> CGVector { CGVector(dx: a.x - b.x, dy: a.y - b.y) }
    static func + (a: CGPoint, v: CGVector) -> CGPoint { CGPoint(x: a.x + v.dx, y: a.y + v.dy) }
}
