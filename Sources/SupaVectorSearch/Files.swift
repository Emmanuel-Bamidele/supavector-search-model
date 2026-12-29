import AppKit
import Foundation
import PDFKit

extension Passage {
    /// Larger files in a folder are passed over: they are rarely something to read.
    private static let mostBytes = 20_000_000, mostText = 5_000_000

    /// The passages of files: PDF, Word, RTF, OpenDocument, HTML, and everything that is plain text, such as
    /// Markdown, notes and code. A folder stands for all files in it and in the folders inside of it; there, hidden
    /// files, very large ones and those without text are passed over. `source` of a passage is the name of its file,
    /// for a folder with the folders on the way.
    public static func passages(in files: [URL]) throws -> [Passage] {
        var out: [Passage] = []
        for file in files {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder) else {
                throw Meaning.Trouble("“\(file.lastPathComponent)” is not there.")
            }
            guard isFolder.boolValue else {
                out += passages(of: try text(of: file), source: file.lastPathComponent)
                continue
            }
            let folder = file.resolvingSymlinksInPath()
            let inside = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
            var all: [URL] = []
            while let one = inside?.nextObject() as? URL { all.append(one) }
            // In a fixed order, so that the same folder gives the same passages every time.
            for one in all.sorted(by: { $0.path < $1.path }) {
                guard let values = try? one.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
                    values.fileSize ?? 0 < mostBytes, let text = try? text(of: one), text.utf8.count < mostText
                else { continue }
                let name = one.resolvingSymlinksInPath().pathComponents.dropFirst(folder.pathComponents.count).joined(separator: "/")
                out += passages(of: text, source: name)
            }
        }
        return out
    }

    /// The text of a file. In that of a PDF, a line `[Page 7]` stands before page 7, so that passages know their page.
    public static func text(of file: URL) throws -> String {
        let name = file.lastPathComponent
        let kinds: [String: NSAttributedString.DocumentType] = ["docx": .officeOpenXML, "doc": .docFormat, "rtf": .rtf, "odt": .openDocument]
        switch file.pathExtension.lowercased() {
        case "pdf":
            guard let pdf = PDFDocument(url: file), !pdf.isLocked else { throw Meaning.Trouble("“\(name)” cannot be read: it is no PDF, or it is locked.") }
            return (0..<pdf.pageCount).map { "[Page \($0 + 1)]\n" + (pdf.page(at: $0)?.string ?? "") }.joined(separator: "\n")
        case let kind where kinds[kind] != nil:
            guard let read = try? NSAttributedString(url: file, options: [.documentType: kinds[kind]!], documentAttributes: nil) else {
                throw Meaning.Trouble("“\(name)” cannot be read.")
            }
            return read.string
        case "html", "htm":
            return plain(html: try plain(file))
        default:
            return try plain(file)
        }
    }

    private static func plain(_ file: URL) throws -> String {
        guard let data = try? Data(contentsOf: file) else { throw Meaning.Trouble("“\(file.lastPathComponent)” cannot be read.") }
        // Pictures, programs and the like.
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else { throw Meaning.Trouble("“\(file.lastPathComponent)” has no text.") }
        return text
    }

    /// What a page of the web says, without what makes it look as it does.
    static func plain(html: String) -> String {
        var text = html.replacing(/(?is)<(script|style|head)\b.*?<\/\1\s*>|<!--.*?-->/, with: " ")
        text = text.replacing(/\s+/, with: " ")
        text = text.replacing(/(?i)<br\s*\/?>/, with: "\n")
        text = text.replacing(/(?i)<\/(p|div|li|tr|h[1-6]|section|article|blockquote|pre|table|ul|ol)\s*>/, with: "\n\n")
        text = text.replacing(/<[^>]*>/, with: "")
        for (name, sign) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: name, with: sign)
        }
        text = text.replacing(/&#(\d+);/) { UInt32($0.1).flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? "" }
        return text.replacing(/\x20*\n\s*\n\s*/, with: "\n\n").replacing(/\x20*\n\x20*/, with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
