import AppKit
import CoreText
import Foundation
import Testing

@testable import SupaVectorSearch

struct FilesTests {
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "supavector-search-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder.appending(path: "rules/more"), withIntermediateDirectories: true)
    }

    private func write(_ text: String, to name: String) throws -> URL {
        let file = folder.appending(path: name)
        try Data(text.utf8).write(to: file)
        return file
    }

    private func write(_ text: String, to name: String, as kind: NSAttributedString.DocumentType) throws -> URL {
        let all = NSAttributedString(string: text)
        let file = folder.appending(path: name)
        try all.data(from: NSRange(location: 0, length: all.length), documentAttributes: [.documentType: kind]).write(to: file)
        return file
    }

    @Test func aFolderIsReadWithItsFolders() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try write("Rent is due on the third day.", to: "rules/lease.txt")
        _ = try write("# House\n\nAnimals may be kept with written consent only.", to: "rules/more/house.md")
        _ = try write("A secret that nobody is to read.", to: "rules/.hidden.txt")
        try Data([0x89, 0x50, 0x00, 0x01, 0xFF]).write(to: folder.appending(path: "rules/picture.png"))
        let found = try Passage.passages(in: [folder.appending(path: "rules")])
        #expect(found.map(\.source) == ["lease.txt", "more/house.md"])
        #expect(found[1].text.contains("written consent") && found[1].line == 1)
        // A file that was named and cannot be read is said, and not passed over.
        #expect(throws: Meaning.Trouble("“picture.png” has no text.")) { try Passage.passages(in: [folder.appending(path: "rules/picture.png")]) }
        #expect(throws: Meaning.Trouble("“gone.txt” is not there.")) { try Passage.passages(in: [folder.appending(path: "gone.txt")]) }
    }

    @Test func wordFilesAndTheLikeAreRead() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = "Parental leave\n14 weeks are granted with full salary."
        for (name, kind) in [("a.docx", NSAttributedString.DocumentType.officeOpenXML), ("a.rtf", .rtf), ("a.doc", .docFormat), ("a.odt", .openDocument)] {
            let found = try Passage.passages(in: [try write(text, to: name, as: kind)])
            #expect(found.count == 1 && found[0].source == name && found[0].text.contains("14 weeks are granted"), "\(name)")
        }
        #expect(throws: Meaning.Trouble.self) { try Passage.text(of: try write("no Word file", to: "b.docx")) }
    }

    @Test func aPDFKeepsItsPages() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "handbook.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let pdf = try #require(CGContext(file as CFURL, mediaBox: &box, nil))
        for text in ["The garden was planted with lavender.", "Parental leave: 14 weeks are granted."] {
            pdf.beginPDFPage(nil)
            pdf.textPosition = CGPoint(x: 72, y: 700)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12)])), pdf)
            pdf.endPDFPage()
        }
        pdf.closePDF()
        let found = try Passage.passages(in: [file])
        #expect(found.map(\.page) == [1, 2] && found[1].text.contains("14 weeks are granted") && found[1].source == "handbook.pdf")
        #expect(throws: Meaning.Trouble.self) { try Passage.text(of: try write("no PDF", to: "b.pdf")) }
    }

    @Test func aWebPageLosesItsMarks() throws {
        let page = """
            <html><head><title>Rules</title><style>p { color: red }</style></head>
            <body><!-- a note --><h1>House &amp; garden</h1>
            <p>Animals may be kept with <b>written</b>
            consent only.</p><script>var a = "<p>no</p>"</script>
            <ul><li>Rent is due on the third day</li><li>Quiet from 22:00<br>to 06:00 &#8211; always</li></ul></body></html>
            """
        #expect(Passage.plain(html: page) == "House & garden\n\nAnimals may be kept with written consent only.\n\nRent is due on the third day\n\nQuiet from 22:00\nto 06:00 – always")
    }

    @Test func filesAreSearched() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try write("Rent is due on the third day.\n\nAnimals may be kept with written consent only.", to: "lease.txt")
        let found = try await Search(meaning: nil).find("When is the rent due?", in: [file])
        #expect(found.count == 1 && found[0].source == "lease.txt")
    }
}
