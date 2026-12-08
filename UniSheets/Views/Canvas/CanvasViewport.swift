import CoreGraphics
import Foundation

/// Zoom und Verschiebung des Start-Canvas (reine Mathematik).
/// Welt = Koordinaten der Bubble-Physik in pt bei 100 %. Bildschirm = Welt · zoom + pan.
/// Gegenstück unter Windows: `windows/src/renderer/lib/viewport.ts`.
struct CanvasViewport: Equatable, Sendable {
    var zoom: CGFloat = 1
    var pan: CGVector = .zero

    static let minZoom: CGFloat = 0.3
    static let maxZoom: CGFloat = 2.5
    static let step: CGFloat = 1.2
    static let identity = CanvasViewport()

    static func clamp(_ zoom: CGFloat) -> CGFloat {
        guard zoom.isFinite else { return 1 }
        return min(maxZoom, max(minZoom, zoom))
    }

    func toWorld(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - pan.dx) / zoom, y: (p.y - pan.dy) / zoom)
    }

    func toScreen(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x * zoom + pan.dx, y: p.y * zoom + pan.dy)
    }

    /// Zoomt um `factor`; der Bildschirmpunkt `anchor` bleibt an derselben Weltstelle.
    func zoomed(by factor: CGFloat, at anchor: CGPoint) -> CanvasViewport {
        let newZoom = Self.clamp(zoom * factor)
        let w = toWorld(anchor)
        return CanvasViewport(zoom: newZoom, pan: CGVector(dx: anchor.x - w.x * newZoom, dy: anchor.y - w.y * newZoom))
    }

    /// Passt ein Welt-Rechteck mit Rand in die Fläche ein (höchstens 100 %). `top` hält den Titel frei.
    static func fit(_ bounds: CGRect, in size: CGSize, margin: CGFloat = 40, top: CGFloat = 56) -> CanvasViewport {
        let bw = max(1, bounds.width), bh = max(1, bounds.height)
        let availW = max(1, size.width - 2 * margin), availH = max(1, size.height - top - 2 * margin)
        let z = clamp(min(1, availW / bw, availH / bh))
        return CanvasViewport(zoom: z, pan: CGVector(dx: size.width / 2 - bounds.midX * z,
                                                     dy: top + (size.height - top) / 2 - bounds.midY * z))
    }

    /// Gespeicherte Form: Verschiebung relativ zur Fenstergröße, damit sie andere Fenstergrößen übersteht.
    func stored(in size: CGSize) -> CanvasViewState {
        CanvasViewState(zoom: zoom, x: pan.dx / max(1, size.width), y: pan.dy / max(1, size.height))
    }

    init(zoom: CGFloat = 1, pan: CGVector = .zero) {
        self.zoom = zoom
        self.pan = pan
    }

    init(restoring state: CanvasViewState?, in size: CGSize) {
        guard let state else { self = .identity; return }
        zoom = Self.clamp(state.zoom)
        pan = CGVector(dx: (state.x.isFinite ? state.x : 0) * size.width,
                       dy: (state.y.isFinite ? state.y : 0) * size.height)
    }
}

/// Zoom und Ausschnitt des Start-Canvas in den Einstellungen (x/y relativ zur Fenstergröße).
struct CanvasViewState: Codable, Sendable, Equatable {
    var zoom: Double
    var x: Double
    var y: Double
}
