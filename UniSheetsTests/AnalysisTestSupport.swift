import AppKit
import CoreText
import Foundation
@testable import UniSheets

/// Erzeugt Test-Dokumente zur Laufzeit in temporären Ordnern (keine echten Uni-Unterlagen im Repo).
enum TestDocuments {
    struct Line {
        var text: String
        var size: CGFloat = 12
        var bold = false
    }

    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "UniSheetsAnalysis-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Modulordner für Tests der ganzen Analyse: zwei eigene Ebenen darüber („Uni/Semester/Modul“), weil die Analyse
    /// in den beiden Ordnern über dem Modul nach Prüfungsplänen und Bildern sucht. Direkt im System-Temp-Ordner las
    /// sie sonst fremde Dateien per OCR (auf dem GitHub-Mac hingen die Tests daran bis zum Zeitlimit).
    /// Aufräumen mit `removeModuleDirectory(_:)`.
    static func moduleDirectory() throws -> URL {
        let url = try temporaryDirectory().appending(path: "Semester/Modul")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func removeModuleDirectory(_ module: URL) {
        try? FileManager.default.removeItem(at: module.deletingLastPathComponent().deletingLastPathComponent())
    }

    /// Schreibt ein PDF mit echter Textebene (Helvetica), eine Zeile pro Eintrag.
    /// Grafik auf einer Testseite: Rasterbild (Anteile der Seite) und/oder gezeichnete Linien (Diagramm).
    struct Figure {
        var image: CGRect? = nil
        var paths = 0
    }

    static func writePDF(to url: URL, pages: [[Line]], landscape: Bool = false, figures: [Int: Figure] = [:]) throws {
        var box = CGRect(x: 0, y: 0, width: landscape ? 842 : 595, height: landscape ? 595 : 842)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        for (index, page) in pages.enumerated() {
            context.beginPDFPage(nil)
            if let figure = figures[index] {
                if let r = figure.image, let image = testImage() {
                    context.draw(image, in: CGRect(x: r.minX * box.width, y: r.minY * box.height, width: r.width * box.width, height: r.height * box.height))
                }
                context.setStrokeColor(CGColor(gray: 0, alpha: 1))
                for i in 0..<figure.paths {
                    context.move(to: CGPoint(x: 50 + CGFloat(i % 20) * 10, y: 100))
                    context.addLine(to: CGPoint(x: 60 + CGFloat(i % 20) * 10, y: 150 + CGFloat(i)))
                    context.strokePath()
                }
            }
            var y = box.height - 70
            for line in page {
                let font = NSFont(name: line.bold ? "Helvetica-Bold" : "Helvetica", size: line.size)
                    ?? NSFont.systemFont(ofSize: line.size)
                let attributed = NSAttributedString(string: line.text, attributes: [.font: font, .foregroundColor: NSColor.black])
                let ctLine = CTLineCreateWithAttributedString(attributed)
                context.textPosition = CGPoint(x: 50, y: y)
                CTLineDraw(ctLine, context)
                y -= line.size * 1.8
            }
            context.endPDFPage()
        }
        context.closePDF()
    }

    /// Kleines Farbbild (8 × 8) für Seiten mit Abbildung.
    private static func testImage() -> CGImage? {
        guard let ctx = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 0.9, green: 0.2, blue: 0.1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 4))
        ctx.setFillColor(CGColor(red: 0.1, green: 0.3, blue: 0.9, alpha: 1)); ctx.fill(CGRect(x: 0, y: 4, width: 8, height: 4))
        return ctx.makeImage()
    }

    /// Rendert Textzeilen in ein PNG (für OCR-Tests).
    static func writePNG(to url: URL, lines: [String], fontSize: CGFloat = 44) throws {
        let width = 2000, height = 120 + Int(fontSize * 1.8) * lines.count
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var y = CGFloat(height) - 60 - fontSize
        for text in lines {
            let font = NSFont(name: "Helvetica", size: fontSize) ?? NSFont.systemFont(ofSize: fontSize)
            let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black])
            context.textPosition = CGPoint(x: 60, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
            y -= fontSize * 1.8
        }
        guard let image = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: url)
    }

    /// Minimaler PowerPoint-Foliensatz (Titel + Aufzählung je Folie), gepackt mit `/usr/bin/zip`.
    static func writePPTX(to url: URL, title: String, slides: [(title: String, bullets: [String])]) throws {
        let staging = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: staging) }
        let slidesDir = staging.appending(path: "ppt/slides")
        try FileManager.default.createDirectory(at: slidesDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: staging.appending(path: "docProps"), withIntermediateDirectories: true)
        func escape(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        for (i, slide) in slides.enumerated() {
            let bullets = slide.bullets.map { "<a:p><a:r><a:rPr lang=\"de-DE\" sz=\"2000\"/><a:t>\(escape($0))</a:t></a:r></a:p>" }.joined()
            let xml = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
            <p:cSld><p:spTree>
            <p:sp><p:nvSpPr><p:cNvPr id="2" name="Titel"/><p:cNvSpPr/><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr>
            <p:txBody><a:p><a:r><a:rPr lang="de-DE" sz="3600"/><a:t>\(escape(slide.title))</a:t></a:r></a:p></p:txBody></p:sp>
            <p:sp><p:nvSpPr><p:cNvPr id="3" name="Inhalt"/><p:cNvSpPr/><p:nvPr><p:ph idx="1"/></p:nvPr></p:nvSpPr>
            <p:txBody>\(bullets)</p:txBody></p:sp>
            </p:spTree></p:cSld></p:sld>
            """
            try xml.write(to: slidesDir.appending(path: "slide\(i + 1).xml"), atomically: true, encoding: .utf8)
        }
        let core = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>\(escape(title))</dc:title></cp:coreProperties>
        """
        try core.write(to: staging.appending(path: "docProps/core.xml"), atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/zip")
        process.currentDirectoryURL = staging
        process.arguments = ["-q", "-r", url.path(percentEncoded: false), "."]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Word-Dokument über AppKits Office-Open-XML-Export.
    static func writeDOCX(to url: URL, lines: [Line]) throws {
        let result = NSMutableAttributedString()
        for line in lines {
            let font = NSFont(name: line.bold ? "Helvetica-Bold" : "Helvetica", size: line.size) ?? NSFont.systemFont(ofSize: line.size)
            result.append(NSAttributedString(string: line.text + "\n", attributes: [.font: font]))
        }
        let data = try result.data(from: NSRange(location: 0, length: result.length),
                                   documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
        try data.write(to: url)
    }

    /// Synthetische Seite für Struktur-Tests ohne Datei.
    static func page(_ index: Int, landscape: Bool = true, _ lines: [(String, Double)]) -> ExtractedPage {
        ExtractedPage(index: index, lines: lines.map { TextLine(text: $0.0, fontSize: $0.1, isBold: false) },
                      usedOCR: false, isLandscape: landscape)
    }

    /// Ein Klausurdatum im kommenden Jahr (damit Tests nicht mit der Zeit „veralten“).
    static var nextYear: Int { Calendar.current.component(.year, from: Date()) + 1 }
}
