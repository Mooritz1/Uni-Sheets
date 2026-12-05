import PDFKit
import SwiftUI

/// SwiftUI-Wrapper um `PDFView`. Springt zu `pageIndex`, sobald er sich ändert.
struct PDFKitView: NSViewRepresentable {
    let url: URL
    var pageIndex: Int?

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = .clear
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url {
            view.document = PDFDocument(url: url)
            context.coordinator.lastPage = nil
        }
        if let pageIndex, pageIndex != context.coordinator.lastPage,
           let page = view.document?.page(at: pageIndex) {
            view.go(to: page)
            context.coordinator.lastPage = pageIndex
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var lastPage: Int?
    }
}
