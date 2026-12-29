import Accelerate
import Foundation
import NaturalLanguage

/// Finds passages by what they mean, because people ask in other words than documents are written in: "having a baby"
/// for "parental leave". A small model turns each sentence into numbers, and sentences that mean the same get similar
/// ones. The model is all-MiniLM-L6-v2 by the Sentence Transformers project (Apache 2.0). It is not part of this
/// library: Ollama downloads it and runs it on this Mac.
///
/// Nobody has to set it up. At the first search that finds no model, Ollama is started if it is installed, and the
/// model is downloaded (46 MB, once). Until it is here, `best` gives nil, and `Search` goes on by words.
public actor Meaning {
    /// The name of all-MiniLM-L6-v2 in Ollama.
    public static let model = "all-minilm:22m"
    /// Below this likeness, a sentence and a question have nothing to do with each other.
    public static let least: Float = 0.2

    public struct Trouble: LocalizedError, Equatable, Sendable {
        public let message: String
        public init(_ message: String) { self.message = message }
        public var errorDescription: String? { message }
    }

    private let embed: @Sendable ([String]) async throws -> [[Float]]
    /// Longer texts than this are not searched by meaning: 30,000 sentences are about ten long books.
    private let mostSentences: Int
    /// What was worked out already, by sentence. Most questions are about the same texts as the one before.
    private var known: [String: [Float]] = [:]
    /// The sentences of the passages that were searched before.
    private var cut: [String: [String]] = [:]
    /// Starts Ollama and downloads the model.
    private let setUp: (@Sendable (@escaping @Sendable (Double) -> Void) async throws -> Void)?
    private let makesReady: Bool
    private var making: Task<Void, Error>?
    private var lastTry: ContinuousClock.Instant?

    /// Asks the model through Ollama. Nothing is asked before the first search. `makesReady: false` leaves Ollama and
    /// the download to you: then nothing is started or downloaded unless you call `makeReady`.
    public init(model: String = Meaning.model, ollama: URL = Ollama.usual, mostSentences: Int = 30_000, makesReady: Bool = true) {
        self.init(model: model, ollama: Ollama(address: ollama), mostSentences: mostSentences, makesReady: makesReady)
    }

    init(model: String, ollama: Ollama, mostSentences: Int = 30_000, makesReady: Bool = true) {
        embed = { try await ollama.embed($0, model: model) }
        setUp = { progress in
            try await ollama.start()
            if try await !ollama.has(model) { try await ollama.pull(model, progress: progress) }
        }
        self.mostSentences = mostSentences
        self.makesReady = makesReady
    }

    /// With another way to get the numbers of texts: one list of numbers for each text, in the same order.
    public init(mostSentences: Int = 30_000, embed: @escaping @Sendable ([String]) async throws -> [[Float]]) {
        self.embed = embed
        self.mostSentences = mostSentences
        setUp = nil
        makesReady = false
    }

    /// Throws what is wrong if the model cannot be asked, such as when Ollama is not running or the model is not
    /// downloaded. Changes nothing.
    public func check() async throws {
        guard try await embed(["ready"]).first?.isEmpty == false else { throw Trouble("The search model gave no answer.") }
    }

    /// Gets the search by meaning ready and waits for it: starts Ollama if it is installed and does not run, and
    /// downloads the model if it is not here (46 MB, once). `progress` gets the share of the download that is here,
    /// from 0 to 1. Throws what stands in the way, such as that Ollama is not installed.
    public func makeReady(progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        if let setUp {
            let work = making ?? Task { try await setUp(progress) }
            making = work
            defer { if making == work { making = nil } }
            try await work.value
        }
        try await check()
    }

    /// The same without waiting, and not more often than once a minute: the user may install Ollama meanwhile.
    private func makeReadyLater() {
        guard makesReady, setUp != nil, making == nil, lastTry.map({ $0.duration(to: .now) > .seconds(60) }) ?? true else { return }
        lastTry = .now
        Task { try? await makeReady() }
    }

    /// The passages that fit one of the questions best, as places in the list, the best first. nil if it cannot be
    /// told: the model is not here, or the passages have too many sentences.
    public func best(_ questions: [String], in passages: [Passage], count: Int) async -> [Int]? {
        let sentences = passages.map { sentences(of: $0.text) }
        guard !questions.isEmpty, !passages.isEmpty, sentences.reduce(0, { $0 + $1.count }) <= mostSentences else { return nil }
        let asked: [[Float]], all: [[Float]]
        do {
            asked = try await vectors(of: questions).filter { !$0.isEmpty }
            // A question that the model cannot read cannot be searched by meaning.
            guard !asked.isEmpty else { return nil }
            all = try await vectors(of: sentences.flatMap(\.self))
        } catch {
            if !(error is CancellationError) { makeReadyLater() }
            return nil
        }
        var at = 0
        let scores = sentences.map { part -> Float in
            defer { at += part.count }
            // One sentence that fits is enough: a passage is mostly about other things.
            return all[at..<at + part.count].reduce(-1) { best, one in asked.reduce(best) { max($0, Self.likeness(one, $1)) } }
        }
        return Array(scores.indices.filter { scores[$0] >= Self.least }.sorted { (scores[$0], -$0) > (scores[$1], -$1) }.prefix(max(0, count)))
    }

    /// Works out the numbers of passages before anybody asks, so that the first search is quick.
    public func prepare(_ passages: [Passage]) async {
        let all = passages.flatMap { sentences(of: $0.text) }
        if all.count <= mostSentences { _ = try? await vectors(of: all) }
    }

    public func prepare(_ text: String) async {
        await prepare(Passage.passages(of: text))
    }

    private func sentences(of text: String) -> [String] {
        if let known = cut[text] { return known }
        if cut.count >= mostSentences { cut = [:] }
        let found = Self.sentences(of: text)
        cut[text] = found
        return found
    }

    private func vectors(of texts: [String]) async throws -> [[Float]] {
        // In a fixed order, so that the model is asked the same way every time.
        let new = Set(texts.filter { known[$0] == nil }).sorted()
        if known.count + new.count > mostSentences * 2 {
            let wanted = Set(texts)
            known = known.filter { wanted.contains($0.key) }
        }
        var found: [String: [Float]] = [:]
        for from in stride(from: 0, to: new.count, by: 256) {
            try Task.checkCancellation()
            for (text, vector) in try await numbers(of: Array(new[from..<min(from + 256, new.count)])) {
                found[text] = vector
                known[text] = vector
            }
        }
        // Another search may have made room meanwhile.
        return try texts.map { text in
            guard let one = found[text] ?? known[text] else { throw Trouble("The search model gave too few answers.") }
            return one
        }
    }

    /// The numbers of sentences, as the model gives them. If it fails for these and still answers otherwise, the
    /// halves are asked, until the sentence that it cannot read is alone. That one gets no numbers and fits nothing,
    /// so that it does not turn off the search by meaning for all others.
    private func numbers(of part: [String]) async throws -> [(String, [Float])] {
        do {
            let given = try await embed(part)
            guard given.count == part.count else { throw Trouble("The search model gave too few answers.") }
            return zip(part, given).map { ($0, Self.unit($1)) }
        } catch {
            // If the model does not answer at all, it is not about these sentences.
            guard !(error is CancellationError), (try? await check()) != nil else { throw error }
            if part.count == 1 { return [(part[0], [])] }
            let half = part.count / 2
            return try await numbers(of: Array(part[..<half])) + numbers(of: Array(part[half...]))
        }
    }

    private static func unit(_ vector: [Float]) -> [Float] {
        let long = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return long > 0 ? vector.map { $0 / long } : vector
    }

    private static func likeness(_ a: [Float], _ b: [Float]) -> Float {
        a.count == b.count ? vDSP.dot(a, b) : -1
    }

    /// The sentences of a passage. Lines of a paragraph belong together, as in the text of a PDF. A heading or another
    /// short piece goes with the sentence after it, because it says what that is about.
    static func sentences(of text: String) -> [String] {
        var out: [String] = []
        var waiting = ""
        func add(_ sentence: String) {
            let one = (waiting + " " + sentence).split(whereSeparator: \.isWhitespace)
            waiting = ""
            guard one.count >= 5 else { return waiting = one.joined(separator: " ") }
            // The model reads only the beginning of long ones.
            for from in stride(from: 0, to: one.count, by: 80) {
                out.append(one[from..<min(from + 80, one.count)].joined(separator: " "))
            }
        }
        for paragraph in text.split(separator: /\n\s*\n|\n(?=\s*(?:[-*•‣]|\d+[.)])\s)/) {
            let line = String(paragraph.replacing(/\s*\n\s*/, with: " "))
            let cutter = NLTokenizer(unit: .sentence)
            cutter.string = line
            cutter.enumerateTokens(in: line.startIndex..<line.endIndex) { range, _ in
                add(String(line[range]))
                return true
            }
        }
        if !waiting.isEmpty { out.append(waiting) }
        return out
    }
}
