import Foundation

// Building Claude API requests by hand (there is no Swift SDK). One generic structured call
// underlies every kind of question EchoNyla asks: the stable instructions go in a cached system
// block, the per-item text (and a picture) in the user message, and the answer's shape in
// output_config.format.

// MARK: - JSON

/// One key and value of an object whose key order matters (schema properties: structured
/// outputs answer in the order the properties are listed).
public struct ClaudeJSONField: Equatable, Sendable {
    public var key: String
    public var value: ClaudeJSON

    public init(_ key: String, _ value: ClaudeJSON) {
        self.key = key
        self.value = value
    }
}

/// A small JSON value for request bodies and schemas. Written by hand, so the same request always
/// has the same bytes: `.object` keys sorted, `.orderedObject` keys in their order.
public indirect enum ClaudeJSON: Codable, Equatable, Sendable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case null
    case array([ClaudeJSON])
    case object([String: ClaudeJSON])
    case orderedObject([ClaudeJSONField])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Int.self) { self = .int(value) }
        else if let value = try? container.decode(Double.self) { self = .double(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([ClaudeJSON].self) { self = .array(value) }
        else { self = .object(try container.decode([String: ClaudeJSON].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .null: try container.encodeNil()
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .orderedObject(let fields):
            try container.encode(Dictionary(fields.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first }))
        }
    }

    public subscript(key: String) -> ClaudeJSON? {
        switch self {
        case .object(let object): return object[key]
        case .orderedObject(let fields): return fields.first { $0.key == key }?.value
        default: return nil
        }
    }

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    /// The JSON text, with keys in a fixed order.
    public func encoded() throws -> Data {
        var out = ""
        try write(to: &out)
        return Data(out.utf8)
    }

    private func write(to out: inout String) throws {
        switch self {
        case .string(let value): out += try Self.fragment(value)
        case .int(let value): out += String(value)
        case .double(let value): out += try Self.fragment(value)
        case .bool(let value): out += value ? "true" : "false"
        case .null: out += "null"
        case .array(let values):
            out += "["
            for (index, value) in values.enumerated() {
                if index > 0 { out += "," }
                try value.write(to: &out)
            }
            out += "]"
        case .object(let object):
            try Self.writeObject(object.sorted { $0.key < $1.key }.map { ClaudeJSONField($0.key, $0.value) }, to: &out)
        case .orderedObject(let fields):
            try Self.writeObject(fields, to: &out)
        }
    }

    private static func writeObject(_ fields: [ClaudeJSONField], to out: inout String) throws {
        out += "{"
        for (index, field) in fields.enumerated() {
            if index > 0 { out += "," }
            out += try fragment(field.key) + ":"
            try field.value.write(to: &out)
        }
        out += "}"
    }

    private static func fragment<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}

/// Small helpers for writing schemas.
public enum ClaudeSchema {
    public static func string(_ description: String? = nil) -> ClaudeJSON {
        withDescription(["type": .string("string")], description)
    }

    public static func integer(_ description: String? = nil) -> ClaudeJSON {
        withDescription(["type": .string("integer")], description)
    }

    public static func boolean(_ description: String? = nil) -> ClaudeJSON {
        withDescription(["type": .string("boolean")], description)
    }

    public static func choice(_ values: [String], _ description: String? = nil) -> ClaudeJSON {
        withDescription(["type": .string("string"), "enum": .array(values.map(ClaudeJSON.string))], description)
    }

    public static func array(of items: ClaudeJSON, _ description: String? = nil) -> ClaudeJSON {
        withDescription(["type": .string("array"), "items": items], description)
    }

    /// An object whose properties are all required, in this order, and nothing else
    /// (`additionalProperties: false`, which structured outputs require).
    public static func object(_ properties: KeyValuePairs<String, ClaudeJSON>, _ description: String? = nil) -> ClaudeJSON {
        withDescription([
            "type": .string("object"),
            "properties": .orderedObject(properties.map { ClaudeJSONField($0.key, $0.value) }),
            "required": .array(properties.map { .string($0.key) }),
            "additionalProperties": .bool(false)
        ], description)
    }

    private static func withDescription(_ object: [String: ClaudeJSON], _ description: String?) -> ClaudeJSON {
        var object = object
        if let description { object["description"] = .string(description) }
        return .object(object)
    }
}

// MARK: - The key

/// A Claude API key. It never shows up in descriptions, debug output, reflection or logs; only
/// the request builder reads it, to set the `x-api-key` header.
public struct ClaudeAPIKey: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let secret: String

    /// Nil for an empty key. Spaces and line breaks around a pasted key are dropped.
    public init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        secret = trimmed
    }

    public var description: String { "ClaudeAPIKey(redacted)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }

    /// Takes the key out of text that might echo it back (an error message), just in case.
    func scrub(_ text: String?) -> String? {
        text?.replacingOccurrences(of: secret, with: "[redacted]")
    }
}

// MARK: - Pictures

/// A picture to send with a question: JPEG, PNG, GIF or WebP bytes, at most 5 MB once base64-encoded.
public struct ClaudePicture: Sendable, Equatable {
    public enum MediaType: String, Sendable, Equatable, CaseIterable {
        case jpeg = "image/jpeg"
        case png = "image/png"
        case gif = "image/gif"
        case webp = "image/webp"
    }

    /// The API's limit per picture, measured on the base64 text.
    public static let maxBase64Bytes = 5 * 1024 * 1024

    public let data: Data
    public let mediaType: MediaType

    /// Nil when the picture is empty or too big for the API; the app makes a smaller one first.
    public init?(data: Data, mediaType: MediaType) {
        guard !data.isEmpty, Self.base64Length(of: data.count) <= Self.maxBase64Bytes else { return nil }
        self.data = data
        self.mediaType = mediaType
    }

    static func base64Length(of byteCount: Int) -> Int { (byteCount + 2) / 3 * 4 }
}

// MARK: - The generic call

/// What one answer should look like.
public enum ClaudeOutput: Equatable, Sendable {
    /// JSON in this shape, through structured outputs.
    case json(schema: ClaudeJSON)
    /// Plain text (a short note).
    case text
}

/// One question to Claude, of any kind.
public struct ClaudeCall: Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case file, groups, folderNote, search }

    public var kind: Kind
    /// The same for every item of a batch: sent as a cached system block.
    public var instructions: String
    /// About this one item.
    public var userText: String
    public var picture: ClaudePicture?
    public var output: ClaudeOutput
    /// Room for thinking and the answer. Capped at the model's own limit.
    public var maxTokens: Int

    public static let defaultMaxTokens = 8_000

    public init(kind: Kind, instructions: String, userText: String, picture: ClaudePicture? = nil, output: ClaudeOutput,
                maxTokens: Int = ClaudeCall.defaultMaxTokens) {
        self.kind = kind
        self.instructions = instructions
        self.userText = userText
        self.picture = picture
        self.output = output
        self.maxTokens = maxTokens
    }
}

// MARK: - Requests

public enum ClaudeRequestBuilder {
    public static let baseURL = URL(string: "https://api.anthropic.com")!
    public static let apiVersion = "2026-10-21"
    public static let timeout: TimeInterval = 60
    /// The longest any one answer may take; the session allows this much.
    public static let longestTimeout: TimeInterval = 300

    /// More effort means more thinking before the answer, so it may take longer.
    public static func timeout(for effort: ClaudeEffort?) -> TimeInterval {
        switch effort {
        case .high?: return 180
        case .xhigh?, .max?: return longestTimeout
        default: return 90
        }
    }

    /// Thinking counts toward max_tokens, so higher effort gets more room. Only what's used is billed.
    public static func maxTokens(for effort: ClaudeEffort?, wanted: Int) -> Int {
        switch effort {
        case .high?: return max(wanted, 16_000)
        case .xhigh?, .max?: return max(wanted, 32_000)
        default: return wanted
        }
    }

    /// GET /v1/models, up to 1,000 at a time. Retired models aren't listed (the API's default).
    public static func modelsRequest(key: ClaudeAPIKey, afterID: String? = nil) -> URLRequest {
        var components = URLComponents(url: baseURL.appendingPathComponent("v1/models"), resolvingAgainstBaseURL: false)!
        var items = [URLQueryItem(name: "limit", value: "1000")]
        if let afterID { items.append(URLQueryItem(name: "after_id", value: afterID)) }
        components.queryItems = items
        var request = URLRequest(url: components.url!, timeoutInterval: timeout)
        request.httpMethod = "GET"
        setHeaders(&request, key: key)
        return request
    }

    /// POST /v1/messages for one call.
    public static func messageRequest(_ call: ClaudeCall, model: ClaudeModelInfo, effort: ClaudeEffort?, key: ClaudeAPIKey) throws -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/messages"), timeoutInterval: timeout(for: effort))
        request.httpMethod = "POST"
        setHeaders(&request, key: key)
        request.httpBody = try body(call, model: model, effort: effort).encoded()
        return request
    }

    /// The request body. No temperature, top_p or top_k (removed in this API version), no
    /// thinking (adaptive by default) and no fallbacks.
    public static func body(_ call: ClaudeCall, model: ClaudeModelInfo, effort: ClaudeEffort?) -> ClaudeJSON {
        var content: [ClaudeJSON] = [.object(["type": .string("text"), "text": .string(call.userText)])]
        // After the text: the question says "A picture of the file comes after these facts."
        if let picture = call.picture {
            content.append(.object([
                "type": .string("image"),
                "source": .object([
                    "type": .string("base64"),
                    "media_type": .string(picture.mediaType.rawValue),
                    "data": .string(picture.data.base64EncodedString())
                ])
            ]))
        }
        var outputConfig: [String: ClaudeJSON] = [:]
        if case .json(let schema) = call.output {
            outputConfig["format"] = .object(["type": .string("json_schema"), "schema": schema])
        }
        if let effort { outputConfig["effort"] = .string(effort.rawValue) }
        var body: [String: ClaudeJSON] = [
            "model": .string(model.id),
            "max_tokens": .int(maxTokens(maxTokens(for: effort, wanted: call.maxTokens), model: model)),
            "system": .array([.object([
                "type": .string("text"),
                "text": .string(call.instructions),
                "cache_control": .object(["type": .string("ephemeral")])
            ])]),
            "messages": .array([.object(["role": .string("user"), "content": .array(content)])])
        ]
        if !outputConfig.isEmpty { body["output_config"] = .object(outputConfig) }
        return .object(body)
    }

    static func maxTokens(_ wanted: Int, model: ClaudeModelInfo) -> Int {
        guard let limit = model.maxTokens, limit > 0 else { return wanted }
        return min(wanted, limit)
    }

    private static func setHeaders(_ request: inout URLRequest, key: ClaudeAPIKey) {
        request.setValue(key.secret, forHTTPHeaderField: "x-api-key")
        request.setValue(apiVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("application/json", forHTTPHeaderField: "accept")
    }
}
