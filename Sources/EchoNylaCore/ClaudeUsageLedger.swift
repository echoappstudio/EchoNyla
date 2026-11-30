import Foundation

// What Claude has been used for, per calendar month, and a rough cost from a small price table.
// The estimate is only a guide: the Claude Console's bill is the real number.

/// Dollars per million tokens for one model.
public struct ClaudePrice: Equatable, Sendable {
    public var input: Double
    public var output: Double
    /// Cache hits and refreshes.
    public var cacheRead: Double
    /// Cache writes with the 5-minute lifetime (the one EchoNyla uses).
    public var cacheWrite: Double

    public init(input: Double, output: Double, cacheRead: Double? = nil, cacheWrite: Double? = nil) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead ?? input * 0.1
        self.cacheWrite = cacheWrite ?? input * 1.25
    }

    /// Prices from Anthropic's pricing table (November 2026), keyed by model id. Haiku 5.5 is at
    /// its price for prompts up to 100,000 tokens, which EchoNyla's prompts always are.
    public static let table: [String: ClaudePrice] = [
        "claude-haiku-5-5": ClaudePrice(input: 0.10, output: 0.50),
        "claude-haiku-4-5": ClaudePrice(input: 1, output: 5),
        "claude-sonnet-5-5": ClaudePrice(input: 2, output: 10, cacheRead: 0.10),
        "claude-sonnet-5": ClaudePrice(input: 2, output: 10),
        "claude-sonnet-4-6": ClaudePrice(input: 3, output: 15),
        "claude-sonnet-4-5": ClaudePrice(input: 3, output: 15),
        "claude-opus-5-5": ClaudePrice(input: 4, output: 20, cacheRead: 0.20),
        "claude-opus-5": ClaudePrice(input: 5, output: 25),
        "claude-opus-4-8": ClaudePrice(input: 5, output: 25),
        "claude-opus-4-7": ClaudePrice(input: 5, output: 25),
        "claude-opus-4-6": ClaudePrice(input: 5, output: 25),
        "claude-fable-5-2": ClaudePrice(input: 8, output: 40, cacheRead: 0.20),
        "claude-fable-5-1": ClaudePrice(input: 10, output: 50, cacheRead: 0.25),
        "claude-fable-5": ClaudePrice(input: 10, output: 50)
    ]

    /// The price for a model id, also for a dated id such as "claude-haiku-4-5-20251001".
    /// Nil for a model not in the table: then only tokens are shown.
    public static func forModel(_ id: String) -> ClaudePrice? {
        if let price = table[id] { return price }
        let dated = table.keys.filter { key in
            // Only a dated snapshot of the same model ("claude-haiku-5-5-20261001"), never a newer
            // version that happens to share the start ("claude-sonnet-5" vs "claude-sonnet-5-6").
            id.hasPrefix(key + "-") && id.dropFirst(key.count + 1).count == 8 && id.dropFirst(key.count + 1).allSatisfy(\.isNumber)
        }
        return dated.max { $0.count < $1.count }.flatMap { table[$0] }
    }

    public func cost(of usage: ClaudeTokenCounts) -> Double {
        (Double(usage.inputTokens) * input + Double(usage.outputTokens) * output
            + Double(usage.cacheReadInputTokens) * cacheRead + Double(usage.cacheCreationInputTokens) * cacheWrite) / 1_000_000
    }
}

/// Calls and tokens for one model in one month.
public struct ClaudeTokenCounts: Codable, Equatable, Sendable {
    /// File questions sent.
    public var files: Int
    /// Every call sent (files, groups, notes, searches).
    public var calls: Int
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheCreationInputTokens: Int
    public var cacheReadInputTokens: Int

    public init(files: Int = 0, calls: Int = 0, inputTokens: Int = 0, outputTokens: Int = 0, cacheCreationInputTokens: Int = 0,
                cacheReadInputTokens: Int = 0) {
        self.files = files
        self.calls = calls
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheCreationInputTokens = cacheCreationInputTokens
        self.cacheReadInputTokens = cacheReadInputTokens
    }

    enum CodingKeys: String, CodingKey {
        case files, calls, inputTokens, outputTokens, cacheCreationInputTokens, cacheReadInputTokens
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func int(_ key: CodingKeys) -> Int { ((try? container.decodeIfPresent(Int.self, forKey: key)) ?? nil) ?? 0 }
        files = int(.files)
        calls = int(.calls)
        inputTokens = int(.inputTokens)
        outputTokens = int(.outputTokens)
        cacheCreationInputTokens = int(.cacheCreationInputTokens)
        cacheReadInputTokens = int(.cacheReadInputTokens)
    }

    public var totalTokens: Int { Self.sum(Self.sum(inputTokens, outputTokens), Self.sum(cacheCreationInputTokens, cacheReadInputTokens)) }

    mutating func add(_ usage: ClaudeUsage, kind: ClaudeCall.Kind) {
        // Added without overflowing, whatever a reply or a saved file says.
        calls = Self.sum(calls, 1)
        if kind == .file { files = Self.sum(files, 1) }
        inputTokens = Self.sum(inputTokens, usage.inputTokens)
        outputTokens = Self.sum(outputTokens, usage.outputTokens)
        cacheCreationInputTokens = Self.sum(cacheCreationInputTokens, usage.cacheCreationInputTokens)
        cacheReadInputTokens = Self.sum(cacheReadInputTokens, usage.cacheReadInputTokens)
    }

    static func sum(_ a: Int, _ b: Int) -> Int {
        let (value, overflow) = max(a, 0).addingReportingOverflow(max(b, 0))
        return overflow ? Int.max : value
    }
}

/// A rough cost for a month.
public struct ClaudeCostEstimate: Equatable, Sendable {
    /// Dollars for the models with a known price.
    public var dollars: Double
    /// Models used that have no price in the table: their tokens aren't in `dollars`.
    public var unpricedModels: [String]

    /// True when every model used has a price.
    public var isComplete: Bool { unpricedModels.isEmpty }
}

/// Use per calendar month ("2026-11") and model id. Saved by the app; months and models it
/// doesn't know yet just add entries.
public struct ClaudeUsageLedger: Codable, Equatable, Sendable {
    public var months: [String: [String: ClaudeTokenCounts]]

    public init(months: [String: [String: ClaudeTokenCounts]] = [:]) {
        self.months = months
    }

    enum CodingKeys: String, CodingKey { case months }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        months = ((try? container.decodeIfPresent([String: [String: ClaudeTokenCounts]].self, forKey: .months)) ?? nil) ?? [:]
    }

    public static func monthKey(for date: Date, calendar: Calendar = .current) -> String {
        // Always Gregorian ("2026-11"), in the Mac's time zone, so a Buddhist or Japanese calendar
        // setting doesn't hide past months.
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    public mutating func record(_ usage: ClaudeUsage, modelID: String, kind: ClaudeCall.Kind, date: Date, calendar: Calendar = .current) {
        let month = Self.monthKey(for: date, calendar: calendar)
        months[month, default: [:]][modelID, default: ClaudeTokenCounts()].add(usage, kind: kind)
    }

    /// Per model, for the month that holds `date`.
    public func month(of date: Date, calendar: Calendar = .current) -> [String: ClaudeTokenCounts] {
        months[Self.monthKey(for: date, calendar: calendar)] ?? [:]
    }

    /// All models together, for the month that holds `date`.
    public func total(of date: Date, calendar: Calendar = .current) -> ClaudeTokenCounts {
        month(of: date, calendar: calendar).values.reduce(into: ClaudeTokenCounts()) { sum, counts in
            sum.files = ClaudeTokenCounts.sum(sum.files, counts.files)
            sum.calls = ClaudeTokenCounts.sum(sum.calls, counts.calls)
            sum.inputTokens = ClaudeTokenCounts.sum(sum.inputTokens, counts.inputTokens)
            sum.outputTokens = ClaudeTokenCounts.sum(sum.outputTokens, counts.outputTokens)
            sum.cacheCreationInputTokens = ClaudeTokenCounts.sum(sum.cacheCreationInputTokens, counts.cacheCreationInputTokens)
            sum.cacheReadInputTokens = ClaudeTokenCounts.sum(sum.cacheReadInputTokens, counts.cacheReadInputTokens)
        }
    }

    public func estimatedCost(of date: Date, calendar: Calendar = .current) -> ClaudeCostEstimate {
        var dollars = 0.0
        var unpriced: [String] = []
        for (model, counts) in month(of: date, calendar: calendar).sorted(by: { $0.key < $1.key }) {
            if let price = ClaudePrice.forModel(model) { dollars += price.cost(of: counts) } else { unpriced.append(model) }
        }
        return ClaudeCostEstimate(dollars: dollars, unpricedModels: unpriced)
    }
}
