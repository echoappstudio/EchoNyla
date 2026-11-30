import Foundation

// Reading what the Claude API sends back: the answer's text, the tokens it used, and, when it
// fails, what kind of failure it is.

// MARK: - Usage

/// Tokens one answer used. `inputTokens` doesn't include the cached part.
public struct ClaudeUsage: Codable, Equatable, Sendable {
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheCreationInputTokens: Int
    public var cacheReadInputTokens: Int

    public init(inputTokens: Int = 0, outputTokens: Int = 0, cacheCreationInputTokens: Int = 0, cacheReadInputTokens: Int = 0) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheCreationInputTokens = cacheCreationInputTokens
        self.cacheReadInputTokens = cacheReadInputTokens
    }

    enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case cacheCreationInputTokens = "cache_creation_input_tokens"
        case cacheReadInputTokens = "cache_read_input_tokens"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        inputTokens = (try? container.decodeIfPresent(Int.self, forKey: .inputTokens)) ?? 0
        outputTokens = (try? container.decodeIfPresent(Int.self, forKey: .outputTokens)) ?? 0
        cacheCreationInputTokens = (try? container.decodeIfPresent(Int.self, forKey: .cacheCreationInputTokens)) ?? 0
        cacheReadInputTokens = (try? container.decodeIfPresent(Int.self, forKey: .cacheReadInputTokens)) ?? 0
    }

    public static func + (lhs: ClaudeUsage, rhs: ClaudeUsage) -> ClaudeUsage {
        ClaudeUsage(inputTokens: ClaudeTokenCounts.sum(lhs.inputTokens, rhs.inputTokens),
                    outputTokens: ClaudeTokenCounts.sum(lhs.outputTokens, rhs.outputTokens),
                    cacheCreationInputTokens: ClaudeTokenCounts.sum(lhs.cacheCreationInputTokens, rhs.cacheCreationInputTokens),
                    cacheReadInputTokens: ClaudeTokenCounts.sum(lhs.cacheReadInputTokens, rhs.cacheReadInputTokens))
    }
}

// MARK: - Failures

/// Why a Claude call didn't give an answer. Each kind decides what EchoNyla does next (`ClaudeRouter`).
public enum ClaudeFailureKind: Equatable, Sendable {
    /// No credits left, a spend limit or a billing problem.
    case outOfCredits
    case badKey
    case forbidden
    /// The model is gone (404).
    case modelMissing
    /// Seconds to wait, from the `retry-after` header, when the API gave one.
    case rateLimited(retryAfter: TimeInterval?)
    /// The API is overloaded or had an internal error.
    case overloaded
    /// No connection, or no reply in time.
    case unreachable
    /// The API turned the request down as malformed (400, 413 and other 4xx).
    case badRequest
    /// Claude declined to answer (`stop_reason: "refusal"`).
    case refused
    /// The answer ran out of room (`stop_reason: "max_tokens"`).
    case cutOff
    /// The answer wasn't the JSON asked for.
    case badAnswer
    /// The request was sent but no reply came in time (a long think at high effort, or a stall), or
    /// the connection dropped mid-call.
    /// Only this item goes to Apple: a connection that's down shows as `unreachable` instead.
    case timedOut
}

/// A failed call: its kind plus what the API said, for diagnostics. Never holds the key or headers.
public struct ClaudeFailure: Error, Equatable, Sendable, CustomStringConvertible {
    public var kind: ClaudeFailureKind
    public var httpStatus: Int?
    /// `error.type`, such as "rate_limit_error".
    public var errorType: String?
    /// `error.details.error_code`, such as "enforced_spend_limit_reached".
    public var errorCode: String?
    public var message: String?
    public var requestID: String?

    public init(kind: ClaudeFailureKind, httpStatus: Int? = nil, errorType: String? = nil, errorCode: String? = nil,
                message: String? = nil, requestID: String? = nil) {
        self.kind = kind
        self.httpStatus = httpStatus
        self.errorType = errorType
        self.errorCode = errorCode
        self.message = message
        self.requestID = requestID
    }

    public var description: String {
        var parts = ["\(kind)"]
        if let httpStatus { parts.append("HTTP \(httpStatus)") }
        if let errorType { parts.append(errorType) }
        if let errorCode { parts.append(errorCode) }
        if let message { parts.append(message) }
        if let requestID { parts.append(requestID) }
        return "ClaudeFailure(" + parts.joined(separator: ", ") + ")"
    }
}

public enum ClaudeErrorClassifier {
    private struct Body: Decodable {
        struct Details: Decodable {
            var error_code: String?
        }
        struct Inner: Decodable {
            var type: String?
            var message: String?
            var details: Details?
        }
        var error: Inner?
        var request_id: String?
    }

    /// Phrases that mean money ran out, whatever the error type. The exact text isn't documented
    /// ("Your credit balance is too low…", "You have reached your specified API usage limits").
    /// Whole phrases, not single words: an error that quotes a folder called "Billing" or
    /// "Credit Cards" is about the request, not the account.
    static let moneyWords = ["credit balance", "spend limit", "spending limit", "usage limit", "plans & billing", "purchase credits"]

    /// Classifies a non-2xx reply: by `error.type` first, then by message words, then by status.
    public static func classify(status: Int, body: Data, headers: [AnyHashable: Any] = [:]) -> ClaudeFailure {
        let parsed = try? JSONDecoder().decode(Body.self, from: body)
        let type = parsed?.error?.type
        let message = parsed?.error?.message
        let code = parsed?.error?.details?.error_code
        let requestID = parsed?.request_id ?? header("request-id", in: headers)
        let aboutMoney = message.map { text in moneyWords.contains { text.lowercased().contains($0) } } ?? false

        let kind: ClaudeFailureKind
        if code == "enforced_spend_limit_reached" {
            kind = .outOfCredits
        } else if code == "organization_on_hold" {
            kind = .forbidden
        } else {
            switch type {
            case "billing_error": kind = .outOfCredits
            case "authentication_error": kind = .badKey
            case "permission_error": kind = aboutMoney ? .outOfCredits : .forbidden
            case "not_found_error": kind = .modelMissing
            case "rate_limit_error":
                let wait = retryAfter(headers)
                kind = aboutMoney && wait == nil ? .outOfCredits : .rateLimited(retryAfter: wait)
            case "invalid_request_error", "request_too_large": kind = aboutMoney ? .outOfCredits : .badRequest
            case "overloaded_error", "api_error", "timeout_error": kind = .overloaded
            default: kind = byStatus(status, aboutMoney: aboutMoney, headers: headers)
            }
        }
        return ClaudeFailure(kind: kind, httpStatus: status, errorType: type, errorCode: code, message: message, requestID: requestID)
    }

    private static func byStatus(_ status: Int, aboutMoney: Bool, headers: [AnyHashable: Any]) -> ClaudeFailureKind {
        switch status {
        case 401: return .badKey
        case 402: return .outOfCredits
        case 403: return aboutMoney ? .outOfCredits : .forbidden
        case 404: return .modelMissing
        case 429: return aboutMoney ? .outOfCredits : .rateLimited(retryAfter: retryAfter(headers))
        case 500...599: return .overloaded
        default: return aboutMoney ? .outOfCredits : .badRequest
        }
    }

    /// `retry-after` in seconds. Not every 429 has one.
    static func retryAfter(_ headers: [AnyHashable: Any]) -> TimeInterval? {
        guard let text = header("retry-after", in: headers), let seconds = TimeInterval(text.trimmingCharacters(in: .whitespaces)),
              seconds >= 0 else { return nil }
        return seconds
    }

    static func header(_ name: String, in headers: [AnyHashable: Any]) -> String? {
        for (key, value) in headers where (key as? String)?.lowercased() == name {
            return value as? String
        }
        return nil
    }

    /// A transport error: no connection or no reply in time. Cancelling is passed on as cancelling.
    public static func classify(transportError error: Error) -> Error {
        if error is CancellationError { return error }
        if let urlError = error as? URLError {
            if urlError.code == .cancelled { return CancellationError() }
            // No reply in time, or a connection that dropped mid-call (a stale Wi-Fi connection): this
            // item goes to Apple. A Mac that's really offline says so first (notConnectedToInternet).
            if urlError.code == .timedOut || urlError.code == .networkConnectionLost {
                return ClaudeFailure(kind: .timedOut, message: "URLError \(urlError.code.rawValue)")
            }
            return ClaudeFailure(kind: .unreachable, message: "URLError \(urlError.code.rawValue)")
        }
        if let failure = error as? ClaudeFailure { return failure }
        return ClaudeFailure(kind: .unreachable, message: String(describing: type(of: error)))
    }
}

// MARK: - A successful reply

/// What came back from one call before it's turned into an answer.
public struct ClaudeReply: Equatable, Sendable {
    /// The model that answered, as the API reports it.
    public var modelID: String
    /// The text blocks joined (thinking blocks are left out).
    public var text: String
    public var stopReason: String?
    public var usage: ClaudeUsage

    public init(modelID: String, text: String, stopReason: String?, usage: ClaudeUsage) {
        self.modelID = modelID
        self.text = text
        self.stopReason = stopReason
        self.usage = usage
    }

    private struct Body: Decodable {
        struct Block: Decodable {
            var type: String?
            var text: String?
        }
        var model: String?
        var content: [Block]?
        var stop_reason: String?
        var usage: ClaudeUsage?
    }

    /// Reads a 200 reply. A refusal or a cut-off answer is a failure, carrying the usage it cost.
    public static func parse(_ data: Data, requestedModel: String) throws -> ClaudeReply {
        guard let body = try? JSONDecoder().decode(Body.self, from: data) else {
            throw ClaudeFailure(kind: .badAnswer, httpStatus: 200, message: "The reply wasn't a message.")
        }
        let text = (body.content ?? []).filter { $0.type == "text" }.compactMap(\.text).joined()
        let reply = ClaudeReply(modelID: body.model ?? requestedModel, text: text, stopReason: body.stop_reason,
                                usage: body.usage ?? ClaudeUsage())
        switch body.stop_reason {
        case "refusal": throw ClaudeReplyFailure(failure: ClaudeFailure(kind: .refused, httpStatus: 200), reply: reply)
        case "max_tokens", "model_context_window_exceeded", "pause_turn": throw ClaudeReplyFailure(failure: ClaudeFailure(kind: .cutOff, httpStatus: 200), reply: reply)
        default: return reply
        }
    }

    /// The text as JSON of type `T`. Wrapping code fences, if any, are ignored.
    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        var json = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if json.hasPrefix("```") {
            // "```json\n{…}\n```" or all on one line, "```json {…}```".
            json = String(json.dropFirst(3))
            if json.lowercased().hasPrefix("json") { json = String(json.dropFirst(4)) }
            json = json.trimmingCharacters(in: .whitespacesAndNewlines)
            if json.hasSuffix("```") { json = String(json.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        do {
            return try JSONDecoder().decode(T.self, from: Data(json.utf8))
        } catch {
            throw ClaudeReplyFailure(failure: ClaudeFailure(kind: .badAnswer, httpStatus: 200, message: "The answer wasn't the JSON asked for."),
                                     reply: self)
        }
    }
}

/// A failure that still cost tokens (a refusal, a cut-off or unreadable answer), so they can be counted.
public struct ClaudeReplyFailure: Error, Equatable, Sendable {
    public var failure: ClaudeFailure
    public var reply: ClaudeReply
}
