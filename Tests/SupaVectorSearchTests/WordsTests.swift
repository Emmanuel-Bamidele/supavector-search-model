import Foundation
import Testing

@testable import SupaVectorSearch

struct WordsTests {
    private let texts = Words([
        Passage(source: "lease.txt", text: "The notice period for termination by the tenant is three months."),
        Passage(source: "lease.txt", text: "Rent is due on the third working day. Late rent is charged with interest, and rent in arrears leads to a notice."),
        Passage(source: "menu.txt", text: "The café serves soup at noon."),
        Passage(source: "cases.txt", text: "Case QX-7741 was closed in spring without a result."),
    ])

    @Test func wordsLoseCaseAccentsAndEndings() {
        #expect(Words.terms("Notices of the Companies") == ["notic", "of", "the", "company"])
        #expect(Words.terms("notice") == ["notic"] && Words.terms("Café, renting") == ["cafe", "rent"])
        #expect(Words.terms("QX-7741 costs 1,500") == ["qx", "7741", "cost", "1", "500"])
    }

    @Test func theBestComesFirst() {
        #expect(texts.best("What is the notice period?") == [0, 1])
        #expect(texts.best("When is the rent due?") == [1])
        #expect(texts.best("Where is the cafe?") == [2])
        #expect(texts.best("qx 7741", count: 1) == [3])
        // The name of the file is read too.
        #expect(texts.best("the menu") == [2])
    }

    @Test func nothingIsFoundWithoutItsWords() {
        #expect(texts.best("When does the rocket start?").isEmpty)
        // Words that every text has say nothing.
        #expect(texts.best("What is it that we have?").isEmpty && texts.best("").isEmpty)
        #expect(texts.best("notice", count: 0).isEmpty && Words([]).best("notice").isEmpty)
    }

    @Test func equalPassagesStayInTheirOrder() {
        let same = Words(Array(repeating: Passage(text: "Rent is due on the third day."), count: 4))
        #expect(same.best("rent") == [0, 1, 2, 3])
    }
}

struct PassageTests {
    @Test func passagesKnowTheirLineAndPage() {
        let found = Passage.passages(of: "[Page 1]\nFirst line here.\nSecond line.\n[Page 2]\nThird.", source: "a.pdf")
        #expect(found == [
            Passage(source: "a.pdf", line: 2, page: 1, text: "First line here.\nSecond line."),
            Passage(source: "a.pdf", line: 5, page: 2, text: "Third."),
        ])
        #expect(Passage.passages(of: " \n\n ").isEmpty)
    }

    @Test func aPassageHasAbout120Words() {
        let line = Array(repeating: "word", count: 10).joined(separator: " ")
        let found = Passage.passages(of: Array(repeating: line, count: 30).joined(separator: "\n"))
        #expect(found.map(\.line) == [1, 13, 25] && found[0].text.split(whereSeparator: \.isWhitespace).count == 120)
        // A paragraph ends a passage that is long enough.
        let two = Passage.passages(of: Array(repeating: line, count: 7).joined(separator: "\n") + "\n\n" + line)
        #expect(two.map(\.line) == [1, 9])
    }

    @Test func oneLineCanBeAWholeChapter() {
        let found = Passage.passages(of: Array(repeating: "word", count: 400).joined(separator: " "))
        #expect(found.map { $0.text.split(separator: " ").count } == [160, 160, 80] && found.allSatisfy { $0.line == 1 })
    }
}
