import Foundation
import PDFKit
import Testing
@testable import UniSheets

@Suite("Viewer-Ergänzungen: Titel, Abschnitte, Lesezeichen, Markierungen")
struct AnnotationTests {
    // MARK: Hilfen

    private func topic(_ title: String, level: Int = 0, doc: UUID, page: Int, end: Int, subs: [Topic] = []) -> Topic {
        Topic(title: title, level: level, documentID: doc, pageIndex: page, keyPoints: [], subtopics: subs, endPageIndex: end)
    }

    private func index(topics: (UUID) -> [Topic]) -> ModuleIndex {
        let id = UUID()
        let doc = IndexedDocument(id: id, relativePath: "VL1.pdf", fileType: .pdf,
                                  fingerprint: FileFingerprint(size: 1, modifiedAt: Date(timeIntervalSince1970: 0)),
                                  pageCount: 20, title: "VL1", usedOCR: false, keywords: [], topics: topics(id),
                                  analyzedAt: Date(timeIntervalSince1970: 0))
        var value = ModuleIndex(moduleNodeID: UUID(), mode: .structured)
        value.documents = [doc]
        return value
    }

    private func base() -> ModuleIndex {
        index { id in
            [topic("Einleitung", doc: id, page: 0, end: 4, subs: [topic("Motivation", level: 1, doc: id, page: 1, end: 2)]),
             topic("Grundlagen", doc: id, page: 5, end: 12)]
        }
    }

    private func annotations(_ change: (inout DocAnnotations) -> Void) -> ModuleAnnotations {
        ModuleAnnotations(moduleNodeID: UUID()).updating("VL1.pdf", change)
    }

    // MARK: Themen

    @Test("Ohne Ergänzungen bleibt der Index unverändert")
    func untouched() {
        let value = base()
        #expect(AnnotationLogic.apply(ModuleAnnotations(moduleNodeID: UUID()), to: value) == value)
    }

    @Test("Umbenennen betrifft nur die Anzeige")
    func rename() {
        let value = base()
        let a = annotations { $0.topicTitles[AnnotationLogic.topicKey(pageIndex: 5, title: "Grundlagen")] = "Physik-Grundlagen" }
        let applied = AnnotationLogic.apply(a, to: value)
        #expect(applied.documents[0].topics[1].title == "Physik-Grundlagen")
        #expect(value.documents[0].topics[1].title == "Grundlagen")
    }

    @Test("Ausgeblendete Themen verschwinden, Unterthemen rücken nach")
    func hide() {
        let a = annotations { $0.hiddenTopics = ["0|Einleitung"] }
        let titles = AnnotationLogic.apply(a, to: base()).documents[0].topics.map(\.title)
        #expect(titles == ["Motivation", "Grundlagen"])
    }

    @Test("Eigene Abschnitte ordnen sich automatisch ins passende Thema ein")
    func customAuto() {
        let a = annotations { $0.customTopics = [CustomTopic(id: UUID().uuidString.lowercased(), title: "Beispiel", pageIndex: 3)] }
        let topics = AnnotationLogic.apply(a, to: base()).documents[0].topics
        #expect(topics[0].subtopics.map(\.title) == ["Motivation", "Beispiel"])
        #expect(topics[0].subtopics[1].level == 1)
        #expect(topics[0].subtopics[1].endPageIndex == 4)
    }

    @Test("Oberste Abschnitte werden nach Seite sortiert, Ende bis zum Dokumentende")
    func customTopLevel() {
        let a = annotations {
            $0.customTopics = [CustomTopic(id: UUID().uuidString.lowercased(), title: "Anhang", pageIndex: 15, parent: .topLevel),
                               CustomTopic(id: UUID().uuidString.lowercased(), title: "Mitte", pageIndex: 3, parent: .topLevel)]
        }
        let topics = AnnotationLogic.apply(a, to: base()).documents[0].topics
        #expect(topics.map(\.title) == ["Einleitung", "Mitte", "Grundlagen", "Anhang"])
        #expect(topics[3].endPageIndex == 19)
    }

    @Test("Datei ohne erkannte Themen bekommt eigene Kapitel")
    func customOnly() {
        let value = index { _ in [] }
        let a = annotations {
            $0.customTopics = [CustomTopic(id: UUID().uuidString.lowercased(), title: "Kapitel A", pageIndex: 0),
                               CustomTopic(id: UUID().uuidString.lowercased(), title: "Kapitel B", pageIndex: 7)]
        }
        let topics = AnnotationLogic.apply(a, to: value).documents[0].topics
        #expect(topics.map(\.title) == ["Kapitel A", "Kapitel B"])
        #expect(topics.map(\.endPageIndex) == [6, 19])
    }

    // MARK: JSON, Sammeln, Geometrie

    @Test("Gleiches JSON wie die Windows-App (inkl. null-Elternschlüssel)")
    func jsonCompatibility() throws {
        let json = """
        {"schemaVersion":1,"moduleNodeID":"abc","documents":{"a.pdf":{
          "customTopics":[{"id":"c1","title":"X","pageIndex":2,"parentKey":null},{"id":"c2","title":"Y","pageIndex":3},{"id":"c3","title":"Z","pageIndex":4,"parentKey":"1|Foo"}],
          "bookmarks":[{"id":"b","pageIndex":1,"title":"t","createdAt":"2026-12-09T10:00:00.123Z"}],
          "marks":[{"id":"m","pageIndex":0,"kind":"highlight","color":"yellow","rects":[{"x":0.1,"y":0.1,"w":0.2,"h":0.02}],"createdAt":"2026-12-09T10:00:00.123Z"}]
        }}}
        """
        let value = try JSONDecoder().decode(ModuleAnnotations.self, from: Data(json.utf8))
        let d = value.doc("a.pdf")
        #expect(d.customTopics.map(\.parent) == [.topLevel, .auto, .key("1|Foo")])
        #expect(d.comments.isEmpty && d.handnotes.isEmpty)
        let round = try JSONDecoder().decode(ModuleAnnotations.self, from: JSONEncoder().encode(value))
        #expect(round == value)
        let encoded = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        #expect(encoded.contains("\"parentKey\":null"))
    }

    @Test("Leere Dokumente werden entfernt")
    func emptyRemoved() {
        var a = annotations { $0.hiddenTopics = ["x"] }
        #expect(a.documents.keys.sorted() == ["VL1.pdf"])
        a = a.updating("VL1.pdf") { $0.hiddenTopics = [] }
        #expect(a.documents.isEmpty)
    }

    @Test("Zählen und Sammeln")
    func collect() {
        let a = annotations { d in
            d.bookmarks = [AnnotationBookmark(id: "b1", pageIndex: 4, title: "Wichtig", note: nil, color: nil, markID: nil, createdAt: "2026-01-02")]
            d.marks = [AnnotationMark(id: "m1", pageIndex: 2, kind: .highlight, color: .yellow, rects: [NRect(x: 0.1, y: 0.1, w: 0.3, h: 0.02)],
                                      points: nil, width: nil, text: "Definition", createdAt: "2026-01-01"),
                       AnnotationMark(id: "m2", pageIndex: 2, kind: .pen, color: .red, rects: nil, points: [[0, 0], [1, 1]],
                                      width: nil, text: nil, createdAt: "2026-01-01")]
            d.comments = [AnnotationComment(id: "c1", pageIndex: 9, x: 0.5, y: 0.5, text: "Nachfragen", rects: nil, markID: nil, createdAt: "2026-01-03")]
            d.handnotes = [Handnote(id: "h1", title: "Mitschrift 1", fileName: "h.png", kind: .image, pageIndex: 4, markID: nil, createdAt: "2026-01-04")]
        }
        let counts = AnnotationLogic.counts(in: a.doc("VL1.pdf"), pages: 2...4)
        #expect(counts == AnnotationLogic.Counts(bookmarks: 1, marks: 2, comments: 0, handnotes: 1))
        let items = AnnotationLogic.collect(a)
        #expect(items.map(\.kind) == [.highlight, .bookmark, .handnote, .comment])
        #expect(items[0].title == "Definition")
    }

    @Test("Rechtecke einer Zeile werden zusammengefasst")
    func merge() {
        let merged = AnnotationLogic.mergeRects([NRect(x: 0.1, y: 0.1, w: 0.1, h: 0.02), NRect(x: 0.205, y: 0.101, w: 0.1, h: 0.02),
                                                 NRect(x: 0.1, y: 0.2, w: 0.2, h: 0.02)])
        #expect(merged.count == 2)
        #expect(abs(merged[0].w - 0.205) < 0.01)
    }

    @Test("Treffer auf Markierung und Strich")
    func hit() {
        let highlight = AnnotationMark(id: "a", pageIndex: 0, kind: .highlight, color: .yellow, rects: [NRect(x: 0.1, y: 0.1, w: 0.3, h: 0.02)],
                                       points: nil, width: nil, text: nil, createdAt: "")
        #expect(AnnotationLogic.hit(highlight, x: 0.2, y: 0.11))
        #expect(!AnnotationLogic.hit(highlight, x: 0.2, y: 0.3))
        let pen = AnnotationMark(id: "b", pageIndex: 0, kind: .pen, color: .red, rects: nil, points: [[0.1, 0.1], [0.5, 0.1]],
                                 width: 0.004, text: nil, createdAt: "")
        #expect(AnnotationLogic.hit(pen, x: 0.3, y: 0.105))
        #expect(!AnnotationLogic.hit(pen, x: 0.3, y: 0.2))
    }

    @Test("Striche ausdünnen, Mitschrift-Typen erkennen")
    func misc() {
        #expect(AnnotationLogic.simplify([[0, 0], [0.0001, 0], [0.5, 0.5]]) == [[0, 0], [0.5, 0.5]])
        #expect(AnnotationLogic.handnoteKind(for: "Scan.JPG") == .image)
        #expect(AnnotationLogic.handnoteKind(for: "n.pdf") == .pdf)
        #expect(AnnotationLogic.handnoteKind(for: "n.docx") == nil)
    }

    @Test("Zeitstempel im Format von Date.toISOString()")
    func timestamp() {
        let s = AnnotationLogic.nowISO()
        #expect(s.hasSuffix("Z") && s.contains(".") && s.count == 24)
    }

    @Test("Seitenleisten-Zeilen zeigen Lesezeichen im Seitenbereich")
    func decorate() {
        let value = base()
        let a = annotations { d in
            d.bookmarks = [AnnotationBookmark(id: "b", pageIndex: 7, title: "t", note: nil, color: nil, markID: nil, createdAt: "")]
        }
        let sections = ModuleOutline.decorate(ModuleOutline.sections(for: value), index: value, annotations: a)
        let rows = ModuleOutline.flatten(sections)
        #expect(rows.first { $0.title == "Grundlagen" }?.bookmarkCount == 1)
        #expect(rows.first { $0.title == "Einleitung" }?.bookmarkCount == 0)
    }

    // MARK: Anzeigemodi (Füllen / Ganze Seite)

    @Test("Gespeicherter Anzeigemodus: unbekannt oder leer ergibt Füllen")
    func viewerFitStoredValue() {
        #expect(ViewerFit.stored("page") == .page)
        #expect(ViewerFit.stored("width") == .width)
        #expect(ViewerFit.stored(nil) == .width)
        #expect(ViewerFit.stored("quatsch") == .width)
        #expect(ViewerFit.allCases.map(\.label) == ["Füllen", "Ganze Seite"])
    }

    /// Sichert die Annahme hinter „Ganze Seite“: PDFKit passt im Einzelseitenmodus die ganze Seite in den Rahmen ein.
    @MainActor @Test("Ganze Seite passt in den Rahmen, Hoch- und Querformat", arguments: [CGSize(width: 595, height: 842), CGSize(width: 960, height: 540)])
    func wholePageFitsTheFrame(size: CGSize) throws {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        let consumer = try #require(CGDataConsumer(data: data))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        for _ in 0..<3 { context.beginPDFPage(nil); context.endPDFPage() }
        context.closePDF()
        let view = PDFView(frame: CGRect(x: 0, y: 0, width: 900, height: 600))
        view.document = PDFDocument(data: data as Data)
        view.displayMode = .singlePage
        view.autoScales = true
        view.layoutDocumentView()
        let page = try #require(view.currentPage)
        let shown = view.convert(page.bounds(for: view.displayBox), from: page)
        #expect(shown.height <= 601 && shown.width <= 901)
        #expect(shown.height > 400 || shown.width > 700)
        view.goToNextPage(nil)
        #expect(view.currentPage?.label == "2")
    }
}
