import AppKit
import Foundation
import ImageIO
import PDFKit

/// Liest PDFs über PDFKit: Volltext pro Seite inklusive Schriftgröße und Fettdruck je Zeile.
/// Seiten ohne (ausreichende) Textebene – gescannte Skripte, abfotografierte Tafelbilder –
/// werden gerendert und per Vision-OCR gelesen.
struct PDFTextExtractor: TextExtracting {
    var ocr = OCRRecognizer()
    /// Unterhalb dieser Anzahl sichtbarer Zeichen gilt eine Seite als „ohne Text“ → OCR.
    var ocrThreshold = 25
    /// Längste Kante der gerenderten Seite für OCR (Pixel).
    var ocrRenderSize: CGFloat = 2200

    /// Nach so vielen Seiten wird das PDF neu geöffnet: PDFKit behält gelesene Seiten samt Schriften
    /// und Bildern im Dokument, bei Skripten mit über 1000 Seiten wären das mehrere Gigabyte.
    var pagesPerDocumentInstance = 200

    func extract(from url: URL) throws -> ExtractedDocument {
        var document = try Self.open(url)
        let pageCount = document.pageCount
        let title = (document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var pages: [ExtractedPage] = []
        pages.reserveCapacity(pageCount)
        for index in 0..<pageCount {
            if index > 0, index % max(1, pagesPerDocumentInstance) == 0 {
                document = try autoreleasepool { try Self.open(url) }
            }
            // Je Seite eigener Pool: PDFKit legt beim Textauslesen große Zwischenobjekte an
            // (u. a. gerenderte Seitenausschnitte), die sonst erst nach dem ganzen Modul freigegeben würden.
            autoreleasepool {
                guard let page = document.page(at: index) else { return }
                pages.append(extractPage(page, index: index))
            }
        }
        return ExtractedDocument(pages: pages, metadataTitle: title)
    }

    private static func open(_ url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else { throw AnalysisError.unreadable(url.lastPathComponent) }
        if document.isLocked, !document.unlock(withPassword: "") {
            throw AnalysisError.unreadable(url.lastPathComponent)
        }
        return document
    }

    func extractPage(_ page: PDFPage, index: Int) -> ExtractedPage {
        let bounds = page.bounds(for: .mediaBox)
        let rotated = page.rotation % 180 != 0
        let isLandscape = rotated ? bounds.height > bounds.width : bounds.width > bounds.height

        var lines = Self.lines(from: Self.attributedText(of: page))
        let visible = lines.reduce(0) { $0 + $1.text.filter { !$0.isWhitespace }.count }
        var usedOCR = false
        if visible < ocrThreshold, let image = render(page, bounds: bounds) {
            if let recognized = try? ocr.recognize(cgImage: image.cgImage, pointsPerPixel: 1 / image.scale),
               recognized.reduce(0, { $0 + $1.text.count }) > visible {
                lines = recognized
                usedOCR = true
            }
        }
        return ExtractedPage(index: index, lines: lines, usedOCR: usedOCR, isLandscape: isLandscape)
    }

    /// Seitentext mit Schriftattributen. Bewusst über eine Auswahl: `PDFPage.attributedString` verliert
    /// in PDFKit sehr viel Speicher (Messung über 3.281 Seiten: 2,4 GB gegenüber 0,7 GB), bei fast
    /// identischem Ergebnis. Die Fläche ist größer als die Seite, damit randnaher Text mitkommt.
    static func attributedText(of page: PDFPage) -> NSAttributedString? {
        let area = page.bounds(for: .mediaBox).insetBy(dx: -2000, dy: -2000)
        if let text = page.selection(for: area)?.attributedString, text.length > 0 { return text }
        return page.numberOfCharacters > 0 ? page.attributedString : nil
    }

    /// Zerlegt den attributierten Seitentext in Zeilen und bestimmt je Zeile die dominante Schrift.
    static func lines(from attributed: NSAttributedString?) -> [TextLine] {
        guard let attributed, attributed.length > 0 else { return [] }
        let string = attributed.string as NSString
        var result: [TextLine] = []
        var lineStart = 0
        while lineStart < string.length {
            var lineEnd = 0, contentsEnd = 0
            string.getLineStart(nil, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: lineStart, length: 0))
            let range = NSRange(location: lineStart, length: contentsEnd - lineStart)
            lineStart = max(lineEnd, lineStart + 1)
            guard range.length > 0 else { continue }
            let text = string.substring(with: range)
            guard text.contains(where: { !$0.isWhitespace }) else { continue }

            var weights: [Double: Int] = [:]
            var boldChars = 0, totalChars = 0
            attributed.enumerateAttribute(.font, in: range) { value, subrange, _ in
                let visibleCount = string.substring(with: subrange).filter { !$0.isWhitespace }.count
                guard visibleCount > 0 else { return }
                totalChars += visibleCount
                if let font = value as? NSFont {
                    let size = (Double(font.pointSize) * 2).rounded() / 2
                    weights[size, default: 0] += visibleCount
                    if Self.isBold(font) { boldChars += visibleCount }
                }
            }
            let dominant = weights.max { $0.value < $1.value || ($0.value == $1.value && $0.key < $1.key) }?.key ?? 12
            result.append(TextLine(text: text, fontSize: dominant, isBold: totalChars > 0 && boldChars * 2 > totalChars))
        }
        return result
    }

    static func isBold(_ font: NSFont) -> Bool {
        if font.fontDescriptor.symbolicTraits.contains(.bold) { return true }
        let name = font.fontName.lowercased()
        return ["bold", "black", "heavy", "semibold", "demi"].contains { name.contains($0) }
    }

    private struct RenderedPage { let cgImage: CGImage; let scale: Double }

    private func render(_ page: PDFPage, bounds: CGRect) -> RenderedPage? {
        let longest = max(bounds.width, bounds.height)
        guard longest > 0 else { return nil }
        let scale = min(4, max(1.5, ocrRenderSize / longest))
        let rotated = page.rotation % 180 != 0
        let size = rotated
            ? CGSize(width: bounds.height * scale, height: bounds.width * scale)
            : CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let image = page.thumbnail(of: size, for: .mediaBox)
        var rect = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        // Tatsächliche Pixelbreite kann von `size` abweichen (Retina-Backing) → Skala neu bestimmen.
        let effectiveScale = Double(cgImage.width) / Double(rotated ? bounds.height : bounds.width)
        return RenderedPage(cgImage: cgImage, scale: effectiveScale)
    }
}

/// Bilder (PNG, JPG, HEIC, …): eine Seite, komplett per OCR.
struct ImageTextExtractor: TextExtracting {
    var ocr = OCRRecognizer()

    func extract(from url: URL) throws -> ExtractedDocument {
        let lines = try ocr.recognize(imageAt: url)
        var isLandscape = false
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int {
            isLandscape = w > h
        }
        return ExtractedDocument(pages: [ExtractedPage(index: 0, lines: lines, usedOCR: true, isLandscape: isLandscape)],
                                 metadataTitle: nil)
    }
}
