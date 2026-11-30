import Foundation

// Talking to the Claude API. One request per call: no retries and no other model in its place.

/// Sends one request and returns the reply. The app uses `URLSessionClaudeTransport`; tests use a fake.
public protocol ClaudeTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// The real transport: an ephemeral session (no cookies, no cache) that gives up after `timeout` seconds.
public struct URLSessionClaudeTransport: ClaudeTransport, CustomStringConvertible {
    private let session: URLSession

    public init(timeout: TimeInterval = ClaudeRequestBuilder.longestTimeout) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.waitsForConnectivity = false
        // One session for the usual timeout, made once, rather than a new one for every client.
        session = timeout == ClaudeRequestBuilder.longestTimeout ? Self.shared : URLSession(configuration: configuration)
    }

    private static let shared: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = ClaudeRequestBuilder.longestTimeout
        configuration.timeoutIntervalForResource = ClaudeRequestBuilder.longestTimeout
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    public var description: String { "URLSessionClaudeTransport" }
}

public struct ClaudeClient: Sendable, CustomStringConvertible {
    public let transport: any ClaudeTransport

    public init(transport: any ClaudeTransport = URLSessionClaudeTransport()) {
        self.transport = transport
    }

    public var description: String { "ClaudeClient" }

    /// Every model the key can see (active and deprecated), newest first, following pages.
    public func listModels(key: ClaudeAPIKey) async throws -> [ClaudeModelInfo] {
        var models: [ClaudeModelInfo] = []
        var after: String?
        for _ in 0..<20 {
            let data = try await send(ClaudeRequestBuilder.modelsRequest(key: key, afterID: after), key: key)
            guard let page = try? JSONDecoder().decode(ClaudeModelPage.self, from: data) else {
                throw ClaudeFailure(kind: .badAnswer, httpStatus: 200, message: "The model list couldn't be read.")
            }
            models += page.models
            guard page.hasMore, let last = page.lastID ?? page.models.last?.id, last != after else { break }
            after = last
        }
        return models
    }

    /// One call to one model. Throws `ClaudeFailure`, or `ClaudeReplyFailure` when an answer came
    /// back but can't be used (refused, cut off); cancelling throws `CancellationError`.
    public func send(_ call: ClaudeCall, model: ClaudeModelInfo, effort: ClaudeEffort?, key: ClaudeAPIKey) async throws -> ClaudeReply {
        let request = try ClaudeRequestBuilder.messageRequest(call, model: model, effort: effort, key: key)
        let data = try await send(request, key: key)
        return try ClaudeReply.parse(data, requestedModel: model.id)
    }

    /// A file's answer: the generic call, then the answer read in Apple's shape.
    public func answer(_ input: FileAnswerInput, model: ClaudeModelInfo, effort: ClaudeEffort?, key: ClaudeAPIKey) async throws
        -> (answer: ModelAnswer, reply: ClaudeReply) {
        let reply = try await send(ClaudeFileCall.call(input), model: model, effort: effort, key: key)
        return (try ClaudeFileCall.answer(from: reply), reply)
    }

    private func send(_ request: URLRequest, key: ClaudeAPIKey) async throws -> Data {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            throw ClaudeErrorClassifier.classify(transportError: error)
        }
        guard (200..<300).contains(response.statusCode) else {
            var failure = ClaudeErrorClassifier.classify(status: response.statusCode, body: data, headers: response.allHeaderFields)
            failure.message = key.scrub(failure.message)
            throw failure
        }
        return data
    }
}
