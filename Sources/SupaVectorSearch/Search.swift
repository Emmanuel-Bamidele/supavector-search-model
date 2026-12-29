import Foundation

/// Finds the passages that answer a question, by meaning and by words together. Meaning finds what is said in other
/// words. Words find names and numbers, which a model does not tell apart well.
public struct Search: Sendable {
    /// nil searches by words alone.
    public var meaning: Meaning?

    /// Unless told otherwise, the model is all-MiniLM-L6-v2 in Ollama on this Mac.
    public init(meaning: Meaning? = Meaning()) { self.meaning = meaning }

    /// The passages that fit a question best: the nearest in meaning and the best by words take turns, and the first
    /// is one by meaning. If the model cannot be asked, the search goes on by words alone.
    public func find(_ question: String, in texts: Words, byMeaning: Int = 5, byWords: Int = 5) async -> [Passage] {
        await places(of: question, in: texts, byMeaning: byMeaning, byWords: byWords).map { texts.passages[$0] }
    }

    /// The same for texts of any kind, such as products, notes, messages or records. Each text is one thing to find,
    /// however long it is. Gives the places of the best ones in the list, the best first.
    public func find(_ question: String, among texts: [String], byMeaning: Int = 5, byWords: Int = 5) async -> [Int] {
        await places(of: question, in: Words(texts.map { Passage(text: $0) }), byMeaning: byMeaning, byWords: byWords)
    }

    /// The same as places in `texts.passages`.
    public func places(of question: String, in texts: Words, byMeaning: Int = 5, byWords: Int = 5) async -> [Int] {
        let words = texts.best(question, count: byWords)
        var meant: [Int] = []
        if let meaning, byMeaning > 0, question.contains(where: \.isLetter) {
            meant = await meaning.best([String(question.prefix(600))], in: texts.passages, count: byMeaning) ?? []
        }
        var best: [Int] = []
        for at in 0..<max(words.count, meant.count) {
            for one in [at < meant.count ? meant[at] : nil, at < words.count ? words[at] : nil] {
                if let one, !best.contains(one) { best.append(one) }
            }
        }
        return best
    }

    /// The same for files and folders, which are read anew each time: PDF, Word, RTF, HTML and plain text. Throws if
    /// one of them is not there or cannot be read.
    public func find(_ question: String, in files: [URL], byMeaning: Int = 5, byWords: Int = 5) async throws -> [Passage] {
        await find(question, in: Words(try Passage.passages(in: files)), byMeaning: byMeaning, byWords: byWords)
    }

    /// The same for passages that are searched once. For more questions about the same texts, make `Words` of them
    /// once and search in that.
    public func find(_ question: String, in passages: [Passage], byMeaning: Int = 5, byWords: Int = 5) async -> [Passage] {
        await find(question, in: Words(passages), byMeaning: byMeaning, byWords: byWords)
    }
}
