import PDFKit
import SwiftUI

/// Sprungauftrag an den PDF-Viewer. `token` ändert sich bei jedem Klick, damit auch ein zweiter Klick
/// auf dasselbe Thema (nach eigenem Scrollen) wieder zur Seite springt.
struct PageJump: Equatable, Sendable {
    var pageIndex: Int
    var token: Int
}

/// SwiftUI-Wrapper um `PDFView`. Springt bei jedem neuen `jump` zur Seite und meldet die
/// sichtbare Seite beim Scrollen über `onPageChange` zurück.
struct PDFKitView: NSViewRepresentable {
    let url: URL
    var jump: PageJump?
    var onPageChange: ((Int) -> Void)?

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = .clear
        context.coordinator.observe(view)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onPageChange = onPageChange
        if view.document?.documentURL != url {
            coordinator.isLoading = true
            view.document = PDFDocument(url: url)
            coordinator.lastToken = nil
            coordinator.isLoading = false
        }
        if let jump, jump.token != coordinator.lastToken {
            coordinator.lastToken = jump.token
            if let document = view.document, document.pageCount > 0 {
                let index = min(max(0, jump.pageIndex), document.pageCount - 1)
                if let page = document.page(at: index) {
                    // Nach dem Laden eines neuen Dokuments ist das Layout erst im nächsten Runloop fertig.
                    DispatchQueue.main.async { view.go(to: page) }
                }
            }
        }
    }

    static func dismantleNSView(_ view: PDFView, coordinator: Coordinator) {
        coordinator.stopObserving()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator: NSObject {
        var lastToken: Int?
        var isLoading = false
        var onPageChange: ((Int) -> Void)?
        private var observer: NSObjectProtocol?

        func observe(_ view: PDFView) {
            observer = NotificationCenter.default.addObserver(
                forName: .PDFViewPageChanged, object: view, queue: .main
            ) { [weak self, weak view] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.isLoading, let view,
                          let page = view.currentPage, let document = view.document else { return }
                    self.onPageChange?(document.index(for: page))
                }
            }
        }

        func stopObserving() {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
        }
    }
}
