import Foundation
import Synchronization
@testable import EchoNylaCore

// Fakes for the Claude provider tests. Nothing here touches the network.

/// An obviously fake key. Real keys look nothing like it.
let fakeKeyText = "test-key-not-real"
let fakeKey = ClaudeAPIKey(fakeKeyText)!

/// Replies in order, and remembers every request it was given.
final class FakeClaudeTransport: ClaudeTransport, Sendable {
    enum Reply: Sendable {
        case http(status: Int, body: String, headers: [String: String])
        case failure(URLError.Code)
    }

    private struct State {
        var replies: [Reply] = []
        var requests: [URLRequest] = []
    }

    private let state = Mutex(State())

    init(_ replies: [Reply] = []) {
        state.withLock { $0.replies = replies }
    }

    func enqueue(_ reply: Reply) {
        state.withLock { $0.replies.append(reply) }
    }

    func enqueue(status: Int = 200, body: String, headers: [String: String] = [:]) {
        enqueue(.http(status: status, body: body, headers: headers))
    }

    var requests: [URLRequest] { state.withLock { $0.requests } }
    var requestCount: Int { requests.count }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let reply: Reply? = state.withLock { state in
            state.requests.append(request)
            return state.replies.isEmpty ? nil : state.replies.removeFirst()
        }
        return try Self.respond(reply, to: request)
    }

    static func respond(_ reply: Reply?, to request: URLRequest) throws -> (Data, HTTPURLResponse) {
        switch reply {
        case .http(let status, let body, let headers):
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            return (Data(body.utf8), response)
        case .failure(let code):
            throw URLError(code)
        case nil:
            throw URLError(.notConnectedToInternet)
        }
    }
}

/// Holds every request until the test answers it, so calls can be made to overlap.
final class HeldClaudeTransport: ClaudeTransport, Sendable {
    private let waiting = Mutex<[CheckedContinuation<FakeClaudeTransport.Reply, Never>]>([])

    var waitingCount: Int { waiting.withLock { $0.count } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let reply = await withCheckedContinuation { continuation in
            waiting.withLock { $0.append(continuation) }
        }
        return try FakeClaudeTransport.respond(reply, to: request)
    }

    /// Answers the request that arrived `index`-th among those still waiting.
    func answer(_ index: Int, with reply: FakeClaudeTransport.Reply) {
        let continuation = waiting.withLock { $0.remove(at: index) }
        continuation.resume(returning: reply)
    }

    /// Waits (briefly) until `count` requests are waiting.
    func waitUntil(_ count: Int) async throws {
        for _ in 0..<2000 {
            if waitingCount >= count { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        throw URLError(.timedOut)
    }
}

final class FakeClock: Sendable {
    private let date: Mutex<Date>

    init(_ start: Date = Date(timeIntervalSince1970: 1_795_000_000)) { date = Mutex(start) }

    var now: Date { date.withLock { $0 } }
    func advance(_ seconds: TimeInterval) { date.withLock { $0 = $0.addingTimeInterval(seconds) } }
}

/// Stands in for Apple Intelligence: fixed answers, counted.
final class FakeApple: ModelAnswering, Sendable {
    private let count = Mutex(0)
    let date = Date(timeIntervalSince1970: 1_795_000_000)

    private let failing = Mutex(false)
    struct Failed: Error {}

    var calls: Int { count.withLock { $0 } }
    /// The next file question throws, like Apple's model being unavailable.
    var failNext: Bool {
        get { failing.withLock { $0 } }
        set { failing.withLock { $0 = newValue } }
    }
    private func tick() { count.withLock { $0 += 1 } }

    func answer(_ input: FileAnswerInput) async throws -> Routed<ModelAnswer> {
        tick()
        if failing.withLock({ let was = $0; $0 = false; return was }) { throw Failed() }
        return Routed(value: ModelAnswer(whatItIs: "From Apple", name: "Apple name", nameConfidence: 60, folder: "none", folderConfidence: 0),
                      provenance: .apple(date: date))
    }

    func groups(_ question: GroupsQuestion) async throws -> Routed<GroupsAnswer> {
        tick()
        return Routed(value: GroupsAnswer(groups: []), provenance: .apple(date: date))
    }

    func folderNote(_ question: NoteQuestion) async throws -> Routed<String> {
        tick()
        return Routed(value: "none", provenance: .apple(date: date))
    }

    func search(_ question: SearchQuestion) async throws -> Routed<SearchAnswer> {
        tick()
        return Routed(value: SearchAnswer(words: ["apple"], kinds: [], screenshotsOnly: false, fromDay: "", toDay: "", source: ""),
                      provenance: .apple(date: date))
    }
}

enum ClaudeFixtures {
    /// Newest first, as the API lists them. Includes a model with no structured outputs, a
    /// deprecated one, a retired one, one with no effort setting, one without a line or
    /// capabilities, an entry with no id, and fields the app doesn't know.
    static let modelPage = """
    {
      "data": [
        {"type": "model", "id": "claude-haiku-9-preview", "display_name": "Claude Haiku Preview", "created_at": "2026-11-20T00:00:00Z",
         "lifecycle": "active", "line": "haiku", "max_tokens": 64000,
         "capabilities": {"structured_outputs": {"supported": false}, "image_input": {"supported": true},
                          "effort": {"supported": true, "low": {"supported": true}, "medium": {"supported": true},
                                     "high": {"supported": true}, "max": {"supported": true}, "xhigh": null}}},
        {"type": "model", "id": "claude-sonnet-5-5", "display_name": "Claude Sonnet 5.5", "created_at": "2026-10-01T00:00:00Z",
         "deprecated_at": null, "lifecycle": "active", "line": "sonnet", "max_input_tokens": 1000000, "max_tokens": 128000,
         "retires_at": null, "future_field": {"anything": [1, 2, 3]},
         "capabilities": {"batch": {"supported": true}, "structured_outputs": {"supported": true}, "image_input": {"supported": true},
                          "thinking": {"supported": true, "types": {"adaptive": {"supported": true}}},
                          "effort": {"supported": true, "low": {"supported": true}, "medium": {"supported": true},
                                     "high": {"supported": true}, "xhigh": {"supported": true}, "max": {"supported": true}},
                          "brand_new_capability": {"supported": true}}},
        {"type": "model", "id": "claude-haiku-5-5", "display_name": "Claude Haiku 5.5", "created_at": "2026-09-01T00:00:00.000Z",
         "lifecycle": "active", "line": "haiku", "max_input_tokens": 1000000, "max_tokens": 128000,
         "capabilities": {"structured_outputs": {"supported": true}, "image_input": {"supported": true},
                          "effort": {"supported": true, "low": {"supported": true}, "medium": {"supported": true},
                                     "high": {"supported": true}, "xhigh": {"supported": true}, "max": {"supported": true}}}},
        {"type": "model", "id": "claude-sonnet-5", "display_name": "Claude Sonnet 5", "created_at": "2026-05-01T00:00:00Z",
         "deprecated_at": "2026-10-01T00:00:00Z", "lifecycle": "deprecated", "line": "sonnet", "max_tokens": 4096,
         "retires_at": "2027-05-01T00:00:00Z",
         "capabilities": {"structured_outputs": {"supported": true}, "image_input": {"supported": false},
                          "effort": {"supported": true, "low": {"supported": false}, "medium": {"supported": true},
                                     "high": {"supported": true}, "max": {"supported": false}}}},
        {"type": "model", "id": "claude-haiku-4-5-20251001", "display_name": "Claude Haiku 4.5", "created_at": "2025-10-01T00:00:00Z",
         "lifecycle": "active", "line": "haiku", "max_tokens": 64000,
         "capabilities": {"structured_outputs": {"supported": true}, "image_input": {"supported": true},
                          "effort": {"supported": false, "low": {"supported": false}, "medium": {"supported": false},
                                     "high": {"supported": false}, "max": {"supported": false}}}},
        {"type": "model", "id": "claude-sonnet-4", "display_name": "Claude Sonnet 4", "created_at": "2025-05-14T00:00:00Z",
         "lifecycle": "retired", "line": "sonnet", "capabilities": null},
        {"type": "model", "id": "claude-nova-1", "created_at": "2026-08-01T00:00:00Z", "lifecycle": "active", "line": "nova"},
        {"type": "model", "id": "claude-lineless", "display_name": "No Line", "line": null},
        {"type": "model", "display_name": "Entry without an id"}
      ],
      "first_id": "claude-haiku-9-preview",
      "has_more": false,
      "last_id": "claude-lineless"
    }
    """

    static var models: [ClaudeModelInfo] {
        (try? JSONDecoder().decode(ClaudeModelPage.self, from: Data(modelPage.utf8)).models) ?? []
    }

    static func model(_ id: String) -> ClaudeModelInfo {
        models.first { $0.id == id }!
    }

    static func message(text: String, stopReason: String = "end_turn", model: String = "claude-haiku-5-5") -> String {
        let escaped = String(decoding: try! JSONEncoder().encode(text), as: UTF8.self)
        return """
        {"id": "msg_01", "type": "message", "role": "assistant", "model": "\(model)",
         "content": [{"type": "thinking", "thinking": "", "signature": "sig"}, {"type": "text", "text": \(escaped)}],
         "stop_reason": "\(stopReason)", "stop_sequence": null,
         "usage": {"input_tokens": 120, "output_tokens": 45, "cache_creation_input_tokens": 700, "cache_read_input_tokens": 0,
                   "cache_creation": {"ephemeral_5m_input_tokens": 700, "ephemeral_1h_input_tokens": 0}}}
        """
    }

    static let goodAnswer = """
    {"whatItIs": "An electricity bill from Acme Power for October", "name": "Acme Power electricity bill",
     "nameConfidence": 140, "folder": "bills", "folderConfidence": 88.0}
    """

    static func error(_ type: String, _ message: String, code: String? = nil) -> String {
        let details = code.map { #", "details": {"error_code": "\#($0)"}"# } ?? ""
        return #"{"type": "error", "error": {"type": "\#(type)", "message": "\#(message)"\#(details)}, "request_id": "req_test_01"}"#
    }
}
