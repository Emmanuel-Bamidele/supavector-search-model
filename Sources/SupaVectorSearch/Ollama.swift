import Foundation

/// Ollama is the program that runs the model on this Mac. This asks it for the numbers that stand for what texts
/// mean, and gets it and the model ready.
public struct Ollama: Sendable {
    /// Where Ollama listens unless it was told otherwise.
    public static let usual = URL(string: "http://127.0.0.1:11434")!

    public var address: URL
    var session: URLSession = .shared

    public init(address: URL = Ollama.usual) { self.address = address }

    public func embed(_ texts: [String], model: String) async throws -> [[Float]] {
        struct Given: Encodable {
            var model: String
            var input: [String]
            var keep_alive = "10m"
        }
        struct Found: Decodable { var embeddings: [[Float]] }
        var request = request("api/embed", method: "POST")
        request.httpBody = try JSONEncoder().encode(Given(model: model, input: texts))
        request.timeoutInterval = 300
        return try JSONDecoder().decode(Found.self, from: try await answer(to: request)).embeddings
    }

    public func isRunning() async -> Bool {
        var request = request("api/version", method: "GET")
        request.timeoutInterval = 3
        return (try? await answer(to: request)) != nil
    }

    /// Whether the model is downloaded.
    public func has(_ model: String) async throws -> Bool {
        struct Found: Decodable {
            struct One: Decodable { var name: String }
            var models: [One]
        }
        let all = try JSONDecoder().decode(Found.self, from: try await answer(to: request("api/tags", method: "GET"))).models
        return all.contains { $0.name == model || $0.name == model + ":latest" }
    }

    /// Downloads a model. `progress` gets the share that is here, from 0 to 1. A download that broke off goes on
    /// where it was.
    public func pull(_ model: String, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        struct Name: Encodable { var model: String }
        struct Step: Decodable {
            var status: String?
            var digest: String?
            var total: Int64?
            var completed: Int64?
            var error: String?
        }
        var request = request("api/pull", method: "POST")
        request.httpBody = try JSONEncoder().encode(Name(model: model))
        let lines: URLSession.AsyncBytes
        do {
            lines = try await session.bytes(for: request).0
        } catch let error as URLError where Self.unreachable.contains(error.code) {
            throw Meaning.Trouble("Ollama does not answer at \(address.absoluteString). Is it running?")
        }
        var parts: [String: (here: Int64, all: Int64)] = [:]
        var isComplete = false
        for try await line in lines.lines {
            guard let step = try? JSONDecoder().decode(Step.self, from: Data(line.utf8)) else { continue }
            if let error = step.error { throw Meaning.Trouble("Ollama: " + error) }
            if step.status == "success" { isComplete = true }
            if let part = step.digest, let all = step.total, all > 0 {
                parts[part] = (step.completed ?? 0, all)
                progress(Double(parts.values.reduce(0) { $0 + $1.here }) / Double(parts.values.reduce(0) { $0 + $1.all }))
            }
        }
        guard isComplete else { throw Meaning.Trouble("The download of the search model broke off. Start it again to go on.") }
    }

    /// Ollama on this Mac, if it is installed. Apps are started without the search path of the terminal.
    public static func program() -> URL? {
        ["/opt/homebrew/bin/ollama", "/usr/local/bin/ollama", "/Applications/Ollama.app/Contents/Resources/ollama"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { URL(filePath: $0) }
    }

    /// Starts Ollama if it is installed and does not answer. It keeps running afterwards, as if the user had started
    /// it: other programs may have begun to use it.
    public func start() async throws {
        if await isRunning() { return }
        guard let host = address.host(), ["127.0.0.1", "localhost"].contains(host) else {
            throw Meaning.Trouble("Ollama does not answer at \(address.absoluteString). Is it running?")
        }
        guard let program = Self.program() else {
            throw Meaning.Trouble("Ollama is not installed. It runs the search model on this Mac: get it from ollama.com.")
        }
        let new = Process()
        new.executableURL = program
        new.arguments = ["serve"]
        var values = ProcessInfo.processInfo.environment
        values["OLLAMA_HOST"] = "\(host):\(address.port ?? 11434)"
        new.environment = values
        new.standardInput = FileHandle.nullDevice
        new.standardOutput = FileHandle.nullDevice
        new.standardError = FileHandle.nullDevice
        do {
            try new.run()
        } catch {
            throw Meaning.Trouble("Ollama could not be started: \(error.localizedDescription)")
        }
        for _ in 0..<100 {
            if await isRunning() { return }
            guard new.isRunning else { break }
            try await Task.sleep(for: .milliseconds(150))
        }
        throw Meaning.Trouble("Ollama could not be started.")
    }

    private static let unreachable: [URLError.Code] = [.cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet, .timedOut]

    private func request(_ path: String, method: String) -> URLRequest {
        var request = URLRequest(url: address.appending(path: path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    private func answer(to request: URLRequest) async throws -> Data {
        struct Wrong: Decodable { var error: String }
        let data: Data
        let answer: URLResponse
        do {
            (data, answer) = try await session.data(for: request)
        } catch let error as URLError where Self.unreachable.contains(error.code) {
            throw Meaning.Trouble("Ollama does not answer at \(address.absoluteString). Is it running?")
        }
        guard let status = (answer as? HTTPURLResponse)?.statusCode, status == 200 else {
            // Such as: the model is not downloaded yet.
            let said = (try? JSONDecoder().decode(Wrong.self, from: data))?.error
            throw Meaning.Trouble("Ollama: " + (said ?? "it answered with an error and gave no reason."))
        }
        return data
    }
}
