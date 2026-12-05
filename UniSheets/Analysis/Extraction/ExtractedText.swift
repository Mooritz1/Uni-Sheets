import Foundation

/// Eine Textzeile mit Layout-Merkmalen. Grundlage für die Überschriften-Erkennung.
///
/// Quelle ist entweder PDFKit (echte Schriftgröße in pt), Vision-OCR (Zeilenhöhe als
/// Größen-Näherung) oder ein Office-Dokument (Schriftgröße bzw. Folientitel-Markierung).
struct TextLine: Sendable, Hashable {
    var text: String
    /// Dominante Schriftgröße der Zeile (nach Zeichenanzahl gewichtet). Bei OCR: relative Zeilenhöhe.
    var fontSize: Double
    var isBold: Bool
    /// Vom Format ausdrücklich als Titel markiert (z. B. PowerPoint-Titelplatzhalter, Word-Überschrift).
    var isMarkedTitle: Bool = false
    /// Gliederungsebene aus dem Format (Word „Heading 1/2/3“), falls bekannt.
    var outlineLevel: Int? = nil

    var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Eine Seite (PDF-Seite, Folie, Bild) mit ihren Zeilen in Lesereihenfolge.
struct ExtractedPage: Sendable, Hashable {
    var index: Int
    var lines: [TextLine]
    var usedOCR: Bool
    /// Querformat (typisch für Foliensätze).
    var isLandscape: Bool

    var plainText: String { lines.map(\.text).joined(separator: "\n") }
}

/// Roh-Extraktion eines Dokuments vor der inhaltlichen Analyse.
struct ExtractedDocument: Sendable {
    var pages: [ExtractedPage]
    /// Titel aus den Metadaten (PDF-Info, Office-Core-Properties), falls vorhanden.
    var metadataTitle: String?

    var usedOCR: Bool { pages.contains(where: \.usedOCR) }
    /// `true`, wenn die Mehrheit der Seiten Querformat hat → wahrscheinlich ein Foliensatz.
    var looksLikeSlides: Bool {
        guard !pages.isEmpty else { return false }
        return pages.filter(\.isLandscape).count * 2 > pages.count
    }
}

/// Fehler der Analyse-Pipeline.
enum AnalysisError: LocalizedError {
    case unreadable(String)
    case unsupported(String)
    case toolFailed(String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let name): "„\(name)“ konnte nicht gelesen werden."
        case .unsupported(let name): "„\(name)“ hat ein nicht unterstütztes Format."
        case .toolFailed(let detail): "Interner Fehler beim Entpacken: \(detail)"
        }
    }
}

/// Liefert die Rohzeilen eines Dokuments eines bestimmten Typs.
protocol TextExtracting: Sendable {
    func extract(from url: URL) throws -> ExtractedDocument
}
