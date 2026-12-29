import Foundation
import SupaVectorSearch

/// Measures the search three ways: by words alone, by meaning alone, and by both as the library does it.
/// How to run it, and what the numbers mean: BENCHMARKS.md.
@main
struct Benchmark {
    /// A way to search: how many passages each side may give.
    struct Way {
        var name: String
        var byMeaning: Int
        var byWords: Int
    }

    /// What the model failed to answer. The library goes on by words then, and a benchmark must not: its numbers
    /// would be those of another search.
    final class Faults: @unchecked Sendable {
        private let lock = NSLock()
        private var last: String?
        func note(_ error: Error) { lock.withLock { last = error.localizedDescription } }
        func take() -> String? { lock.withLock { defer { last = nil }; return last } }
    }
    static let faults = Faults()

    /// Does it again if the model failed meanwhile, and gives up with the reason after the fourth time.
    static func surely<Result>(_ work: () async throws -> Result) async throws -> Result {
        for attempt in 1...4 {
            _ = faults.take()
            let result = try await work()
            guard let fault = faults.take() else { return result }
            if attempt == 4 { throw Meaning.Trouble("The model did not answer. \(fault)") }
            FileHandle.standardError.write(Data("\nThe model did not answer (\(fault)). Once more.\n".utf8))
            try await Task.sleep(for: .seconds(3))
        }
        fatalError()
    }

    static func main() async {
        do {
            try await run()
        } catch {
            FileHandle.standardError.write(Data("benchmark: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    static func run() async throws {
        var arguments = Array(CommandLine.arguments.dropFirst())
        func option(_ name: String) -> String? {
            guard let at = arguments.firstIndex(of: name), at + 1 < arguments.count else { return nil }
            defer { arguments.removeSubrange(at...at + 1) }
            return arguments[at + 1]
        }
        guard let address = URL(string: option("--ollama") ?? Ollama.usual.absoluteString) else { throw Meaning.Trouble("--ollama needs an address such as http://127.0.0.1:11434") }
        let model = option("--model") ?? Meaning.model
        let data = URL(fileURLWithPath: option("--data") ?? ".build/benchmark-data")
        let sets = arguments.isEmpty ? ["own", "scifact", "nfcorpus"] : arguments

        let ollama = Ollama(address: address)
        try await ollama.start()
        if try await !ollama.has(model) {
            try await ollama.pull(model) { share in
                FileHandle.standardError.write(Data("\rDownloading the search model through Ollama: \(Int(share * 100)) %".utf8))
                if share >= 1 { FileHandle.standardError.write(Data("\n".utf8)) }
            }
        }
        // The public test sets are longer than what the library takes by default.
        let meaning = Meaning(mostSentences: 1_000_000) { texts in
            do {
                return try await ollama.embed(texts, model: model)
            } catch {
                faults.note(error)
                throw error
            }
        }
        try await meaning.check()
        print("Model: \(model) through Ollama at \(address.absoluteString)\n")
        for name in sets {
            if name == "own" { try await own(meaning) } else { try await beir(name, in: data.appending(path: name), meaning) }
        }
    }

    // MARK: Our own questions

    struct Own: Decodable {
        struct Pair: Decodable {
            var question: String
            var passage: String
        }
        var pairs: [Pair]
        var filler: [String]
        var unanswered: [String]
    }

    /// Each right sentence stands at the end of a page of unrelated text, among 250 pages that have nothing to find.
    static func own(_ meaning: Meaning) async throws {
        guard let file = Bundle.module.url(forResource: "questions", withExtension: "json") else { throw Meaning.Trouble("questions.json is missing.") }
        let own = try JSONDecoder().decode(Own.self, from: Data(contentsOf: file))
        var random = Random(state: 7)
        var pages = own.pairs.map { (random.shuffled(own.filler).prefix(6) + [$0.passage]).joined(separator: "\n") }
        pages += (0..<250).map { _ in random.shuffled(own.filler).prefix(7).joined(separator: "\n") }
        let texts = Words(Passage.passages(of: random.shuffled(pages).joined(separator: "\n\n"), source: "handbook.txt"))
        let search = Search(meaning: meaning)

        print("## Our own questions\n")
        print("\(own.pairs.count) questions, \(texts.passages.count) passages. Found = the right passage is among the 10 that come back.\n")
        print("| Search | Recall@10 | nDCG@10 | Found | In first place |\n|---|---|---|---|---|")
        let ways = [Way(name: "Words only", byMeaning: 0, byWords: 10), Way(name: "Meaning only", byMeaning: 10, byWords: 0), Way(name: "Meaning and words (5 + 5, the default)", byMeaning: 5, byWords: 5)]
        var missed: [String] = []
        for way in ways {
            var (found, first, gain) = (0, 0, 0.0)
            for pair in own.pairs {
                let passages = try await surely { await search.find(pair.question, in: texts, byMeaning: way.byMeaning, byWords: way.byWords) }
                let place = passages.firstIndex { $0.text.contains(pair.passage) }
                found += place == nil ? 0 : 1
                first += place == 0 ? 1 : 0
                gain += place.map { 1 / log2(Double($0) + 2) } ?? 0
                if place == nil, way.byMeaning == 5 { missed.append(pair.question) }
            }
            let count = Double(own.pairs.count)
            print("| \(way.name) | \(String(format: "%.3f", Double(found) / count)) | \(String(format: "%.3f", gain / count)) | \(found) of \(own.pairs.count) | \(first) of \(own.pairs.count) |")
        }
        print("\nMissed by meaning and words: " + (missed.isEmpty ? "none" : missed.map { "“\($0)”" }.joined(separator: ", ")))
        var answered = 0
        for question in own.unanswered where try await !surely({ await search.find(question, in: texts) }).isEmpty { answered += 1 }
        print("\nQuestions that the text does not answer: passages came back for \(answered) of \(own.unanswered.count).\n")
    }

    /// The same pages on every Mac and with every version of Swift.
    struct Random {
        var state: UInt64
        mutating func next(below limit: Int) -> Int {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((mixed ^ (mixed >> 31)) % UInt64(limit))
        }
        mutating func shuffled<One>(_ all: [One]) -> [One] {
            var all = all
            for at in stride(from: all.count - 1, to: 0, by: -1) { all.swapAt(at, next(below: at + 1)) }
            return all
        }
    }

    // MARK: Public test sets

    struct Document: Decodable {
        var _id: String
        var title: String?
        var text: String
    }
    struct Query: Decodable {
        var _id: String
        var text: String
    }

    /// A test set in the format of BEIR: corpus.jsonl, queries.jsonl and qrels/test.tsv.
    static func beir(_ name: String, in folder: URL, _ meaning: Meaning) async throws {
        func lines<One: Decodable>(_ file: String) throws -> [One] {
            guard let all = try? Data(contentsOf: folder.appending(path: file)) else {
                throw Meaning.Trouble("\(folder.appending(path: file).path) is missing. Scripts/benchmark.sh downloads the test sets.")
            }
            return try all.split(separator: UInt8(ascii: "\n")).map { try JSONDecoder().decode(One.self, from: $0) }
        }
        let documents: [Document] = try lines("corpus.jsonl")
        let asked: [Query] = try lines("queries.jsonl")
        // Which documents answer which question, and how well.
        var right: [String: [String: Int]] = [:]
        guard let table = try? String(contentsOf: folder.appending(path: "qrels/test.tsv"), encoding: .utf8) else {
            throw Meaning.Trouble("\(folder.path)/qrels/test.tsv is missing.")
        }
        for line in table.split(whereSeparator: \.isNewline).dropFirst() {
            let parts = line.split(separator: "\t")
            if parts.count == 3, let score = Int(parts[2]), score > 0 { right[String(parts[0]), default: [:]][String(parts[1])] = score }
        }
        let queries = asked.filter { right[$0._id] != nil }

        let texts = Words(documents.flatMap { Passage.passages(of: [$0.title ?? "", $0.text].filter { !$0.isEmpty }.joined(separator: "\n\n"), source: $0._id) })
        let clock = ContinuousClock()
        var prepared = Duration.zero
        for from in stride(from: 0, to: texts.passages.count, by: 500) {
            let part = Array(texts.passages[from..<min(from + 500, texts.passages.count)])
            try await surely { prepared += await clock.measure { await meaning.prepare(part) } }
            FileHandle.standardError.write(Data("\r\(name): \(min(from + 500, texts.passages.count)) of \(texts.passages.count) passages read".utf8))
        }
        FileHandle.standardError.write(Data("\n".utf8))

        print("## \(name)\n")
        print("\(queries.count) questions, \(documents.count) documents in \(texts.passages.count) passages. The model read them in \(seconds(prepared)) s.\n")
        print("| Search | nDCG@10 | Recall@10 | A right document in the first 10 | Time per question |\n|---|---|---|---|---|")
        let search = Search(meaning: meaning)
        // Enough passages for ten different documents.
        for way in [Way(name: "Words only", byMeaning: 0, byWords: 40), Way(name: "Meaning only", byMeaning: 40, byWords: 0), Way(name: "Meaning and words", byMeaning: 40, byWords: 40)] {
            var (gain, recall, hit) = (0.0, 0.0, 0)
            var taken = Duration.zero
            for query in queries {
                var passages: [Passage] = []
                var once = Duration.zero
                try await surely { once = await clock.measure { passages = await search.find(query.text, in: texts, byMeaning: way.byMeaning, byWords: way.byWords) } }
                taken += once
                var first: [String] = []
                for one in passages where !first.contains(one.source) && first.count < 10 { first.append(one.source) }
                let scores = right[query._id]!
                let got = first.enumerated().reduce(0.0) { $0 + Double(scores[$1.element] ?? 0) / log2(Double($1.offset) + 2) }
                let most = scores.values.sorted(by: >).prefix(10).enumerated().reduce(0.0) { $0 + Double($1.element) / log2(Double($1.offset) + 2) }
                let found = first.filter { scores[$0] != nil }.count
                gain += got / most
                recall += Double(found) / Double(scores.count)
                hit += found > 0 ? 1 : 0
            }
            let count = Double(queries.count)
            print("| \(way.name) | \(String(format: "%.3f", gain / count)) | \(String(format: "%.3f", recall / count)) | \(hit) of \(queries.count) | \(String(format: "%.0f", milliseconds(taken) / count)) ms |")
        }
        print("")
    }

    static func milliseconds(_ time: Duration) -> Double {
        Double(time.components.seconds) * 1000 + Double(time.components.attoseconds) / 1e15
    }
    static func seconds(_ time: Duration) -> String { String(format: "%.0f", milliseconds(time) / 1000) }
}
