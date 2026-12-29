import Foundation
import Testing

@testable import SupaVectorSearch

/// Stands in for Ollama, so that the tests need no model.
private final class Stand: URLProtocol, @unchecked Sendable {
    /// What it answers to a path and what was sent there.
    nonisolated(unsafe) static var answer: (String, [String: Any]) -> (status: Int, body: String) = { _, _ in (200, "") }
    nonisolated(unsafe) static var asked: [(path: String, body: [String: Any])] = []
    static let lock = NSLock()

    static var ollama: Ollama {
        let settings = URLSessionConfiguration.ephemeral
        settings.protocolClasses = [Stand.self]
        var ollama = Ollama(address: URL(string: "http://127.0.0.1:9")!)
        ollama.session = URLSession(configuration: settings)
        return ollama
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var sent = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var part = [UInt8](repeating: 0, count: 4096)
            while case let read = stream.read(&part, maxLength: part.count), read > 0 { sent.append(contentsOf: part[..<read]) }
            stream.close()
        }
        let (path, body) = (request.url?.path ?? "", (try? JSONSerialization.jsonObject(with: sent)) as? [String: Any] ?? [:])
        let answer = Self.lock.withLock {
            Self.asked.append((path, body))
            return Self.answer(path, body)
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// One after the other, because the stand-in is shared.
@Suite(.serialized) struct OllamaTests {
    private actor Shares {
        var all: [Double] = []
        func add(_ one: Double) { all.append(one) }
    }

    @Test func ollamaIsAskedAndUnderstood() async throws {
        let ollama = Stand.ollama
        Stand.asked = []
        Stand.answer = { _, _ in (200, #"{"model":"all-minilm:22m","embeddings":[[0.5,-0.25],[1,0]]}"#) }
        #expect(try await ollama.embed(["one", "two"], model: "all-minilm:22m") == [[0.5, -0.25], [1, 0]])
        #expect(Stand.asked.last?.path == "/api/embed" && Stand.asked.last?.body["model"] as? String == "all-minilm:22m")
        #expect(Stand.asked.last?.body["input"] as? [String] == ["one", "two"])

        // Ollama says that the model is not downloaded, and the user reads that.
        Stand.answer = { _, _ in (404, #"{"error":"model \"all-minilm:22m\" not found, try pulling it first"}"#) }
        await #expect(throws: Meaning.Trouble(#"Ollama: model "all-minilm:22m" not found, try pulling it first"#)) {
            try await ollama.embed(["one"], model: "all-minilm:22m")
        }
        Stand.answer = { _, _ in (500, "") }
        await #expect(throws: Meaning.Trouble.self) { try await ollama.embed(["one"], model: "all-minilm:22m") }
        #expect(await !ollama.isRunning())
    }

    @Test func aModelIsLookedUpAndDownloaded() async throws {
        let ollama = Stand.ollama
        Stand.asked = []
        Stand.answer = { path, _ in
            path == "/api/tags" ? (200, #"{"models":[{"name":"all-minilm:22m"},{"name":"gemma:latest"}]}"#) : (200, #"{"version":"1"}"#)
        }
        #expect(await ollama.isRunning())
        #expect(try await ollama.has("all-minilm:22m"))
        #expect(try await ollama.has("gemma"))
        #expect(try await !ollama.has("all-minilm"))
        #expect(try await !ollama.has("other:1b"))

        let shares = Shares()
        Stand.answer = { _, _ in
            (200, """
                {"status":"pulling manifest"}
                {"status":"pulling a","digest":"sha256:a","total":300,"completed":150}
                {"status":"pulling b","digest":"sha256:b","total":100}
                {"status":"pulling a","digest":"sha256:a","total":300,"completed":300}
                {"status":"pulling b","digest":"sha256:b","total":100,"completed":100}
                {"status":"success"}
                """)
        }
        try await ollama.pull("all-minilm:22m") { share in Task { await shares.add(share) } }
        #expect(Stand.asked.last?.path == "/api/pull" && Stand.asked.last?.body["model"] as? String == "all-minilm:22m")
        try await Task.sleep(for: .milliseconds(50))
        #expect(await Set(shares.all) == [0.5, 0.375, 0.75, 1])

        // A download that broke off, and one that Ollama refuses.
        Stand.answer = { _, _ in (200, #"{"status":"pulling a","digest":"sha256:a","total":300,"completed":150}"#) }
        await #expect(throws: Meaning.Trouble.self) { try await ollama.pull("all-minilm:22m") }
        Stand.answer = { _, _ in (200, #"{"error":"pull model manifest: file does not exist"}"#) }
        await #expect(throws: Meaning.Trouble("Ollama: pull model manifest: file does not exist")) { try await ollama.pull("no-such-model") }
    }

    @Test func theSearchSetsItselfUp() async throws {
        let passages = Passage.passages(of: "Parental leave: 14 weeks are granted with full salary.")
        // An Ollama that runs and has no model yet. After the download it knows the model.
        nonisolated(unsafe) var isHere = false
        Stand.asked = []
        Stand.answer = { path, body in
            switch path {
            case "/api/tags": return (200, isHere ? #"{"models":[{"name":"all-minilm:22m"}]}"# : #"{"models":[]}"#)
            case "/api/pull":
                isHere = true
                return (200, #"{"status":"success"}"#)
            case "/api/embed":
                let texts = body["input"] as? [String] ?? []
                return isHere ? (200, #"{"embeddings":["# + texts.map { _ in "[1,0]" }.joined(separator: ",") + "]}") : (404, #"{"error":"model not found"}"#)
            default: return (200, "{}")
            }
        }
        // Left alone, it downloads nothing and searches by words.
        let alone = Meaning(model: "all-minilm:22m", ollama: Stand.ollama, makesReady: false)
        #expect(await alone.best(["How long is the leave?"], in: passages, count: 3) == nil)
        #expect(!Stand.asked.contains { $0.path == "/api/pull" })
        await #expect(throws: Meaning.Trouble.self) { try await alone.check() }

        // Otherwise the first search that finds no model starts the download, and goes on by words meanwhile.
        let meaning = Meaning(model: "all-minilm:22m", ollama: Stand.ollama)
        #expect(await Search(meaning: meaning).find("Is leave granted?", in: passages).count == 1)
        try await meaning.makeReady()
        #expect(await meaning.best(["How long is the leave?"], in: passages, count: 3) == [0])
        #expect(Stand.asked.filter { $0.path == "/api/pull" }.count == 1)
    }

    @Test func ollamaThatIsNotRunningIsNamed() async {
        // Nothing listens on port 9 of this Mac.
        let ollama = Ollama(address: URL(string: "http://127.0.0.1:9")!)
        await #expect(throws: Meaning.Trouble("Ollama does not answer at http://127.0.0.1:9. Is it running?")) {
            try await ollama.embed(["one"], model: "all-minilm:22m")
        }
        #expect(await !ollama.isRunning())
        await #expect(throws: Meaning.Trouble.self) { try await ollama.has("all-minilm:22m") }
        await #expect(throws: Meaning.Trouble.self) { try await ollama.pull("all-minilm:22m") }
    }
}
