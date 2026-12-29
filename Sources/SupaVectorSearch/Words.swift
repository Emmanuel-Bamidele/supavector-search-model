import Foundation

/// Finds passages by their words (BM25, the method of most search engines). Names, numbers and rare words are found
/// this way, and it needs no model. The passages are read once, so many questions can be asked of them.
public struct Words: Sendable {
    public let passages: [Passage]

    private struct Place: Sendable {
        var passage: Int
        var count: Int
    }
    /// Where each word stands, and how often.
    private let places: [String: [Place]]
    private let lengths: [Int]
    private let usual: Double

    public init(_ passages: [Passage]) {
        var places: [String: [Place]] = [:]
        var lengths: [Int] = []
        lengths.reserveCapacity(passages.count)
        for (at, passage) in passages.enumerated() {
            let all = Self.terms(passage.source + " " + passage.text)
            var counts: [String: Int] = [:]
            for one in all where !Self.common.contains(one) { counts[one, default: 0] += 1 }
            for (term, count) in counts { places[term, default: []].append(Place(passage: at, count: count)) }
            lengths.append(all.count)
        }
        self.passages = passages
        self.places = places
        self.lengths = lengths
        usual = passages.isEmpty ? 1 : max(1, Double(lengths.reduce(0, +)) / Double(passages.count))
    }

    /// The passages that fit the words of a question best, as places in `passages`, the best first. A passage that
    /// has none of the words is left out.
    public func best(_ query: String, count: Int = 6) -> [Int] {
        var scores: [Int: Double] = [:]
        // In a fixed order, so that the same question gives the same sums every time.
        for term in Set(Self.terms(query)).subtracting(Self.common).sorted() {
            guard let found = places[term] else { continue }
            let rare = log(1 + (Double(passages.count - found.count) + 0.5) / (Double(found.count) + 0.5))
            for one in found {
                let often = Double(one.count)
                scores[one.passage, default: 0] += rare * often * 2.2 / (often + 1.2 * (0.25 + 0.75 * Double(lengths[one.passage]) / usual))
            }
        }
        return scores.sorted { ($0.value, -$0.key) > ($1.value, -$1.key) }.prefix(max(0, count)).map(\.key)
    }

    /// Words without case, accents and common endings, so that "Notices" finds "notice".
    static func terms(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }
            .map { word in
                for end in ["ing", "ies", "ed", "es", "s"] where word.count > end.count + 3 && word.hasSuffix(end) {
                    return String(word.dropLast(end.count)) + (end == "ies" ? "y" : "")
                }
                return word.count > 4 && word.hasSuffix("e") ? String(word.dropLast()) : String(word)
            }
    }

    /// Words that say nothing about what a text is about.
    private static let common = Set(terms(
        "a an and are as at be by did do does for from has have how i in is it its me my of on or our that the their this to was we what when where which who why will with you your"))
}
