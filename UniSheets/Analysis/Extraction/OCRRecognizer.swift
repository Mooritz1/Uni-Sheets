import CoreGraphics
import Foundation
import ImageIO
import Vision

/// On-Device-Texterkennung über Vision (`VNRecognizeTextRequest`). Läuft komplett offline.
///
/// Vision liefert einzelne Textblöcke (bei Tabellen oft pro Zelle). `recognize` setzt sie zu
/// Zeilen in Lesereihenfolge zusammen: Blöcke mit überlappender vertikaler Lage bilden eine Zeile
/// und werden von links nach rechts verbunden. So bleiben Zeilen eines Prüfungsplans
/// („Regelungstechnik | 12.02.2027 | 10:00 | HS 1“) zusammen.
struct OCRRecognizer: Sendable {
    var languages: [String] = ["de-DE", "en-US"]
    /// Mindest-Konfidenz eines erkannten Blocks.
    var minimumConfidence: Float = 0.3

    struct Fragment: Sendable, Hashable {
        var text: String
        /// Normierte Koordinaten (0…1), Ursprung unten links (Vision-Konvention).
        var minX: Double, minY: Double, maxX: Double, maxY: Double
        var height: Double { maxY - minY }
        var midY: Double { (minY + maxY) / 2 }
    }

    /// - Parameter pointsPerPixel: Umrechnung Bildpunkte → pt (gerenderte PDF-Seite: `1 / scale`,
    ///   freie Bilder: 0,5 ≈ 144 dpi). Damit sind OCR-Schriftgrößen mit PDFKit-Größen vergleichbar.
    func recognize(cgImage: CGImage, pointsPerPixel: Double = 0.5) throws -> [TextLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = languages
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try Self.perform(handler, request)
        let fragments: [Fragment] = (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first,
                  candidate.confidence >= minimumConfidence else { return nil }
            let box = observation.boundingBox
            return Fragment(text: candidate.string, minX: box.minX, minY: box.minY, maxX: box.maxX, maxY: box.maxY)
        }
        return Self.assembleLines(fragments, imageHeight: Double(cgImage.height), pointsPerPixel: pointsPerPixel)
    }

    /// Höchstdauer für eine Seite/ein Bild. Vision hing in seltenen Fällen ohne Ende (2026-12-07); danach wird
    /// die Seite ohne Text übersprungen, statt die ganze Analyse zu blockieren.
    static let timeout: TimeInterval = 90

    private final class Outcome: @unchecked Sendable { var error: Error? }

    private static func perform(_ handler: VNImageRequestHandler, _ request: VNRequest) throws {
        let outcome = Outcome()
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) let h = handler
        nonisolated(unsafe) let r = request
        DispatchQueue.global(qos: .utility).async {
            do { try h.perform([r]) } catch { outcome.error = error }
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            request.cancel()
            throw AnalysisError.unreadable("OCR-Zeitüberschreitung")
        }
        if let error = outcome.error { throw error }
    }

    func recognize(imageAt url: URL) throws -> [TextLine] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw AnalysisError.unreadable(url.lastPathComponent) }
        return try recognize(cgImage: image)
    }

    /// Gruppiert Fragmente zu Zeilen (oben → unten, links → rechts).
    /// `fontSize` ist eine Näherung aus der Zeilenhöhe (Vision-Boxen sind ≈ 1,15 × Schriftgröße);
    /// wichtig ist vor allem das Verhältnis zwischen Zeilen derselben Seite.
    static func assembleLines(_ fragments: [Fragment], imageHeight: Double, pointsPerPixel: Double = 0.5) -> [TextLine] {
        let sorted = fragments.sorted { $0.midY > $1.midY }
        var rows: [[Fragment]] = []
        for fragment in sorted {
            if let last = rows.last, let anchor = last.first,
               abs(anchor.midY - fragment.midY) < min(anchor.height, fragment.height) * 0.6 {
                rows[rows.count - 1].append(fragment)
            } else {
                rows.append([fragment])
            }
        }
        return rows.map { row in
            let ordered = row.sorted { $0.minX < $1.minX }
            // Große horizontale Lücken (Tabellenspalten) als „  “ markieren.
            var text = ""
            var previousMaxX: Double?
            for fragment in ordered {
                if let previous = previousMaxX {
                    text += (fragment.minX - previous) > 0.04 ? "  " : " "
                }
                text += fragment.text
                previousMaxX = fragment.maxX
            }
            let height = ordered.map(\.height).max() ?? 0
            let points = height * imageHeight * pointsPerPixel / 1.15
            return TextLine(text: text, fontSize: max(1, (points * 2).rounded() / 2), isBold: false)
        }
    }
}
