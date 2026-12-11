import Foundation
import Testing
@testable import UniSheets

/// Spiegelt `windows/tests/sniff.test.ts` (Dateien ohne Endung werden am Inhalt erkannt).
@Suite("Dateityp am Inhalt")
struct FileTypeSniffTests {
    @Test func sniffsMagicBytes() {
        #expect(DocumentFileType.sniff(Data("%PDF-1.7\n".utf8)) == .pdf)
        #expect(DocumentFileType.sniff(Data([0x89, 0x50, 0x4e, 0x47, 0, 0])) == .image)
        #expect(DocumentFileType.sniff(Data([0xff, 0xd8, 0xff, 0xe0])) == .image)
        #expect(DocumentFileType.sniff(Data([0x50, 0x4b, 3, 4]) + Data("[Content_Types].xml ppt/slides/slide1.xml".utf8)) == .pptx)
        #expect(DocumentFileType.sniff(Data([0x50, 0x4b, 3, 4]) + Data("word/document.xml".utf8)) == .docx)
        #expect(DocumentFileType.sniff(Data("just some text".utf8)) == nil)
    }

    @Test func extensionlessFilesAreDocumentsButTextFilesAreNot() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "us-sniff-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("%PDF-1.4\n".utf8).write(to: dir.appending(path: "Vorlesung 1"))
        try Data("kein Dokument".utf8).write(to: dir.appending(path: "Notiz"))
        try Data("%PDF-1.4 falsch benannt".utf8).write(to: dir.appending(path: "x.txt"))
        #expect(DocumentFileType.from(url: dir.appending(path: "Vorlesung 1")) == .pdf)
        #expect(DocumentFileType.from(url: dir.appending(path: "Notiz")) == nil)
        #expect(DocumentFileType.from(url: dir.appending(path: "x.txt")) == nil)
    }
}
