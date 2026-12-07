import Foundation
import Testing
@testable import UniSheets

@Suite("Nummerierung & Sammlung")
struct NumberingTests {
    @Test("Titel bekommen ihre Nummer, ohne sie zu verdoppeln")
    func numberedTitles() {
        #expect(ModuleOutline.numbered("Sensorik", number: 3) == "3. Sensorik")
        #expect(ModuleOutline.numbered("3. Sensorik", number: 3) == "3. Sensorik")
        #expect(ModuleOutline.numbered("Sensorik", number: nil) == "Sensorik")
    }

    @Test("Inhaltsverzeichnis und Export enthalten Kapitel und Formelsammlung")
    func collectionExport() {
        let guide = StudyGuide(moduleName: "Physik", overview: "", lectureCount: 0, practiceCount: 0, examCount: 0,
                               chapters: [StudyGuide.Chapter(id: UUID(), number: 2, title: "Wärme", kind: nil, documents: [])],
                               formulas: [], glossary: [], focus: [], practice: [], hints: [], flashcards: [])
        #expect(guide.contents.first?.title == "2. Wärme")
        let md = StudyGuideExport.collectionMarkdown(guide)
        #expect(md.contains("### 2. Wärme"))
        #expect(md.contains("## Formelsammlung"))
    }
}
