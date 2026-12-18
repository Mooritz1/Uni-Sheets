import AppKit
import PDFKit

// Bausteine für den annotierbaren PDF-Viewer: Werkzeuge, Konfiguration, PDFView-Unterklasse und das Zeichnen
// der eigenen Ergänzungen als PDFAnnotation (nur zur Anzeige – die PDF-Datei selbst wird nie verändert).

enum ViewerTool: String, CaseIterable, Sendable {
    case select, highlight, pen, eraser, comment

    var label: String {
        switch self {
        case .select: "Auswahl"
        case .highlight: "Textmarker"
        case .pen: "Stift"
        case .eraser: "Radierer"
        case .comment: "Kommentar"
        }
    }

    var systemImage: String {
        switch self {
        case .select: "cursorarrow"
        case .highlight: "highlighter"
        case .pen: "pencil.tip"
        case .eraser: "eraser"
        case .comment: "text.bubble"
        }
    }

    var hint: String {
        switch self {
        case .select: "Text auswählen und kopieren (Esc)"
        case .highlight: "Text auswählen – die Markierung entsteht beim Loslassen"
        case .pen: "Frei zeichnen"
        case .eraser: "Markierungen und Striche wegwischen"
        case .comment: "Klicken oder Text auswählen, dann Kommentar schreiben"
        }
    }
}

enum ViewerZoom {
    static let min = 0.4
    static let max = 4.0
    static func clamp(_ zoom: Double) -> Double { Swift.min(max, Swift.max(min, (zoom * 100).rounded() / 100)) }
}

/// Anzeigemodus des PDF-Viewers: „Füllen“ (Seitenbreite füllt den Rahmen, nach unten scrollen) oder
/// „Ganze Seite“ (genau eine Seite, immer vollständig sichtbar, mit ←/→ blättern). Zoom 1 = Einpassung des Modus.
enum ViewerFit: String, CaseIterable, Sendable {
    case width, page

    /// Unbekannte oder fehlende Werte ergeben „Füllen“ (bisheriges Verhalten).
    static func stored(_ raw: String?) -> ViewerFit { raw.flatMap(ViewerFit.init(rawValue:)) ?? .width }

    var label: String { self == .width ? "Füllen" : "Ganze Seite" }

    var hint: String {
        switch self {
        case .width: "Die Seitenbreite füllt den Rahmen, nach unten scrollen"
        case .page: "Immer eine Seite vollständig sichtbar, mit ←/→ blättern"
        }
    }
}

extension MarkColor {
    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// Wo im Dokument wurde geklickt (für das Kontextmenü)?
struct ViewerContext: Sendable {
    var pageIndex: Int
    var x: Double
    var y: Double
    var markID: String?
}

struct ViewerMenuEntry {
    var title: String
    var isSeparator = false
    var action: () -> Void = {}

    static var separator: ViewerMenuEntry { ViewerMenuEntry(title: "", isSeparator: true) }
}

/// Neuer oder bestehender Kommentar im Editor.
struct CommentDraft: Sendable {
    var id: String?
    var pageIndex: Int
    var x: Double
    var y: Double
    var rects: [NRect]?
    var markID: String?

    init(id: String? = nil, pageIndex: Int, x: Double, y: Double, rects: [NRect]? = nil, markID: String? = nil) {
        self.id = id
        self.pageIndex = pageIndex
        self.x = x
        self.y = y
        self.rects = rects
        self.markID = markID
    }
}

/// Von außen (Kontextmenü) angestoßener neuer Kommentar. `token` macht jeden Auftrag einzigartig.
struct CommentRequest: Equatable, Sendable {
    var pageIndex: Int
    var x: Double
    var y: Double
    var token: Int
}

/// Alles, was der Viewer für Werkzeuge und Ergänzungen braucht.
struct ViewerAnnotationConfig {
    var tool: ViewerTool
    var color: MarkColor
    var data: DocAnnotations
    /// 1 = Einpassung des Modus (Seitenbreite bzw. ganze Seite).
    var zoom: Double
    var fit: ViewerFit
    var onZoom: (Double) -> Void
    var onPageCount: (Int) -> Void
    var onAddMark: (AnnotationMark) -> Void
    var onRemoveMark: (String) -> Void
    var onSaveComment: (CommentDraft, String) -> Void
    var onDeleteComment: (String) -> Void
    var onOpenHandnote: (String) -> Void
    var onBookmarkClick: (String, NSView, NSRect) -> Void
    var menuEntries: (ViewerContext) -> [ViewerMenuEntry]
    var onFiles: ([URL], Int) -> Void
    var newComment: CommentRequest?
    /// ⌘Z: `true`, wenn etwas zurückgenommen wurde.
    var onUndo: () -> Bool
    /// Esc: zurück zum Auswahl-Werkzeug; `true`, wenn etwas zu tun war.
    var onEscape: () -> Bool
}

// MARK: - Geometrie (normiert, Ursprung links oben ↔ PDF-Seite, Ursprung links unten)

enum PDFGeometry {
    static func normalize(_ rect: CGRect, on page: PDFPage) -> NRect {
        let b = page.bounds(for: .cropBox)
        guard b.width > 0, b.height > 0 else { return NRect(x: 0, y: 0, w: 0, h: 0) }
        return NRect(x: (rect.minX - b.minX) / b.width, y: (b.maxY - rect.maxY) / b.height,
                     w: rect.width / b.width, h: rect.height / b.height)
    }

    static func rect(_ r: NRect, on page: PDFPage) -> CGRect {
        let b = page.bounds(for: .cropBox)
        return CGRect(x: b.minX + r.x * b.width, y: b.maxY - (r.y + r.h) * b.height, width: r.w * b.width, height: r.h * b.height)
    }

    static func point(x: Double, y: Double, on page: PDFPage) -> CGPoint {
        let b = page.bounds(for: .cropBox)
        return CGPoint(x: b.minX + x * b.width, y: b.maxY - y * b.height)
    }

    static func normalize(_ point: CGPoint, on page: PDFPage) -> (x: Double, y: Double) {
        let b = page.bounds(for: .cropBox)
        guard b.width > 0, b.height > 0 else { return (0, 0) }
        return (Double((point.x - b.minX) / b.width), Double((b.maxY - point.y) / b.height))
    }
}

// MARK: - Pins (Kommentar, Mitschrift, Lesezeichen)

/// Kleines Symbol auf der Seite. Eigene Zeichnung statt PDF-Notiz-Symbol: kein Popup, passt zum Design.
final class PinAnnotation: PDFAnnotation {
    enum Kind { case comment, handnote, bookmark }

    var kind: Kind = .comment
    var itemID = ""

    static func make(kind: Kind, id: String, bounds: CGRect) -> PinAnnotation {
        let pin = PinAnnotation(bounds: bounds, forType: .stamp, withProperties: nil)
        pin.kind = kind
        pin.itemID = id
        pin.userName = "pin:\(id)"
        return pin
    }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        let r = bounds
        switch kind {
        case .bookmark:
            let path = CGMutablePath()
            path.move(to: CGPoint(x: r.minX, y: r.maxY))
            path.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            path.addLine(to: CGPoint(x: r.midX, y: r.minY + r.height * 0.22))
            path.addLine(to: CGPoint(x: r.minX, y: r.minY))
            path.closeSubpath()
            context.setShadow(offset: CGSize(width: 0, height: -1), blur: 2, color: NSColor.black.withAlphaComponent(0.3).cgColor)
            context.setFillColor(NSColor(srgbRed: 0.90, green: 0.22, blue: 0.25, alpha: 1).cgColor)
            context.addPath(path)
            context.fillPath()
        case .comment:
            let circle = r.insetBy(dx: 1, dy: 1)
            context.setShadow(offset: CGSize(width: 0, height: -1), blur: 2.5, color: NSColor.black.withAlphaComponent(0.25).cgColor)
            context.setFillColor(NSColor(srgbRed: 1.0, green: 0.91, blue: 0.66, alpha: 1).cgColor)
            context.fillEllipse(in: circle)
            context.setShadow(offset: .zero, blur: 0, color: nil)
            context.setStrokeColor(NSColor.black.withAlphaComponent(0.18).cgColor)
            context.setLineWidth(0.7)
            context.strokeEllipse(in: circle)
            // Sprechblase
            let bubble = CGRect(x: r.midX - 4.5, y: r.midY - 2.5, width: 9, height: 6.5)
            context.setFillColor(NSColor(srgbRed: 0.42, green: 0.29, blue: 0, alpha: 1).cgColor)
            context.fill(bubble)
            context.move(to: CGPoint(x: r.midX - 2.5, y: bubble.minY))
            context.addLine(to: CGPoint(x: r.midX - 3.5, y: bubble.minY - 2.5))
            context.addLine(to: CGPoint(x: r.midX, y: bubble.minY))
            context.fillPath()
        case .handnote:
            let circle = r.insetBy(dx: 1, dy: 1)
            context.setShadow(offset: CGSize(width: 0, height: -1), blur: 2.5, color: NSColor.black.withAlphaComponent(0.25).cgColor)
            context.setFillColor(NSColor(white: 0.97, alpha: 1).cgColor)
            context.fillEllipse(in: circle)
            context.setShadow(offset: .zero, blur: 0, color: nil)
            context.setStrokeColor(NSColor.black.withAlphaComponent(0.2).cgColor)
            context.setLineWidth(0.7)
            context.strokeEllipse(in: circle)
            // Büroklammer (vereinfacht)
            context.setStrokeColor(NSColor(white: 0.25, alpha: 1).cgColor)
            context.setLineWidth(1.1)
            context.setLineCap(.round)
            let clip = CGMutablePath()
            clip.move(to: CGPoint(x: r.midX - 1.5, y: r.midY - 4))
            clip.addLine(to: CGPoint(x: r.midX - 1.5, y: r.midY + 2.5))
            clip.addArc(center: CGPoint(x: r.midX, y: r.midY + 2.5), radius: 1.5, startAngle: .pi, endAngle: 0, clockwise: true)
            clip.addLine(to: CGPoint(x: r.midX + 1.5, y: r.midY - 3))
            clip.addArc(center: CGPoint(x: r.midX + 3, y: r.midY - 3), radius: 1.5, startAngle: .pi, endAngle: 0, clockwise: false)
            context.addPath(clip)
            context.strokePath()
        }
    }
}

// MARK: - Zeichnen der Ergänzungen

enum PDFAnnotationBuilder {
    static let pinSize: CGFloat = 20

    static func build(_ data: DocAnnotations, in document: PDFDocument) -> [(page: PDFPage, annotation: PDFAnnotation)] {
        var out: [(PDFPage, PDFAnnotation)] = []
        func add(_ annotation: PDFAnnotation?, _ page: PDFPage) { if let annotation { out.append((page, annotation)) } }

        for mark in data.marks {
            guard let page = document.page(at: mark.pageIndex) else { continue }
            switch mark.kind {
            case .highlight:
                for rect in mark.rects ?? [] {
                    add(markup(.highlight, rect: PDFGeometry.rect(rect, on: page), color: mark.color.nsColor.withAlphaComponent(0.5),
                               userName: "mark:\(mark.id)"), page)
                }
            case .pen:
                add(ink(points: mark.points ?? [], color: mark.color.nsColor, widthRel: mark.width ?? 0.0034, on: page,
                        userName: "mark:\(mark.id)"), page)
            }
        }
        for comment in data.comments {
            guard let page = document.page(at: comment.pageIndex) else { continue }
            for rect in comment.rects ?? [] {
                add(markup(.underline, rect: PDFGeometry.rect(rect, on: page), color: NSColor(srgbRed: 0.30, green: 0.59, blue: 1, alpha: 1),
                           userName: "under:\(comment.id)"), page)
            }
            let p = PDFGeometry.point(x: comment.x, y: comment.y, on: page)
            let s = pinSize
            add(PinAnnotation.make(kind: .comment, id: comment.id, bounds: CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s)), page)
        }
        var stacked: [Int: Int] = [:]
        for note in data.handnotes {
            guard let index = note.pageIndex, let page = document.page(at: index) else { continue }
            let b = page.bounds(for: .cropBox)
            let s = pinSize
            var center = CGPoint(x: b.maxX - 12, y: b.maxY - 40 - CGFloat(stacked[index, default: 0]) * 26)
            if let markID = note.markID, let mark = data.marks.first(where: { $0.id == markID }), let last = mark.rects?.last {
                let r = PDFGeometry.rect(last, on: page)
                center = CGPoint(x: min(b.maxX - 12, r.maxX + 12), y: r.midY)
            } else {
                stacked[index, default: 0] += 1
            }
            add(PinAnnotation.make(kind: .handnote, id: note.id, bounds: CGRect(x: center.x - s / 2, y: center.y - s / 2, width: s, height: s)), page)
        }
        var ribbonPages = Set<Int>()
        for bookmark in data.bookmarks where ribbonPages.insert(bookmark.pageIndex).inserted {
            guard let page = document.page(at: bookmark.pageIndex) else { continue }
            let b = page.bounds(for: .cropBox)
            add(PinAnnotation.make(kind: .bookmark, id: bookmark.id, bounds: CGRect(x: b.maxX - 40, y: b.maxY - 26, width: 16, height: 26)), page)
        }
        return out
    }

    static func markup(_ type: PDFAnnotationSubtype, rect: CGRect, color: NSColor, userName: String) -> PDFAnnotation {
        let annotation = PDFAnnotation(bounds: rect, forType: type, withProperties: nil)
        annotation.markupType = type == .highlight ? .highlight : .underline
        annotation.color = color
        annotation.quadrilateralPoints = [
            NSValue(point: CGPoint(x: 0, y: rect.height)), NSValue(point: CGPoint(x: rect.width, y: rect.height)),
            NSValue(point: .zero), NSValue(point: CGPoint(x: rect.width, y: 0)),
        ]
        annotation.userName = userName
        return annotation
    }

    static func ink(points: [[Double]], color: NSColor, widthRel: Double, on page: PDFPage, userName: String) -> PDFAnnotation? {
        let pts = points.compactMap { $0.count == 2 ? PDFGeometry.point(x: $0[0], y: $0[1], on: page) : nil }
        guard let first = pts.first else { return nil }
        let pageBounds = page.bounds(for: .cropBox)
        let lineWidth = max(1, CGFloat(widthRel) * pageBounds.width)
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in pts {
            minX = Swift.min(minX, p.x); maxX = Swift.max(maxX, p.x)
            minY = Swift.min(minY, p.y); maxY = Swift.max(maxY, p.y)
        }
        let bounds = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).insetBy(dx: -lineWidth, dy: -lineWidth)
        let annotation = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        annotation.color = color
        let border = PDFBorder()
        border.lineWidth = lineWidth
        annotation.border = border
        let path = NSBezierPath()
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: CGPoint(x: first.x - bounds.minX, y: first.y - bounds.minY))
        if pts.count == 1 {
            path.line(to: CGPoint(x: first.x - bounds.minX + 0.01, y: first.y - bounds.minY))
        }
        for p in pts.dropFirst() { path.line(to: CGPoint(x: p.x - bounds.minX, y: p.y - bounds.minY)) }
        annotation.add(path)
        annotation.userName = userName
        return annotation
    }
}

// MARK: - PDFView mit Werkzeugen

/// `PDFView` mit Stift, Radierer, Auswahl-Rückmeldung, Kontextmenü und Datei-Drop.
final class AnnotatingPDFView: PDFView {
    var tool: ViewerTool = .select
    var penColor: NSColor = .black
    var penWidth: Double = 0.0034
    var hitMark: ((Int, Double, Double) -> String?)?
    var onStroke: ((Int, [[Double]]) -> Void)?
    var onErase: ((String) -> Void)?
    var onSelectionFinished: (() -> Void)?
    var onPlainClick: ((Int, Double, Double) -> Void)?
    var contextMenuProvider: ((ViewerContext) -> NSMenu?)?
    var onDropFiles: (([URL], Int) -> Void)?

    private var strokePage: PDFPage?
    private var stroke: [[Double]] = []
    private var preview: PDFAnnotation?
    private var downPoint: NSPoint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wird nicht verwendet") }

    // MARK: Maus

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        downPoint = point
        switch tool {
        case .pen: beginStroke(at: point)
        case .eraser: erase(at: point)
        default: super.mouseDown(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch tool {
        case .pen: extendStroke(to: point)
        case .eraser: erase(at: point)
        default: super.mouseDragged(with: event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch tool {
        case .pen:
            endStroke()
        case .eraser:
            break
        case .highlight, .comment:
            super.mouseUp(with: event)
            if let selection = currentSelection, !(selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                onSelectionFinished?()
            } else if tool == .comment, let down = downPoint, hypot(point.x - down.x, point.y - down.y) < 4,
                      let page = page(for: point, nearest: false), let document {
                let pagePoint = convert(point, to: page)
                if !(page.annotation(at: pagePoint) is PinAnnotation) {
                    let n = PDFGeometry.normalize(pagePoint, on: page)
                    onPlainClick?(document.index(for: page), n.x, n.y)
                }
            }
        case .select:
            super.mouseUp(with: event)
        }
        downPoint = nil
    }

    // MARK: Stift

    private func beginStroke(at point: NSPoint) {
        guard let page = page(for: point, nearest: true) else { return }
        strokePage = page
        stroke = []
        appendStrokePoint(point, on: page)
        updatePreview()
    }

    private func extendStroke(to point: NSPoint) {
        guard let page = strokePage else { return }
        appendStrokePoint(point, on: page)
        updatePreview()
    }

    private func appendStrokePoint(_ point: NSPoint, on page: PDFPage) {
        let n = PDFGeometry.normalize(convert(point, to: page), on: page)
        stroke.append([min(1, max(0, n.x)), min(1, max(0, n.y))])
    }

    private func updatePreview() {
        guard let page = strokePage else { return }
        if let preview { page.removeAnnotation(preview) }
        preview = PDFAnnotationBuilder.ink(points: stroke, color: penColor, widthRel: penWidth, on: page, userName: "preview")
        if let preview { page.addAnnotation(preview) }
        annotationsChanged(on: page)
    }

    private func endStroke() {
        defer { strokePage = nil; stroke = []; preview = nil }
        guard let page = strokePage, let document else { return }
        if let preview { page.removeAnnotation(preview); annotationsChanged(on: page) }
        guard !stroke.isEmpty else { return }
        onStroke?(document.index(for: page), stroke)
    }

    // MARK: Radierer

    private func erase(at point: NSPoint) {
        guard let page = page(for: point, nearest: false), let document else { return }
        let n = PDFGeometry.normalize(convert(point, to: page), on: page)
        if let id = hitMark?(document.index(for: page), n.x, n.y) { onErase?(id) }
    }

    // MARK: Kontextmenü

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let page = page(for: point, nearest: true), let document else { return super.menu(for: event) }
        let n = PDFGeometry.normalize(convert(point, to: page), on: page)
        let index = document.index(for: page)
        let context = ViewerContext(pageIndex: index, x: n.x, y: n.y, markID: hitMark?(index, n.x, n.y))
        guard let menu = contextMenuProvider?(context) else { return super.menu(for: event) }
        if let text = currentSelection?.string, !text.isEmpty {
            menu.addItem(.separator())
            menu.addItem(withTitle: "Kopieren", action: #selector(NSText.copy(_:)), keyEquivalent: "")
        }
        return menu
    }

    // MARK: Datei-Drop (Mitschriften)

    private func droppedFiles(_ sender: NSDraggingInfo) -> [URL] {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { AnnotationLogic.handnoteKind(for: $0.lastPathComponent) != nil }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDropFiles != nil && !droppedFiles(sender).isEmpty ? .copy : super.draggingEntered(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let files = droppedFiles(sender)
        guard let onDropFiles, !files.isEmpty, let document else { return super.performDragOperation(sender) }
        let point = convert(sender.draggingLocation, from: nil)
        let page = page(for: point, nearest: true) ?? currentPage
        onDropFiles(files, page.map { document.index(for: $0) } ?? 0)
        return true
    }
}
