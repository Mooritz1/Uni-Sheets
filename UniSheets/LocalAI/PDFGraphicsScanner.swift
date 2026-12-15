import CoreGraphics
import Foundation

/// Wie viel Grafik eine PDF-Seite enthält, ohne sie zu rendern (liest nur die Zeichenbefehle).
/// Spiegel: `pageGraphics` in `windows/src/main/extraction.ts`.
///
/// - `imageArea`: Anteil der Seitenfläche mit Rasterbildern. Bilder unter 4 % (Logos, Symbole) und seitenfüllende
///   Hintergründe über 85 % zählen nicht; gescannte Seiten erkennt schon die geringe Textmenge.
/// - `paths`: Zahl gezeichneter Linien und Flächen (Diagramme, Schaltpläne, Plots, Tabellen).
struct PageGraphics: Sendable, Equatable {
    var imageArea: Double
    var paths: Int
}

enum PDFGraphicsScanner {
    static func scan(_ page: CGPDFPage) -> PageGraphics {
        let box = page.getBoxRect(.cropBox)
        let state = ScanState(pageArea: max(1, Double(abs(box.width * box.height))))
        guard let table = CGPDFOperatorTableCreate() else { return PageGraphics(imageArea: 0, paths: 0) }
        CGPDFOperatorTableSetCallback(table, "q") { _, info in ScanState.from(info).save() }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in ScanState.from(info).restore() }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            var v = [CGPDFReal](repeating: 0, count: 6)
            for i in (0..<6).reversed() { guard CGPDFScannerPopNumber(scanner, &v[i]) else { return } }
            ScanState.from(info).concat(CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]))
        }
        for op in ["S", "s", "f", "F", "f*", "B", "B*", "b", "b*"] {
            CGPDFOperatorTableSetCallback(table, op) { _, info in ScanState.from(info).paths += 1 }
        }
        CGPDFOperatorTableSetCallback(table, "BI") { _, info in ScanState.from(info).paintImage() }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
            var name: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(scanner, &name), let name else { return }
            let state = ScanState.from(info)
            guard let content = state.contents.last,
                  let obj = CGPDFContentStreamGetResource(content, "XObject", name) else { return }
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(obj, .stream, &stream), let stream, let dict = CGPDFStreamGetDictionary(stream) else { return }
            var subtype: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(dict, "Subtype", &subtype), let subtype else { return }
            switch String(cString: subtype) {
            case "Image":
                state.paintImage()
            case "Form" where state.contents.count < 4:
                // Eingebettete Formulare (oft ganze Abbildungen) mit ihrer eigenen Matrix durchsuchen.
                state.save()
                var matrix: CGPDFArrayRef?
                if CGPDFDictionaryGetArray(dict, "Matrix", &matrix), let matrix, CGPDFArrayGetCount(matrix) == 6 {
                    var v = [CGPDFReal](repeating: 0, count: 6)
                    for i in 0..<6 { _ = CGPDFArrayGetNumber(matrix, i, &v[i]) }
                    state.concat(CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]))
                }
                var resources: CGPDFDictionaryRef?
                _ = CGPDFDictionaryGetDictionary(dict, "Resources", &resources)
                // Ohne eigene Ressourcen erbt das Formular die der Seite (über `parent`).
                let inner = CGPDFContentStreamCreateWithStream(stream, resources ?? dict, content)
                state.contents.append(inner)
                if let table = state.table {
                    let sub = CGPDFScannerCreate(inner, table, info)
                    _ = CGPDFScannerScan(sub)
                    CGPDFScannerRelease(sub)
                }
                state.contents.removeLast()
                CGPDFContentStreamRelease(inner)
                state.restore()
            default:
                break
            }
        }
        state.table = table
        let content = CGPDFContentStreamCreateWithPage(page)
        state.contents = [content]
        let unmanaged = Unmanaged.passRetained(state)
        let scanner = CGPDFScannerCreate(content, table, unmanaged.toOpaque())
        _ = CGPDFScannerScan(scanner)
        CGPDFScannerRelease(scanner)
        unmanaged.release()
        CGPDFContentStreamRelease(content)
        CGPDFOperatorTableRelease(table)
        return PageGraphics(imageArea: min(1, state.imageArea), paths: state.paths)
    }

    /// Alle Seiten einer PDF-Datei (leer, wenn sie sich nicht öffnen lässt).
    static func scan(url: URL) -> [PageGraphics] {
        guard let doc = CGPDFDocument(url as CFURL), doc.numberOfPages > 0 else { return [] }
        return (1...doc.numberOfPages).map { n in
            autoreleasepool { doc.page(at: n).map(scan) ?? PageGraphics(imageArea: 0, paths: 0) }
        }
    }
}

/// Zustand beim Durchlaufen der Zeichenbefehle (aktuelle Matrix, Stapel, Zähler).
private final class ScanState {
    let pageArea: Double
    var ctm = CGAffineTransform.identity
    var stack: [CGAffineTransform] = []
    var imageArea = 0.0
    var paths = 0
    var contents: [CGPDFContentStreamRef] = []
    var table: CGPDFOperatorTableRef?

    init(pageArea: Double) { self.pageArea = pageArea }

    static func from(_ info: UnsafeMutableRawPointer?) -> ScanState {
        Unmanaged<ScanState>.fromOpaque(info!).takeUnretainedValue()
    }

    func save() { stack.append(ctm) }
    func restore() { if let last = stack.popLast() { ctm = last } }
    /// PDF: neue Matrix = cm × bisherige.
    func concat(_ t: CGAffineTransform) { ctm = t.concatenating(ctm) }
    /// Ein Bild füllt das Einheitsquadrat unter der aktuellen Matrix.
    func paintImage() {
        let share = abs(Double(ctm.a * ctm.d - ctm.b * ctm.c)) / pageArea
        if share >= 0.04 && share <= 0.85 { imageArea += share }
    }
}
