import CoreGraphics
import CryptoKit
import EchoNylaCore
import Foundation
import Network
import os

/// Per Claude call: the kind, model, effort, time, tokens, and why it fell back or failed. Never the
/// key, headers, file names or anything read from a file.
let claudeLog = Logger(subsystem: "com.echoapps.echonyla", category: "claude")

/// Claude, the optional second model: its settings, key, model list and status, and the one place
/// every question goes through (`routed`). With Claude off, every question goes to Apple
/// Intelligence exactly as before.
extension AppModel {
    static let claudeSettingsKey = "EchoNyla.claude.settings.v1"

    static var supportFolder: URL { FileInsights.fileURL.deletingLastPathComponent() }
    static var claudeModelsURL: URL { supportFolder.appendingPathComponent("claude-models.json") }
    static var claudeUsageURL: URL { supportFolder.appendingPathComponent("claude-usage.json") }

    static func loadClaudeSettings(from defaults: UserDefaults) -> ClaudeSettings {
        guard let data = defaults.data(forKey: claudeSettingsKey),
              let settings = try? JSONDecoder().decode(ClaudeSettings.self, from: data) else { return ClaudeSettings() }
        return settings
    }

    static func loadClaudeModels() -> ClaudeModelCache? {
        guard let data = try? Data(contentsOf: claudeModelsURL) else { return nil }
        return try? JSONDecoder().decode(ClaudeModelCache.self, from: data)
    }

    static func loadClaudeLedger() -> ClaudeUsageLedger {
        guard let data = try? Data(contentsOf: claudeUsageURL),
              let ledger = try? JSONDecoder().decode(ClaudeUsageLedger.self, from: data) else { return ClaudeUsageLedger() }
        return ledger
    }

    /// One queue, so saves land in the order they were made and an older one never wins.
    private static let writeQueue = DispatchQueue(label: "com.echoapps.echonyla.claude-files", qos: .utility)

    /// Quitting: waits for the Claude files still being written (the use this month).
    static func finishClaudeWrites() {
        writeQueue.sync {}
    }

    private static func write<T: Encodable & Sendable>(_ value: T, to url: URL) {
        writeQueue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(value) { try? data.write(to: url, options: .atomic) }
        }
    }

    // MARK: Who answers

    /// True when Claude will answer the next question (on and working, or due its one test call).
    var claudeAnswers: Bool {
        switch claudeStatus {
        case .on, .readyToTest: return true
        default: return false
        }
    }

    /// The Claude model the person's choice comes to with the saved list, or nil.
    var claudeModel: ClaudeModelInfo? { claudeSettings.choice.resolve(in: claudeModels).model }

    /// Apple Intelligence on this Mac can answer (EchoNyla's AI on, and the model ready).
    var appleReady: Bool { aiEnabled && OnDeviceModel.unavailableReason == nil }

    /// Apple Intelligence will answer the next question: Claude is off, paused or not set up.
    var appleAnswers: Bool { appleReady && !claudeAnswers }

    /// Whether to make a picture of a file that needs one: when Apple's model can look at it, or
    /// the Claude model that will answer takes pictures. (If Claude falls back to Apple on macOS 26,
    /// Apple gets the words only.)
    func picturesWanted(appleOnly: Bool = false) -> Bool {
        if OnDeviceModel.seesPictures { return true }
        return !appleOnly && claudeAnswers && claudeModel?.supportsPictures == true
    }

    /// "Claude Haiku 5.5" or "Apple Intelligence", for one answer.
    static func answeredBy(_ provenance: AnswerProvenance?) -> String {
        guard provenance?.provider == .claude else { return "Apple Intelligence" }
        return provenance?.modelDisplayName ?? provenance?.modelID ?? "Claude"
    }

    // MARK: Launch and settings

    func startClaude() {
        // The key itself is read only when Claude is on; with it off, only whether one is saved.
        if claudeSettings.isOn {
            loadClaudeKey()
        } else {
            claudeHasKey = ClaudeKeychain.hasKey
        }
        watchNetwork()
        Task {
            await router.resetOnLaunch()
            await pushClaudeSettings()
            if claudeSettings.isOn, claudeKey != nil { refreshClaudeModels() }
        }
    }

    /// When the Mac is back online, a "couldn't reach Anthropic" (or dropped-connection) pause ends and the next file tests Claude.
    private func watchNetwork() {
        guard networkWatch == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor [weak self] in
                guard let self, self.claudeSettings.isOn else { return }
                await self.router.networkCameBack()
                await self.syncClaude()
            }
        }
        monitor.start(queue: DispatchQueue(label: "EchoNyla.network"))
        networkWatch = monitor
    }

    /// Sends the settings, key and list to the router and reads its status back.
    /// With EchoNyla's AI off, Claude is off too.
    func pushClaudeSettings() async {
        var settings = claudeSettings
        settings.isOn = settings.isOn && aiEnabled
        await router.update(settings: settings, key: claudeKey, models: claudeModels)
        await syncClaude()
    }

    /// Mirrors the router's status, last failure and use into what SwiftUI watches, and saves the
    /// use when it changed.
    func syncClaude() async {
        claudeSyncCount += 1
        let mine = claudeSyncCount
        let snapshot = await router.snapshot
        // A later sync already ran (or will): its view of the router is newer than this one.
        guard mine == claudeSyncCount else { return }
        let status = snapshot.status, failure = snapshot.lastFailure, ledger = snapshot.ledger
        if status != claudeStatus { claudeStatus = status }
        if failure != claudeLastFailure { claudeLastFailure = failure }
        if ledger != claudeLedger {
            claudeLedger = ledger
            Self.write(ledger, to: Self.claudeUsageURL)
        }
        scheduleClaudeWake(status)
    }

    /// A pause that ends by itself: the status line changes when it does.
    private func scheduleClaudeWake(_ status: ClaudeStatus) {
        claudeWakeTask?.cancel()
        guard case .paused(_, let until?) = status else { return }
        claudeWakeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(max(1, until.timeIntervalSinceNow + 1)))
            guard !Task.isCancelled else { return }
            await syncClaude()
        }
    }

    private func saveClaudeSettings() {
        if let data = try? JSONEncoder().encode(claudeSettings) { defaults.set(data, forKey: Self.claudeSettingsKey) }
        Task { await pushClaudeSettings() }
    }

    func setClaudeOn(_ isOn: Bool) {
        guard claudeSettings.isOn != isOn else { return }
        claudeSettings.isOn = isOn
        // Read even when no key looked saved: the check with Claude off can fail (a locked
        // keychain) and would otherwise ask for a key that is there.
        if isOn, claudeKey == nil { loadClaudeKey() }
        // A failed read says to click Refresh Models, which is hidden with Claude off; turning it back
        // on reads the key again.
        if !isOn { claudeKeyMessage = nil }
        saveClaudeSettings()
        // A list older than a day may name models that have since gone.
        if isOn, claudeKey != nil, claudeModels.isEmpty || ClaudeModelCache(models: claudeModels, fetchedAt: claudeModelsFetchedAt).isStale(now: Date()) {
            refreshClaudeModels()
        }
    }

    /// Reads the saved key. When macOS won't hand it over, the key still shows as saved (so it can be
    /// replaced or removed) and the reason is shown, not "Claude needs a key" alone.
    private func loadClaudeKey() {
        do {
            claudeKey = try ClaudeKeychain.read()
            claudeHasKey = claudeKey != nil
            claudeKeyMessage = nil
        } catch {
            claudeKey = nil
            claudeHasKey = true
            claudeKeyMessage = (error as? ClaudeKeychain.Failure)?.message ?? "Couldn't read the saved key from the Keychain."
        }
    }

    func setClaudeChoice(_ choice: ClaudeModelChoice) {
        claudeSettings.choice = choice
        saveClaudeSettings()
    }

    func setClaudeEffort(_ effort: ClaudeEffort) {
        claudeSettings.effort = effort
        saveClaudeSettings()
    }

    /// True when the key was saved.
    @discardableResult
    func saveClaudeKey(_ raw: String) -> Bool {
        do {
            try ClaudeKeychain.save(raw)
            claudeKey = ClaudeAPIKey(raw)
            claudeHasKey = claudeKey != nil
            claudeKeyMessage = nil
            claudeModelsNote = nil
            // Saving a key is the person acting on "Paste a new key": a pause for a refused key ends
            // even when the same key is pasted again (say, after fixing it at Anthropic).
            Task {
                await router.tryAgainNow()
                await pushClaudeSettings()
            }
            refreshClaudeModels()
            return true
        } catch let failure as ClaudeKeychain.Failure {
            claudeKeyMessage = failure.message
        } catch {
            claudeKeyMessage = "Couldn't save the key."
        }
        return false
    }

    func removeClaudeKey() {
        do {
            try ClaudeKeychain.remove()
            claudeKey = nil
            claudeHasKey = false
            claudeKeyMessage = nil
            claudeModelsNote = nil
            Task { await pushClaudeSettings() }
        } catch let failure as ClaudeKeychain.Failure {
            claudeKeyMessage = failure.message
        } catch {
            claudeKeyMessage = "Couldn't remove the key."
        }
    }

    func claudeTryAgain() {
        Task {
            await router.tryAgainNow()
            await syncClaude()
        }
    }

    /// Fetches the model list. On success it's saved and used; on failure the saved list stays.
    /// A model is never swapped for another: a choice the list can't meet shows as needing setup.
    func refreshClaudeModels() {
        // A saved key macOS wouldn't hand over before: ask for it again.
        if claudeKey == nil, claudeHasKey, claudeSettings.isOn, !claudeRefreshingModels {
            loadClaudeKey()
            if claudeKey != nil { Task { await pushClaudeSettings() } }
        }
        guard let key = claudeKey, !claudeRefreshingModels else { return }
        claudeRefreshingModels = true
        Task {
            let started = ContinuousClock.now
            do {
                let models = try await ClaudeClient().listModels(key: key)
                // The key changed (or was removed) while this was out: its answer is about the old one.
                guard claudeKey == key else {
                    claudeRefreshingModels = false
                    refreshClaudeModels()
                    return
                }
                // Anthropic took the key: an old "refused the key" no longer holds.
                await router.noteKeyAccepted()
                if models.isEmpty {
                    claudeModelsNote = refreshFailedText(nil)
                } else {
                    let now = Date()
                    claudeModels = models
                    claudeModelsFetchedAt = now
                    claudeModelsNote = nil
                    Self.write(ClaudeModelCache(models: models, fetchedAt: now), to: Self.claudeModelsURL)
                }
                claudeLog.info("models: \(models.count, privacy: .public) in \(Self.milliseconds(since: started), privacy: .public) ms")
            } catch let failure as ClaudeFailure {
                guard claudeKey == key else {
                    claudeRefreshingModels = false
                    refreshClaudeModels()
                    return
                }
                claudeModelsNote = refreshFailedText(failure)
                // A refused key is known now, not only after the first file fails.
                await router.noteKeyProblem(failure)
                claudeLog.error("models failed: \(String(describing: failure.kind), privacy: .public) \(failure.errorType ?? "-", privacy: .public) request \(failure.requestID ?? "-", privacy: .public)")
            } catch {
                guard claudeKey == key else {
                    claudeRefreshingModels = false
                    refreshClaudeModels()
                    return
                }
                claudeModelsNote = refreshFailedText(nil)
                claudeLog.error("models failed: \(String(describing: type(of: error)), privacy: .public)")
            }
            claudeRefreshingModels = false
            await pushClaudeSettings()
        }
    }

    private func refreshFailedText(_ failure: ClaudeFailure?) -> String {
        switch failure?.kind {
        case .badKey: return "Anthropic refused the key. Check it, or paste a new one."
        case .forbidden: return "Anthropic says this key isn't allowed to list models."
        default:
            guard let date = claudeModelsFetchedAt, !claudeModels.isEmpty else { return "Couldn't get the model list. Try Refresh Models later." }
            return "Couldn't refresh the model list. Using the list from \(date.formatted(date: .abbreviated, time: .shortened))."
        }
    }

    // MARK: Asking

    /// Every question goes through here: it times the call, mirrors the status afterwards and logs
    /// what happened when Claude is on. Nil when no model could answer (Apple not available while
    /// Claude fell back, a timeout), handled like Apple being unavailable today: no alert.
    func routed<T: Sendable>(_ kind: ClaudeCall.Kind, _ call: () async throws -> Routed<T>) async -> Routed<T>? {
        let claudeWasOn = claudeSettings.isOn
        let failureBefore = claudeLastFailure
        let started = ContinuousClock.now
        let result = try? await call()
        guard claudeWasOn else { return result }
        await syncClaude()
        let ms = Self.milliseconds(since: started)
        let provenance = result?.provenance
        let fallback = provenance?.fallbackReason?.rawValue ?? "-"
        if provenance?.provider == .claude {
            let usage = result?.usage
            claudeLog.info("\(kind.rawValue, privacy: .public): \(provenance?.modelID ?? "-", privacy: .public) effort \(provenance?.effort ?? "-", privacy: .public) \(ms, privacy: .public) ms, tokens in \(usage?.inputTokens ?? 0, privacy: .public) out \(usage?.outputTokens ?? 0, privacy: .public) cache \(usage?.cacheReadInputTokens ?? 0, privacy: .public)/\(usage?.cacheCreationInputTokens ?? 0, privacy: .public)")
        } else if let failure = claudeLastFailure, failure != failureBefore {
            claudeLog.error("\(kind.rawValue, privacy: .public): fell back (\(fallback, privacy: .public)) after \(ms, privacy: .public) ms: \(String(describing: failure.kind), privacy: .public) HTTP \(failure.httpStatus ?? 0, privacy: .public) \(failure.errorType ?? "-", privacy: .public) \(failure.errorCode ?? "-", privacy: .public) request \(failure.requestID ?? "-", privacy: .public)")
        } else {
            claudeLog.info("\(kind.rawValue, privacy: .public): Apple answered (\(fallback, privacy: .public)) in \(ms, privacy: .public) ms\(result == nil ? ", no answer" : "", privacy: .public)")
        }
        return result
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let elapsed = ContinuousClock.now - start
        return Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    }

    /// The file question. `appleOnly` (a file in a Never Touch folder that you asked about
    /// yourself) never reaches Claude.
    func askModel(_ prepared: PreparedFile, url: URL? = nil, instructions: String, folderNames: [String], currentFolderName: String?,
                  examples: [String], appleOnly: Bool = false) async -> Routed<ModelAnswer>? {
        // The same file (same contents, even after a move or rename) asked the same question with the
        // same model and effort: Claude's earlier answer is used, not paid for again.
        let question = [instructions, folderNames.joined(separator: "\u{1}"), currentFolderName ?? "", examples.joined(separator: "\u{1}")]
        let memoryKey = (!appleOnly && claudeAnswers) ? url.flatMap { claudeMemoryKey(for: $0, question: question) } : nil
        if let memoryKey, let known = claudeAnswerMemory[memoryKey] { return known }
        // What the key was made for, to check the answer against: the setup can change while the call
        // is out, and the router may get a change a moment after this side has it.
        let expectedModel = claudeModel
        let expectedEffort = expectedModel.flatMap { ClaudeEffortCheck.check(claudeSettings.effort, for: $0).effortToSend?.rawValue }
        // JPEG or PNG bytes only when Claude will answer and can see pictures, made off the main thread.
        var bytes: ClaudePicture?
        if !appleOnly, claudeAnswers, claudeModel?.supportsPictures == true, PictureNeed.wantedOffDevice(prepared.facts),
           let image = prepared.picture {
            let box = PictureBox(image: image)
            bytes = await Task.detached(priority: .userInitiated) { PictureBytes.make(from: box.image) }.value
        }
        let apple = apple
        let pictureID = apple.register(prepared.picture)
        defer { apple.unregister(pictureID) }
        let input = FileAnswerInput(facts: prepared.facts, instructions: instructions, folderNames: folderNames,
                                    currentFolderName: currentFolderName, examples: examples, picture: bytes, localPictureID: pictureID)
        if appleOnly { return try? await apple.answer(input) }
        let router = router
        let answer = await routed(.file) { try await router.answer(input) }
        // Kept only when it was made by the model and effort the key names, and nothing in the key
        // (the file, the setup) changed while the call was out.
        if let memoryKey, let answer, answer.provenance.provider == .claude, answer.provenance.fallbackReason == nil,
           let expectedModel, answer.provenance.modelID == expectedModel.id, answer.provenance.effort == expectedEffort,
           url.flatMap({ claudeMemoryKey(for: $0, question: question) }) == memoryKey {
            rememberClaudeAnswer(answer, key: memoryKey)
        }
        return answer
    }

    /// The file (disk, file number, size, last change) plus the question, model and effort. Nil when
    /// the file can't be looked at.
    private func claudeMemoryKey(for url: URL, question: [String]) -> String? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        let file = "\(info.st_dev):\(info.st_ino):\(info.st_size):\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
        // The model and effort that will answer, and what it's allowed to see.
        let setup = [claudeModel?.id ?? "-", claudeSettings.effort.rawValue, readContents ? "contents" : "names",
                     picturesWanted() ? "pictures" : "words"].joined(separator: "/")
        let digest = SHA256.hash(data: Data((question + [setup]).joined(separator: "\u{2}").utf8))
        return file + "|" + digest.map { String(format: "%02x", $0) }.joined()
    }

    private func rememberClaudeAnswer(_ answer: Routed<ModelAnswer>, key: String) {
        if claudeAnswerMemory.updateValue(answer, forKey: key) == nil { claudeAnswerOrder.append(key) }
        if claudeAnswerOrder.count > 3000 {
            for old in claudeAnswerOrder.prefix(500) { claudeAnswerMemory[old] = nil }
            claudeAnswerOrder.removeFirst(500)
        }
    }

    /// Ask Again: Claude looks at this file fresh.
    func forgetClaudeAnswers(for url: URL) {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return }
        let prefix = "\(info.st_dev):\(info.st_ino):"
        let gone = claudeAnswerOrder.filter { $0.hasPrefix(prefix) }
        guard !gone.isEmpty else { return }
        for key in gone { claudeAnswerMemory[key] = nil }
        claudeAnswerOrder.removeAll { $0.hasPrefix(prefix) }
    }

    private struct PictureBox: @unchecked Sendable {
        let image: CGImage
    }

    func askGroups(_ prompt: String) async -> Routed<GroupsAnswer>? {
        let router = router
        let question = GroupsQuestion(instructions: OnDeviceModel.groupInstructions, prompt: prompt)
        return await routed(.groups) { try await router.groups(question) }
    }

    /// A folder note: from the folder's name and file names, or (`learned`) from what its files are.
    func askFolderNote(_ prompt: String, learned: Bool = false) async -> Routed<String>? {
        let router = router
        let question = NoteQuestion(instructions: learned ? FolderProfile.noteInstructions : OnDeviceModel.noteInstructions, prompt: prompt)
        return await routed(.folderNote) { try await router.folderNote(question) }
    }

    /// Find in plain words: the model's terms, kept to what the sentence asked for. Nil when no
    /// model is ready or none answered (the simple search is used then).
    func understand(_ sentence: String) async -> (request: FileSearchRequest, by: String)? {
        guard aiReady else { return nil }
        let router = router
        let question = SearchQuestion(instructions: OnDeviceModel.searchInstructions(today: Self.todayText()), prompt: "Find: \(sentence)")
        guard let answer = await routed(.search, { try await router.search(question) }) else { return nil }
        let request = answer.value.request(for: sentence)
        return request.isEmpty ? nil : (request, Self.answeredBy(answer.provenance))
    }

    // MARK: Words for the status line and history

    /// Why Claude didn't answer, as the end of a sentence ("…because the account is out of credits").
    /// `subject` names Claude where the sentence hasn't.
    static func reasonText(_ reason: ClaudeSkipReason, subject: String = "it") -> String {
        switch reason {
        case .noKey: return "there's no key"
        case .modelUnavailable: return "the chosen model isn't available"
        case .effortNotSupported: return "the model doesn't take that effort"
        case .outOfCredits: return "the account is out of credits"
        case .badKey: return "Anthropic refused the key"
        case .forbidden: return "the key isn't allowed to use Claude"
        case .modelMissing: return "the model was retired"
        case .rateLimited: return "Anthropic asked \(subject == "it" ? "it" : subject) to slow down"
        case .overloaded: return "Anthropic is busy"
        case .unreachable: return "\(subject) couldn't reach Anthropic"
        case .badRequest: return "Anthropic rejected the request"
        case .refused: return "\(subject) declined this file"
        case .cutOff: return "\(subject == "it" ? "its" : subject + "'s") answer was cut off"
        case .badAnswer: return "\(subject == "it" ? "its" : subject + "'s") answer couldn't be used"
        case .timedOut: return "\(subject) took too long"
        }
    }

    /// One quiet line: which model answered and what left the Mac.
    static func provenanceText(_ provenance: AnswerProvenance) -> String {
        if provenance.provider == .claude {
            var name = answeredBy(provenance)
            if let effort = provenance.effort.flatMap(ClaudeEffort.init(rawValue:)) {
                name += ", \(ModelProviderSettings.effortName(effort).lowercased()) effort"
            }
            let sent: String
            switch (provenance.sentText, provenance.sentPicture) {
            case (true?, true?): sent = "Sent the text and a picture to Anthropic."
            case (true?, _): sent = "Sent the text to Anthropic."
            case (_, true?): sent = "Sent the name and a picture to Anthropic."
            case (false?, _): sent = "Sent the name and details to Anthropic."
            default: sent = "Sent to Anthropic."
            }
            return name + ". " + sent
        }
        guard let reason = provenance.fallbackReason else { return "Apple Intelligence, on this Mac." }
        return "Apple Intelligence answered, on this Mac, because \(reasonText(reason, subject: "Claude"))."
    }

    /// What happens while Claude can't answer.
    var claudeMeanwhile: String { appleReady ? "Apple Intelligence answers for now." : "No AI answers until that's fixed." }

    /// What the person can do about a pause that waits for them.
    static func pauseHint(_ reason: ClaudeSkipReason) -> String {
        switch reason {
        case .badKey, .forbidden: return "Paste a new key."
        case .modelMissing: return "Pick another model, or click Refresh Models."
        case .outOfCredits: return "Add credits at Anthropic, then click Try Again."
        default: return "Click Try Again when it's fixed."
        }
    }

    /// The one Claude status line, or nil when Claude is off.

    var claudeStatusText: String? {
        let meanwhile = claudeMeanwhile
        switch claudeStatus {
        case .off:
            return nil
        case .on(let model, let effort):
            return "Using \(model.name)\(effort.map { " (\(ModelProviderSettings.effortName($0).lowercased()) effort)" } ?? ""). File details are sent to Anthropic."
        case .needsSetup(let reason):
            switch reason {
            case .noKey: return "Claude needs a key. \(meanwhile)"
            case .effortNotSupported:
                let name = claudeModel?.name ?? "This model"
                return "\(name) doesn't take \(ModelProviderSettings.effortName(claudeSettings.effort).lowercased()) effort. Pick another. \(meanwhile)"
            default:
                if claudeLastFailure?.kind == .badKey { return "Anthropic refused the key. Paste a new one. \(meanwhile)" }
                if claudeLastFailure?.kind == .forbidden { return "Anthropic says this key isn't allowed to use Claude. \(meanwhile)" }
                // No list yet: the model isn't missing, the list is.
                if claudeModels.isEmpty {
                    return claudeRefreshingModels ? "Getting the list of Claude models… \(meanwhile)"
                        : "There's no list of Claude models yet. Use Refresh Models. \(meanwhile)"
                }
                return "The chosen Claude model isn't available. Pick a model. \(meanwhile)"
            }
        case .paused(let reason, let until):
            let when = until.map { " until \($0.formatted(date: .omitted, time: .shortened))" } ?? ""
            let fix = until == nil || reason == .outOfCredits ? " " + Self.pauseHint(reason) : ""
            return "Claude is paused\(when) because \(Self.reasonText(reason)).\(fix) \(meanwhile)"
        case .readyToTest(let reason):
            return "Claude was paused because \(Self.reasonText(reason)). The next file tries it again."
        }
    }

    var claudeIsPaused: Bool {
        if case .paused = claudeStatus { return true }
        return false
    }

    /// "This month: 12 files, about $0.03".
    var claudeUsageText: String {
        let now = Date()
        let total = claudeLedger.total(of: now)
        let files = "\(total.files) file\(total.files == 1 ? "" : "s")"
        guard total.calls > 0 else { return "This month: no files yet." }
        let cost = claudeLedger.estimatedCost(of: now)
        // A few files' worth would round to "about $0.00".
        let dollars = cost.dollars < 0.005 ? "less than $0.01"
            : "about \(cost.dollars.formatted(.currency(code: "USD").precision(.fractionLength(2))))"
        if cost.isComplete {
            return "This month: \(files), \(dollars)."
        }
        if cost.dollars > 0 {
            return "This month: \(files), \(dollars), not counting models EchoNyla has no price for."
        }
        return "This month: \(files) (EchoNyla has no price for this model)."
    }
}
