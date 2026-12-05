import AppKit
import Foundation

/// Word-Dokumente (`.docx`) über AppKits Office-Open-XML-Import. Absätze werden zu Zeilen,
/// Schriftgrößen bleiben erhalten. Da `.docx` keine festen Seiten kennt, werden Abschnitte von
/// je `linesPerPage` Absätzen als Seiten behandelt.
struct DOCXTextExtractor: TextExtracting {
    var linesPerPage = 40

    func extract(from url: URL) throws -> ExtractedDocument {
        var attributes: NSDictionary?
        let attributed: NSAttributedString
        do {
            attributed = try NSAttributedString(
                url: url, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML],
                documentAttributes: &attributes)
        } catch {
            throw AnalysisError.unreadable(url.lastPathComponent)
        }
        let lines = PDFTextExtractor.lines(from: attributed)
        var pages: [ExtractedPage] = []
        var index = 0
        var start = 0
        repeat {
            let end = min(lines.count, start + linesPerPage)
            pages.append(ExtractedPage(index: index, lines: Array(lines[start..<end]), usedOCR: false, isLandscape: false))
            index += 1
            start = end
        } while start < lines.count
        let title = (attributes?[NSAttributedString.DocumentAttributeKey.title] as? String)
        return ExtractedDocument(pages: pages, metadataTitle: title)
    }
}

/// PowerPoint (`.pptx`): ZIP-Archiv mit einer XML-Datei pro Folie. Entpackt wird mit dem
/// System-Werkzeug `/usr/bin/unzip` (keine Fremdbibliothek). Titelplatzhalter werden als
/// Überschrift markiert, `sz`-Attribute liefern Schriftgrößen (1/100 pt).
struct PPTXTextExtractor: TextExtracting {
    func extract(from url: URL) throws -> ExtractedDocument {
        let entries = try ZipReader.list(url)
        let slides = entries
            .compactMap { entry -> (Int, String)? in
                guard let n = ICURegex.firstMatch(#"^ppt/slides/slide(\d+)\.xml$"#, in: entry)?.int(1) else { return nil }
                return (n, entry)
            }
            .sorted { $0.0 < $1.0 }
        guard !slides.isEmpty else { throw AnalysisError.unreadable(url.lastPathComponent) }

        var pages: [ExtractedPage] = []
        for (index, slide) in slides.enumerated() {
            let data = try ZipReader.read(slide.1, from: url)
            let parser = SlideXMLParser()
            pages.append(ExtractedPage(index: index, lines: parser.parse(data), usedOCR: false, isLandscape: true))
        }
        var title: String?
        if entries.contains("docProps/core.xml"), let core = try? ZipReader.read("docProps/core.xml", from: url) {
            title = CoreTitleParser().parse(core)
        }
        return ExtractedDocument(pages: pages, metadataTitle: title)
    }
}

/// Minimaler ZIP-Zugriff über `/usr/bin/unzip` (auf jedem Mac vorhanden).
enum ZipReader {
    static func list(_ archive: URL) throws -> [String] {
        // ZipInfo-Modus: `-Z` muss die erste Option sein (sonst Exit 10).
        let output = try run(["-Z1", archive.path(percentEncoded: false)])
        return String(decoding: output, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
    }

    static func read(_ entry: String, from archive: URL) throws -> Data {
        try run(["-qq", "-p", archive.path(percentEncoded: false), entry])
    }

    private static func run(_ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/unzip")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw AnalysisError.toolFailed(error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw AnalysisError.toolFailed("unzip \(process.terminationStatus)") }
        return data
    }
}

/// Liest Absätze einer Folie: `<p:sp>` (Form) → `<a:p>` (Absatz) → `<a:r>/<a:t>` (Text).
private final class SlideXMLParser: NSObject, XMLParserDelegate {
    private var lines: [TextLine] = []
    private var shapeIsTitle = false
    private var inText = false
    private var paragraph = ""
    private var paragraphSize: Double?
    private var paragraphBold = false
    private var defaultSize: Double?

    func parse(_ data: Data) -> [TextLine] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return lines
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        switch name {
        case "p:sp": shapeIsTitle = false; defaultSize = nil
        case "p:ph":
            let type = attributes["type"] ?? ""
            if type == "title" || type == "ctrTitle" { shapeIsTitle = true }
        case "a:p": paragraph = ""; paragraphSize = nil; paragraphBold = false
        case "a:defRPr", "a:endParaRPr":
            if let sz = attributes["sz"].flatMap(Double.init) { defaultSize = defaultSize ?? sz / 100 }
        case "a:rPr":
            if let sz = attributes["sz"].flatMap(Double.init) { paragraphSize = max(paragraphSize ?? 0, sz / 100) }
            if attributes["b"] == "1" { paragraphBold = true }
        case "a:t": inText = true
        case "a:br": paragraph += " "
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { paragraph += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name {
        case "a:t": inText = false
        case "a:p":
            let text = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            let size = paragraphSize ?? defaultSize ?? (shapeIsTitle ? 32 : 18)
            lines.append(TextLine(text: text, fontSize: size, isBold: paragraphBold || shapeIsTitle,
                                  isMarkedTitle: shapeIsTitle))
        default: break
        }
    }
}

/// Liest `dc:title` aus `docProps/core.xml`.
private final class CoreTitleParser: NSObject, XMLParserDelegate {
    private var inTitle = false
    private var title = ""

    func parse(_ data: Data) -> String? {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if name == "dc:title" { inTitle = true }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inTitle { title += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "dc:title" { inTitle = false }
    }
}
