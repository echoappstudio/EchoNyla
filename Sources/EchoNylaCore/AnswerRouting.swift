import Foundation

// Which model answers: Claude when the person turned it on and it's working, Apple Intelligence
// otherwise. One failed call never retries and never tries another Claude model: the item goes
// to Apple, and for problems that will repeat, Claude pauses for a while. One pause covers every
// kind of question.

// MARK: - Where an answer came from

public enum ModelProvider: String, Codable, Sendable {
    case apple, claude
}

/// Why Claude didn't answer something it could have answered.
public enum ClaudeSkipReason: String, Codable, Sendable, CaseIterable {
    // The setup is incomplete: nothing was sent.
    case noKey, modelUnavailable, effortNotSupported
    // Claude was tried, or is paused after one of these.
    case outOfCredits, badKey, forbidden, modelMissing, rateLimited, overloaded, unreachable, badRequest
    // Only this item went to Apple.
    case refused, cutOff, badAnswer, timedOut

    init(_ kind: ClaudeFailureKind) {
        switch kind {
        case .outOfCredits: self = .outOfCredits
        case .badKey: self = .badKey
        case .forbidden: self = .forbidden
        case .modelMissing: self = .modelMissing
        case .rateLimited: self = .rateLimited
        case .overloaded: self = .overloaded
        case .unreachable: self = .unreachable
        case .badRequest: self = .badRequest
        case .refused: self = .refused
        case .cutOff: self = .cutOff
        case .badAnswer: self = .badAnswer
        case .timedOut: self = .timedOut
        }
    }
}

/// Where an answer came from and what left the Mac. Every field is optional, so saved entries from
/// older versions (or with values added later) still load.
public struct AnswerProvenance: Codable, Equatable, Sendable {
    public var provider: ModelProvider?
    public var modelID: String?
    public var modelDisplayName: String?
    /// The effort sent ("low"), nil when none was sent.
    public var effort: String?
    /// True when words read from inside the file were sent to Claude (nil for questions not about one file).
    public var sentText: Bool?
    /// True when a picture of the file was sent to Claude.
    public var sentPicture: Bool?
    /// Set when Claude is on but this answer came from Apple.
    public var fallbackReason: ClaudeSkipReason?
    public var date: Date?

    public init(provider: ModelProvider?, modelID: String? = nil, modelDisplayName: String? = nil, effort: String? = nil,
                sentText: Bool? = nil, sentPicture: Bool? = nil, fallbackReason: ClaudeSkipReason? = nil, date: Date? = nil) {
        self.provider = provider
        self.modelID = modelID
        self.modelDisplayName = modelDisplayName
        self.effort = effort
        self.sentText = sentText
        self.sentPicture = sentPicture
        self.fallbackReason = fallbackReason
        self.date = date
    }

    /// An answer from Apple Intelligence on this Mac: nothing was sent anywhere.
    public static func apple(date: Date) -> AnswerProvenance {
        AnswerProvenance(provider: .apple, sentText: false, sentPicture: false, date: date)
    }

    enum CodingKeys: String, CodingKey {
        case provider, modelID, modelDisplayName, effort, sentText, sentPicture, fallbackReason, date
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        provider = (try? container.decodeIfPresent(ModelProvider.self, forKey: .provider)) ?? nil
        modelID = (try? container.decodeIfPresent(String.self, forKey: .modelID)) ?? nil
        modelDisplayName = (try? container.decodeIfPresent(String.self, forKey: .modelDisplayName)) ?? nil
        effort = (try? container.decodeIfPresent(String.self, forKey: .effort)) ?? nil
        sentText = (try? container.decodeIfPresent(Bool.self, forKey: .sentText)) ?? nil
        sentPicture = (try? container.decodeIfPresent(Bool.self, forKey: .sentPicture)) ?? nil
        fallbackReason = (try? container.decodeIfPresent(ClaudeSkipReason.self, forKey: .fallbackReason)) ?? nil
        date = (try? container.decodeIfPresent(Date.self, forKey: .date)) ?? nil
    }
}

/// An answer with where it came from, and the tokens it cost when Claude answered.
public struct Routed<Value: Sendable>: Sendable {
    public var value: Value
    public var provenance: AnswerProvenance
    public var usage: ClaudeUsage?

    public init(value: Value, provenance: AnswerProvenance, usage: ClaudeUsage? = nil) {
        self.value = value
        self.provenance = provenance
        self.usage = usage
    }
}

extension Routed: Equatable where Value: Equatable {}

// MARK: - Answering

/// Anything that can answer the file question: Apple Intelligence, Claude, or the router choosing.
public protocol FileAnswering: Sendable {
    func answer(_ input: FileAnswerInput) async throws -> Routed<ModelAnswer>
}

/// Every kind of question. The app's Apple Intelligence provider implements this, and so does the router.
public protocol ModelAnswering: FileAnswering {
    func groups(_ question: GroupsQuestion) async throws -> Routed<GroupsAnswer>
    func folderNote(_ question: NoteQuestion) async throws -> Routed<String>
    func search(_ question: SearchQuestion) async throws -> Routed<SearchAnswer>
}

// MARK: - Settings, pauses and status

/// The person's Claude settings (the key is kept apart, in the Keychain).
public struct ClaudeSettings: Codable, Equatable, Sendable {
    public var isOn: Bool
    public var choice: ClaudeModelChoice
    public var effort: ClaudeEffort

    public init(isOn: Bool = false, choice: ClaudeModelChoice = .appDefault, effort: ClaudeEffort = .appDefault) {
        self.isOn = isOn
        self.choice = choice
        self.effort = effort
    }

    enum CodingKeys: String, CodingKey { case isOn, choice, effort }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isOn = ((try? container.decodeIfPresent(Bool.self, forKey: .isOn)) ?? nil) ?? false
        choice = ((try? container.decodeIfPresent(ClaudeModelChoice.self, forKey: .choice)) ?? nil) ?? .appDefault
        effort = ((try? container.decodeIfPresent(ClaudeEffort.self, forKey: .effort)) ?? nil) ?? .appDefault
    }
}

/// How long Claude rests after a failure.
public enum ClaudePausePolicy {
    public enum Length: Equatable, Sendable {
        /// Only this item goes to Apple.
        case noPause
        case seconds(TimeInterval)
        /// Until the person changes something, taps Try Again, or the app starts again.
        case untilPersonActs
    }

    public static func length(for kind: ClaudeFailureKind) -> Length {
        switch kind {
        case .outOfCredits: return .seconds(3600)
        case .unreachable: return .seconds(600)
        case .overloaded: return .seconds(120)
        case .rateLimited(let retryAfter): return .seconds(min(retryAfter.flatMap { $0 > 0 ? $0 : nil } ?? 60, 3600))
        case .badKey, .forbidden, .modelMissing, .badRequest: return .untilPersonActs
        case .refused, .cutOff, .badAnswer, .timedOut: return .noPause
        }
    }
}

public struct ClaudePause: Equatable, Sendable {
    public var reason: ClaudeSkipReason
    public var since: Date
    /// Nil: until the person acts. Once this has passed, the next item is the one test call.
    public var until: Date?
}

/// For the one Claude status line in the app.
public enum ClaudeStatus: Equatable, Sendable {
    case off
    /// On and answering with this model.
    case on(model: ClaudeModelInfo, effort: ClaudeEffort?)
    /// On, but nothing can be sent until the setup is fixed (no key, model or effort problem).
    case needsSetup(ClaudeSkipReason)
    /// Paused: Apple answers. `until` nil means until the person acts.
    case paused(ClaudeSkipReason, until: Date?)
    /// The pause is over; the next item is a single test call.
    case readyToTest(after: ClaudeSkipReason)
}

// MARK: - The router

public actor ClaudeRouter: ModelAnswering {
    private let client: ClaudeClient
    private let apple: any ModelAnswering
    private let clock: @Sendable () -> Date
    private let calendar: Calendar

    public private(set) var settings = ClaudeSettings()
    private var key: ClaudeAPIKey?
    public private(set) var models: [ClaudeModelInfo] = []
    public private(set) var pause: ClaudePause?
    /// The last failure, for diagnostics (never holds the key).
    public private(set) var lastFailure: ClaudeFailure?
    public private(set) var ledger: ClaudeUsageLedger
    /// The epoch of the one test call that is out, if any. A test started before the person acted
    /// can't end or keep the pause (its answer is about the old setup), so it doesn't hold the slot.
    private var testEpoch: Int?
    /// Bad requests in a row. One file the API won't take goes to Apple by itself; several in a
    /// row mean something is wrong with every request, so Claude pauses until the person acts.
    private var badRequestsInRow = 0
    public static let badRequestsBeforePause = 3
    /// Slow replies in a row. One is a long think; several mean Anthropic or the connection is
    /// stalled, so Claude pauses briefly instead of making every file wait out the timeout.
    private var timeoutsInRow = 0
    public static let timeoutsBeforePause = 3
    public static let timeoutPause: TimeInterval = 120
    /// Goes up whenever the person acts (new settings or key, Try Again, a relaunch). A call that
    /// started before then answers for its own file but can't pause Claude: it used the old setup.
    private var epoch = 0

    public init(client: ClaudeClient, apple: any ModelAnswering, ledger: ClaudeUsageLedger = ClaudeUsageLedger(),
                calendar: Calendar = .current, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.client = client
        self.apple = apple
        self.ledger = ledger
        self.calendar = calendar
        self.clock = clock
    }

    /// New settings, key or model list. A change to the settings or key (the person acting) clears a
    /// pause that waits for them, and a new key clears any pause.
    public func update(settings: ClaudeSettings, key: ClaudeAPIKey?, models: [ClaudeModelInfo]) {
        // A new model list (a background refresh) isn't the person acting.
        let changed = settings != self.settings || key != self.key
        let keyChanged = key != self.key
        // ...but it can change which model the choice comes to ("Latest Haiku" after a release, or
        // after Refresh Models once a model was retired). Calls to the old model then say nothing
        // about the new one, and a "model is gone" pause is over.
        let modelChanged = settings.choice.resolve(in: models).model?.id != self.settings.choice.resolve(in: self.models).model?.id
        self.settings = settings
        self.key = key
        self.models = models
        if !changed, modelChanged {
            epoch += 1
            badRequestsInRow = 0
            timeoutsInRow = 0
            if pause?.reason == .modelMissing { pause = nil }
        }
        if changed {
            epoch += 1
            badRequestsInRow = 0
            timeoutsInRow = 0
            // A new key is a fresh start (it may be another account, or one just topped up).
            if keyChanged || pause?.until == nil { pause = nil }
            // What went wrong with the old key (refused, not allowed) says nothing about the new one.
            if keyChanged { lastFailure = nil }
        }
    }

    /// The model list was refused for this key (wrong or not allowed): Claude waits for the person,
    /// as it would after a file was refused.
    public func noteKeyProblem(_ failure: ClaudeFailure) {
        guard failure.kind == .badKey || failure.kind == .forbidden else { return }
        lastFailure = failure
        pause = ClaudePause(reason: ClaudeSkipReason(failure.kind), since: clock(), until: nil)
    }

    /// The model list came back for this key, so Anthropic takes it: a "refused the key" pause and
    /// failure from before (the same key pasted again after fixing it at Anthropic) are over.
    public func noteKeyAccepted() {
        if lastFailure?.kind == .badKey { lastFailure = nil }
        if pause?.reason == .badKey {
            pause = nil
            epoch += 1
        }
    }

    /// The Mac is back online: a pause for "couldn't reach Anthropic" ends, and the next item tests Claude.
    /// So does a pause for slow replies: connections lost when Wi-Fi drops count as slow replies.
    public func networkCameBack() {
        guard let current = pause, current.reason == .unreachable || current.reason == .timedOut,
              let until = current.until, until > clock() else { return }
        pause = ClaudePause(reason: current.reason, since: current.since, until: clock())
    }

    /// Try Again Now: the next item is sent to Claude.
    public func tryAgainNow() {
        pause = nil
        badRequestsInRow = 0
        timeoutsInRow = 0
        epoch += 1
    }

    /// At launch every pause is forgotten.
    public func resetOnLaunch() {
        pause = nil
        lastFailure = nil
        testEpoch = nil
        badRequestsInRow = 0
        timeoutsInRow = 0
        epoch += 1
    }

    public func setLedger(_ ledger: ClaudeUsageLedger) {
        self.ledger = ledger
    }

    /// Status, last failure and use read together, so they always agree.
    public var snapshot: ClaudeRouterSnapshot {
        ClaudeRouterSnapshot(status: status, lastFailure: lastFailure, ledger: ledger)
    }

    public var status: ClaudeStatus {
        guard settings.isOn else { return .off }
        if case .failure(let reason) = setup() { return .needsSetup(reason) }
        if let pause {
            if let until = pause.until, until <= clock() { return .readyToTest(after: pause.reason) }
            return .paused(pause.reason, until: pause.until)
        }
        guard case .success(let ready) = setup() else { return .off }
        return .on(model: ready.model, effort: ready.effort)
    }

    // MARK: Questions

    public func answer(_ input: FileAnswerInput) async throws -> Routed<ModelAnswer> {
        try await route(kind: .file, makeCall: { model in
            var input = input
            // A model that can't see pictures gets the words only (and a question that says so).
            if !model.supportsPictures { input.picture = nil }
            return (ClaudeFileCall.call(input), input.includesFileText, input.picture != nil)
        }, read: ClaudeFileCall.answer(from:), apple: { [apple] in try await apple.answer(input) })
    }

    public func groups(_ question: GroupsQuestion) async throws -> Routed<GroupsAnswer> {
        try await route(kind: .groups, makeCall: { _ in (ClaudeGroupsCall.call(question), nil, false) },
                        read: ClaudeGroupsCall.answer(from:), apple: { [apple] in try await apple.groups(question) })
    }

    public func folderNote(_ question: NoteQuestion) async throws -> Routed<String> {
        try await route(kind: .folderNote, makeCall: { _ in (ClaudeNoteCall.call(question), nil, false) },
                        read: ClaudeNoteCall.answer(from:), apple: { [apple] in try await apple.folderNote(question) })
    }

    public func search(_ question: SearchQuestion) async throws -> Routed<SearchAnswer> {
        try await route(kind: .search, makeCall: { _ in (ClaudeSearchCall.call(question), nil, false) },
                        read: ClaudeSearchCall.answer(from:), apple: { [apple] in try await apple.search(question) })
    }

    // MARK: Routing

    private struct Ready {
        var key: ClaudeAPIKey
        var model: ClaudeModelInfo
        var effort: ClaudeEffort?
    }

    private enum Setup {
        case success(Ready)
        case failure(ClaudeSkipReason)
    }

    private func setup() -> Setup {
        guard let key else { return .failure(.noKey) }
        guard let model = settings.choice.resolve(in: models).model else { return .failure(.modelUnavailable) }
        let effort = ClaudeEffortCheck.check(settings.effort, for: model)
        guard effort.isUsable else { return .failure(.effortNotSupported) }
        return .success(Ready(key: key, model: model, effort: effort.effortToSend))
    }

    /// `makeCall` returns the call plus whether words from inside a file and a picture are in it.
    private func route<Value: Sendable>(kind: ClaudeCall.Kind,
                                        makeCall: (ClaudeModelInfo) -> (ClaudeCall, sentText: Bool?, sentPicture: Bool?),
                                        read: @Sendable (ClaudeReply) throws -> Value,
                                        apple: @Sendable () async throws -> Routed<Value>) async throws -> Routed<Value> {
        guard settings.isOn else { return try await apple() }
        let ready: Ready
        switch setup() {
        case .failure(let reason): return try await fallback(apple, reason: reason)
        case .success(let value): ready = value
        }
        let now = clock()
        var isTest = false
        if let pause {
            guard let until = pause.until, until <= now, testEpoch != epoch else { return try await fallback(apple, reason: pause.reason) }
            isTest = true
            testEpoch = epoch
        }
        let startEpoch = epoch
        // Frees the slot only if a newer test hasn't taken it since.
        defer { if isTest, testEpoch == startEpoch { testEpoch = nil } }

        let (call, sentText, sentPicture) = makeCall(ready.model)
        let provenance = AnswerProvenance(provider: .claude, modelID: ready.model.id, modelDisplayName: ready.model.name,
                                          effort: ready.effort?.rawValue, sentText: sentText, sentPicture: sentPicture, date: now)
        let started = CallStart(isTest: isTest, epoch: startEpoch, at: now)
        // Work out what happened first, and only then fall back to Apple, outside the `do`: an
        // error from Apple must never be taken for Claude failing.
        let failure: ClaudeFailure
        do {
            let reply = try await client.send(call, model: ready.model, effort: ready.effort, key: ready.key)
            record(reply, kind: kind)
            do {
                let value = try read(reply)
                succeeded(started)
                var answered = provenance
                answered.modelID = reply.modelID
                if reply.modelID != ready.model.id { answered.modelDisplayName = models.first { $0.id == reply.modelID }?.name ?? reply.modelID }
                return Routed(value: value, provenance: answered, usage: reply.usage)
            } catch let unusable as ClaudeReplyFailure {
                failure = unusable.failure
            }
        } catch let unusable as ClaudeReplyFailure {
            record(unusable.reply, kind: kind)
            failure = unusable.failure
        } catch let known as ClaudeFailure {
            failure = known
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            failure = ClaudeFailure(kind: .unreachable, message: String(describing: type(of: error)))
        }
        let reason = failed(failure, started)
        return try await fallback(apple, reason: reason)
    }

    private struct CallStart {
        var isTest: Bool
        var epoch: Int
        var at: Date
    }

    /// Claude answered. Only the test call ends a pause: an ordinary call that started before a
    /// pause was set says nothing about whether Claude works now.
    private func succeeded(_ call: CallStart) {
        // A call on the old setup says nothing about the new one.
        guard call.epoch == epoch else { return }
        badRequestsInRow = 0
        timeoutsInRow = 0
        // The key works: an old "refused" or "not allowed" no longer describes it.
        if lastFailure?.kind == .badKey || lastFailure?.kind == .forbidden { lastFailure = nil }
        endPause(testedBy: call)
    }

    /// A test call ends only the pause it was testing, never one set while it was out.
    private func endPause(testedBy call: CallStart) {
        guard call.isTest, let current = pause, current.since <= call.at else { return }
        pause = nil
    }

    /// Claude didn't answer: decides whether to pause, and returns why Apple answers this item.
    private func failed(_ failure: ClaudeFailure, _ call: CallStart) -> ClaudeSkipReason {
        let reason = ClaudeSkipReason(failure.kind)
        // The person acted while this call was out (new key, settings, Try Again): it used the old
        // setup, so it answers for this file only.
        guard call.epoch == epoch else { return reason }
        lastFailure = failure
        let now = clock()
        if case .timedOut = failure.kind {
            timeoutsInRow += 1
            // No reply says nothing about whether Claude works now: a pause being tested stays
            // (the next item is the test again), rather than letting every file through at once.
            guard timeoutsInRow >= Self.timeoutsBeforePause else { return reason }
            timeoutsInRow = 0
            let newPause = ClaudePause(reason: reason, since: now, until: now.addingTimeInterval(Self.timeoutPause))
            // A longer pause set while this call was out (a refused key, no credits) stays.
            if let current = pause, current.since >= call.at, Self.lasts(current, longerThan: newPause) { return reason }
            pause = newPause
            return reason
        }
        timeoutsInRow = 0
        if case .badRequest = failure.kind {
            badRequestsInRow += 1
            if badRequestsInRow < Self.badRequestsBeforePause {
                endPause(testedBy: call)
                return reason
            }
        } else {
            badRequestsInRow = 0
        }
        let newPause: ClaudePause?
        switch ClaudePausePolicy.length(for: failure.kind) {
        case .noPause:
            // Claude was reached, so a test call after a pause has passed.
            endPause(testedBy: call)
            return reason
        case .seconds(let seconds):
            newPause = ClaudePause(reason: reason, since: now, until: now.addingTimeInterval(seconds))
        case .untilPersonActs:
            newPause = ClaudePause(reason: reason, since: now, until: nil)
        }
        // A pause set by another call while this one was out stays if it lasts longer.
        if let current = pause, current.since >= call.at, Self.lasts(current, longerThan: newPause) { return reason }
        pause = newPause
        return reason
    }

    private static func lasts(_ a: ClaudePause, longerThan b: ClaudePause?) -> Bool {
        guard let b else { return true }
        guard let aUntil = a.until else { return true }
        guard let bUntil = b.until else { return false }
        return aUntil >= bUntil
    }

    private func fallback<Value: Sendable>(_ apple: @Sendable () async throws -> Routed<Value>, reason: ClaudeSkipReason) async throws -> Routed<Value> {
        var answer = try await apple()
        answer.provenance.fallbackReason = reason
        return answer
    }

    private func record(_ reply: ClaudeReply, kind: ClaudeCall.Kind) {
        ledger.record(reply.usage, modelID: reply.modelID, kind: kind, date: clock(), calendar: calendar)
    }
}

/// What the app mirrors from the router after each call.
public struct ClaudeRouterSnapshot: Sendable, Equatable {
    public var status: ClaudeStatus
    public var lastFailure: ClaudeFailure?
    public var ledger: ClaudeUsageLedger
}
