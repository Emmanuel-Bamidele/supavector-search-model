import Foundation

/// A piece of a text, of about 120 words, and the place where it stands.
public struct Passage: Hashable, Sendable {
    /// Where the text is from, such as the name of a file. The search by words reads it too.
    public var source: String
    /// The first line, counted from 1.
    public var line: Int
    public var page: Int?
    public var text: String

    public init(source: String = "", line: Int = 1, page: Int? = nil, text: String) {
        (self.source, self.line, self.page, self.text) = (source, line, page, text)
    }

    /// Cuts a text into passages of about 120 words, at the ends of lines. A line that reads `[Page 7]` starts page 7,
    /// for texts that were taken out of a PDF page by page.
    public static func passages(of text: String, source: String = "") -> [Passage] {
        var out: [Passage] = []
        var lines: [Substring] = []
        var (words, first, page) = (0, 1, Int?.none)
        func close(next: Int) {
            let all = lines.joined(separator: "\n")
            if !all.allSatisfy(\.isWhitespace) { out.append(.init(source: source, line: first, page: page, text: all)) }
            (lines, words, first) = ([], 0, next)
        }
        for (at, line) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            if let number = line.wholeMatch(of: /\[Page (\d+)\]/).flatMap({ Int($0.1) }) {
                close(next: at + 2)
                page = number
                continue
            }
            // One line can be a whole chapter.
            var rest = line.split(separator: " ", omittingEmptySubsequences: false)[...]
            repeat {
                let part = rest.prefix(160)
                rest = rest.dropFirst(160)
                lines.append(part.joined(separator: " ")[...])
                words += part.count
                if words >= 120 || (words >= 60 && line.allSatisfy(\.isWhitespace)) {
                    close(next: rest.isEmpty ? at + 2 : at + 1)
                }
            } while !rest.isEmpty
        }
        close(next: 0)
        return out
    }
}
