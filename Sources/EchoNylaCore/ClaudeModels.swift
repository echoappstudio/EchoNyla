import Foundation

// The optional Claude provider: which Claude models there are, which one the person chose, and
// which effort levels it takes. Everything here decodes tolerantly: the Models API may add
// fields, lines and lifecycle stages at any time, and old saved caches must still load.

// MARK: - One model from GET /v1/models

/// `{"supported": true}` in the Models API's capability lists.
public struct ClaudeSupport: Codable, Equatable, Sendable {
    public var supported: Bool?

    public init(_ supported: Bool?) { self.supported = supported }

    public init(from decoder: Decoder) throws {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        supported = try? container?.decodeIfPresent(Bool.self, forKey: .supported)
    }

    enum CodingKeys: String, CodingKey { case supported }
}

/// The effort levels, cheapest first. The order is the API's: low < medium < high < xhigh < max.
public enum ClaudeEffort: String, Codable, CaseIterable, Comparable, Sendable {
    case low, medium, high, xhigh, max

    /// EchoNyla's default: naming and filing one file is a short, simple task.
    public static let appDefault: ClaudeEffort = .low

    private var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    public static func < (lhs: ClaudeEffort, rhs: ClaudeEffort) -> Bool { lhs.rank < rhs.rank }
}

/// `capabilities.effort` in the Models API.
public struct ClaudeEffortCapability: Codable, Equatable, Sendable {
    public var supported: Bool?
    /// Per level, whether the model takes it. Levels the API adds later are ignored.
    public var levels: [ClaudeEffort: Bool]

    public init(supported: Bool?, levels: [ClaudeEffort: Bool]) {
        self.supported = supported
        self.levels = levels
    }

    struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        supported = (try? container.decodeIfPresent(Bool.self, forKey: Key(stringValue: "supported"))) ?? nil
        var levels: [ClaudeEffort: Bool] = [:]
        for level in ClaudeEffort.allCases {
            if let support = try? container.decodeIfPresent(ClaudeSupport.self, forKey: Key(stringValue: level.rawValue)),
               let value = support.supported {
                levels[level] = value
            }
        }
        self.levels = levels
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        try container.encodeIfPresent(supported, forKey: Key(stringValue: "supported"))
        for level in ClaudeEffort.allCases {
            if let value = levels[level] { try container.encode(ClaudeSupport(value), forKey: Key(stringValue: level.rawValue)) }
        }
    }
}

/// The capabilities EchoNyla cares about. Others in the API's list are ignored.
public struct ClaudeCapabilities: Codable, Equatable, Sendable {
    public var effort: ClaudeEffortCapability?
    public var imageInput: Bool?
    public var structuredOutputs: Bool?
    public var thinking: Bool?

    public init(effort: ClaudeEffortCapability? = nil, imageInput: Bool? = nil, structuredOutputs: Bool? = nil, thinking: Bool? = nil) {
        self.effort = effort
        self.imageInput = imageInput
        self.structuredOutputs = structuredOutputs
        self.thinking = thinking
    }

    enum CodingKeys: String, CodingKey {
        case effort
        case imageInput = "image_input"
        case structuredOutputs = "structured_outputs"
        case thinking
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        effort = try? container.decodeIfPresent(ClaudeEffortCapability.self, forKey: .effort)
        imageInput = (try? container.decodeIfPresent(ClaudeSupport.self, forKey: .imageInput))?.flatMap { $0.supported }
        structuredOutputs = (try? container.decodeIfPresent(ClaudeSupport.self, forKey: .structuredOutputs))?.flatMap { $0.supported }
        thinking = (try? container.decodeIfPresent(ClaudeSupport.self, forKey: .thinking))?.flatMap { $0.supported }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(effort, forKey: .effort)
        try container.encodeIfPresent(imageInput.map(ClaudeSupport.init), forKey: .imageInput)
        try container.encodeIfPresent(structuredOutputs.map(ClaudeSupport.init), forKey: .structuredOutputs)
        try container.encodeIfPresent(thinking.map(ClaudeSupport.init), forKey: .thinking)
    }
}

/// One Claude model, as the Models API lists it. Saved in the same shape, so a cache written by
/// this version reads back exactly, and dates stay the API's own strings.
public struct ClaudeModelInfo: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var displayName: String?
    /// RFC 3339, as the API sent it.
    public var createdAtText: String?
    /// "active", "deprecated", "retired" or a stage added later. Missing means active (the API's default).
    public var lifecycle: String?
    /// "haiku", "sonnet", "opus", "fable", "mythos" or a line added later; nil when the model has no line.
    public var line: String?
    public var maxInputTokens: Int?
    public var maxTokens: Int?
    public var retiresAtText: String?
    public var capabilities: ClaudeCapabilities?

    public init(id: String, displayName: String? = nil, createdAt: String? = nil, lifecycle: String? = "active", line: String? = nil,
                maxInputTokens: Int? = nil, maxTokens: Int? = nil, retiresAt: String? = nil, capabilities: ClaudeCapabilities? = nil) {
        self.id = id
        self.displayName = displayName
        self.createdAtText = createdAt
        self.lifecycle = lifecycle
        self.line = line
        self.maxInputTokens = maxInputTokens
        self.maxTokens = maxTokens
        self.retiresAtText = retiresAt
        self.capabilities = capabilities
    }

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case createdAt = "created_at"
        case lifecycle, line
        case maxInputTokens = "max_input_tokens"
        case maxTokens = "max_tokens"
        case retiresAt = "retires_at"
        case capabilities
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        displayName = try? container.decodeIfPresent(String.self, forKey: .displayName)
        createdAtText = try? container.decodeIfPresent(String.self, forKey: .createdAt)
        lifecycle = try? container.decodeIfPresent(String.self, forKey: .lifecycle)
        line = try? container.decodeIfPresent(String.self, forKey: .line)
        maxInputTokens = try? container.decodeIfPresent(Int.self, forKey: .maxInputTokens)
        maxTokens = try? container.decodeIfPresent(Int.self, forKey: .maxTokens)
        retiresAtText = try? container.decodeIfPresent(String.self, forKey: .retiresAt)
        capabilities = try? container.decodeIfPresent(ClaudeCapabilities.self, forKey: .capabilities)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(displayName, forKey: .displayName)
        try container.encodeIfPresent(createdAtText, forKey: .createdAt)
        try container.encodeIfPresent(lifecycle, forKey: .lifecycle)
        try container.encodeIfPresent(line, forKey: .line)
        try container.encodeIfPresent(maxInputTokens, forKey: .maxInputTokens)
        try container.encodeIfPresent(maxTokens, forKey: .maxTokens)
        try container.encodeIfPresent(retiresAtText, forKey: .retiresAt)
        try container.encodeIfPresent(capabilities, forKey: .capabilities)
    }

    /// The line, lowercased: the API's `line` when it gives one, else read from an id shaped like
    /// "claude-haiku-5-5" (the word after "claude-"), so "Latest Haiku" still works without it.
    public var family: String? {
        if let line, !line.isEmpty { return line.lowercased() }
        let parts = id.lowercased().split(separator: "-")
        guard parts.count >= 3, parts[0] == "claude", parts[1].allSatisfy(\.isLetter) else { return nil }
        return String(parts[1])
    }

    public var createdAt: Date? { ClaudeDate.parse(createdAtText) }
    public var retiresAt: Date? { ClaudeDate.parse(retiresAtText) }
    /// The name people see: "Claude Haiku 5.5", or the id when the API gave no name.
    public var name: String { (displayName?.isEmpty == false ? displayName : nil) ?? id }

    public var isActive: Bool { (lifecycle ?? "active").lowercased() == "active" }
    public var isDeprecated: Bool { lifecycle?.lowercased() == "deprecated" }
    public var isRetired: Bool { lifecycle?.lowercased() == "retired" }
    /// Structured outputs are on every current model; only an explicit false rules a model out.
    public var supportsStructuredOutputs: Bool { capabilities?.structuredOutputs != false }
    /// Only an explicit false rules pictures out.
    public var supportsPictures: Bool { capabilities?.imageInput != false }

    /// The effort levels this model takes, cheapest first. Empty when it has no effort setting,
    /// and then no effort is sent.
    public var supportedEfforts: [ClaudeEffort] {
        guard let effort = capabilities?.effort, effort.supported != false else { return [] }
        return ClaudeEffort.allCases.filter { effort.levels[$0] == true }
    }
}

enum ClaudeDate {
    static func parse(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
        return try? Date(text, strategy: Date.ISO8601FormatStyle())
    }
}

/// One page of GET /v1/models.
public struct ClaudeModelPage: Decodable, Sendable {
    public var models: [ClaudeModelInfo]
    public var hasMore: Bool
    public var lastID: String?

    enum CodingKeys: String, CodingKey {
        case data
        case hasMore = "has_more"
        case lastID = "last_id"
    }

    /// Skips any one model that can't be read (no id) instead of failing the whole page.
    private struct Lossy: Decodable {
        let model: ClaudeModelInfo?
        init(from decoder: Decoder) throws { model = try? ClaudeModelInfo(from: decoder) }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        models = ((try? container.decodeIfPresent([Lossy].self, forKey: .data)) ?? []).compactMap(\.model)
        hasMore = (try? container.decodeIfPresent(Bool.self, forKey: .hasMore)) ?? false
        lastID = try? container.decodeIfPresent(String.self, forKey: .lastID)
    }
}

// MARK: - The saved list

/// The model list as the app saves it to disk, with when it was fetched.
public struct ClaudeModelCache: Codable, Equatable, Sendable {
    public var models: [ClaudeModelInfo]
    public var fetchedAt: Date?

    public init(models: [ClaudeModelInfo], fetchedAt: Date?) {
        self.models = models
        self.fetchedAt = fetchedAt
    }

    enum CodingKeys: String, CodingKey { case models, fetchedAt }

    private struct Lossy: Decodable {
        let model: ClaudeModelInfo?
        init(from decoder: Decoder) throws { model = try? ClaudeModelInfo(from: decoder) }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        models = ((try? container.decodeIfPresent([Lossy].self, forKey: .models)) ?? []).compactMap(\.model)
        fetchedAt = try? container.decodeIfPresent(Date.self, forKey: .fetchedAt)
    }

    /// True when the list is older than `maxAge` (or was never fetched).
    public func isStale(now: Date, maxAge: TimeInterval = 24 * 3600) -> Bool {
        guard let fetchedAt else { return true }
        return now.timeIntervalSince(fetchedAt) > maxAge
    }
}

// MARK: - Lines and the person's choice

public enum ClaudeLines {
    /// Known lines from cheapest to most capable. Lines the API adds later come after, by name.
    public static let knownOrder = ["haiku", "sonnet", "opus", "fable", "mythos"]

    /// The lines that have at least one model EchoNyla can use (active, structured outputs), in display order.
    public static func available(in models: [ClaudeModelInfo]) -> [String] {
        let lines = Set(models.filter { $0.isActive && $0.supportsStructuredOutputs }.compactMap { $0.family }.filter { !$0.isEmpty })
        let known = knownOrder.filter(lines.contains)
        let others = lines.subtracting(knownOrder).sorted()
        return known + others
    }

    /// "haiku" → "Haiku".
    public static func displayName(_ line: String) -> String {
        line.prefix(1).uppercased() + line.dropFirst()
    }
}

/// Which model the person chose: always the newest of a line, or one exact model.
public enum ClaudeModelChoice: Codable, Equatable, Hashable, Sendable {
    case latest(line: String)
    case pinned(id: String)

    public static let appDefault = ClaudeModelChoice.latest(line: "haiku")
}

/// What a choice comes to with the current model list. A choice that can't be met is reported,
/// never swapped for a different model.
public enum ClaudeModelResolution: Equatable, Sendable {
    case resolved(ClaudeModelInfo)
    /// The pinned model isn't in the list (the list leaves retired models out by default).
    case pinnedMissing(id: String)
    case pinnedRetired(id: String)
    case pinnedLacksStructuredOutputs(id: String)
    /// No active model in that line supports structured outputs.
    case noModelInLine(line: String)

    public var model: ClaudeModelInfo? {
        if case .resolved(let model) = self { return model }
        return nil
    }
}

extension ClaudeModelChoice {
    public func resolve(in models: [ClaudeModelInfo]) -> ClaudeModelResolution {
        switch self {
        case .pinned(let id):
            guard let model = models.first(where: { $0.id == id }) else { return .pinnedMissing(id: id) }
            if model.isRetired { return .pinnedRetired(id: id) }
            if !model.supportsStructuredOutputs { return .pinnedLacksStructuredOutputs(id: id) }
            return .resolved(model)
        case .latest(let line):
            let wanted = line.lowercased()
            let candidates = models.enumerated().filter { _, model in
                model.family == wanted && model.isActive && model.supportsStructuredOutputs
            }
            // Newest by created_at; a model without a date counts as oldest. Ties keep the API's
            // order, which is newest first.
            let best = candidates.min { a, b in
                let dateA = a.element.createdAt ?? .distantPast, dateB = b.element.createdAt ?? .distantPast
                return dateA != dateB ? dateA > dateB : a.offset < b.offset
            }
            guard let best else { return .noModelInLine(line: line) }
            return .resolved(best.element)
        }
    }

    /// The label in the model menu: "Latest Haiku (Claude Haiku 5.5)", "Latest Haiku" when the
    /// list has none, or the pinned model's name.
    public func label(in models: [ClaudeModelInfo]) -> String {
        switch self {
        case .latest(let line):
            let title = "Latest " + ClaudeLines.displayName(line)
            if let model = resolve(in: models).model { return "\(title) (\(model.name))" }
            return title
        case .pinned(let id):
            return models.first(where: { $0.id == id })?.name ?? id
        }
    }
}

// MARK: - Effort

public enum ClaudeEffortCheck: Equatable, Sendable {
    /// Send this effort.
    case send(ClaudeEffort)
    /// The model has no effort setting: send none.
    case modelHasNoEffort
    /// The saved effort isn't one this model takes. Nothing is changed by itself: the person picks again.
    case notSupported(saved: ClaudeEffort, supported: [ClaudeEffort])

    /// The effort to put in the request, when there is one to send.
    public var effortToSend: ClaudeEffort? {
        if case .send(let effort) = self { return effort }
        return nil
    }

    public var isUsable: Bool {
        if case .notSupported = self { return false }
        return true
    }

    public static func check(_ saved: ClaudeEffort, for model: ClaudeModelInfo) -> ClaudeEffortCheck {
        let supported = model.supportedEfforts
        if supported.isEmpty { return .modelHasNoEffort }
        return supported.contains(saved) ? .send(saved) : .notSupported(saved: saved, supported: supported)
    }
}
