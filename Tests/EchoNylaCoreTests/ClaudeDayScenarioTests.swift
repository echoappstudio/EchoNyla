import Foundation
import XCTest
@testable import EchoNylaCore

/// A whole day with Claude on, through the router the app uses: what goes to Claude and what to
/// Apple at each step, and the status the app would show. Nothing here touches the network.
final class ClaudeDayScenarioTests: XCTestCase {
    private let input = FileAnswerInput(facts: FileFacts(fileName: "scan0001.pdf", text: "Acme Power electricity bill"),
                                        instructions: "Rules", folderNames: ["Bills"])

    private var good: FakeClaudeTransport.Reply { .http(status: 200, body: ClaudeFixtures.message(text: ClaudeFixtures.goodAnswer), headers: [:]) }
    private var outOfCredits: FakeClaudeTransport.Reply {
        .http(status: 400, body: ClaudeFixtures.error("billing_error", "Your credit balance is too low to access the Claude API."), headers: [:])
    }
    private var modelGone: FakeClaudeTransport.Reply {
        .http(status: 404, body: ClaudeFixtures.error("not_found_error", "model: claude-haiku-5-5"), headers: [:])
    }
    private var badKey: FakeClaudeTransport.Reply {
        .http(status: 401, body: ClaudeFixtures.error("authentication_error", "invalid x-api-key"), headers: [:])
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// What the app does at launch: a new router with the saved use, every pause forgotten, then the
    /// saved settings, key and model list.
    private func launch(transport: FakeClaudeTransport, apple: FakeApple, clock: FakeClock, ledger: ClaudeUsageLedger,
                        key: ClaudeAPIKey, models: [ClaudeModelInfo] = ClaudeFixtures.models) async -> ClaudeRouter {
        let router = ClaudeRouter(client: ClaudeClient(transport: transport), apple: apple, ledger: ledger, calendar: calendar,
                                  clock: { clock.now })
        await router.resetOnLaunch()
        await router.update(settings: ClaudeSettings(isOn: true), key: key, models: models)
        return router
    }

    private func sentModel(_ request: URLRequest?) throws -> String? {
        let body = try XCTUnwrap(request?.httpBody)
        return (try JSONSerialization.jsonObject(with: body) as? [String: Any])?["model"] as? String
    }

    func testADayWithClaude() async throws {
        let transport = FakeClaudeTransport()
        let apple = FakeApple()
        let clock = FakeClock()
        let firstKey = fakeKey
        var router = await launch(transport: transport, apple: apple, clock: clock, ledger: ClaudeUsageLedger(), key: firstKey)
        let haiku = ClaudeFixtures.model("claude-haiku-5-5")
        var status = await router.status
        XCTAssertEqual(status, .on(model: haiku, effort: .low), "saved settings: Latest Haiku, low effort")

        // Clean Up, 50 files. The account runs out of credits on the 21st.
        for _ in 0..<20 { transport.enqueue(good) }
        transport.enqueue(outOfCredits)
        var claudeAnswered = 0, appleAnswered = 0
        for index in 0..<50 {
            let routed = try await router.answer(input)
            if routed.provenance.provider == .claude {
                claudeAnswered += 1
                XCTAssertNil(routed.provenance.fallbackReason)
            } else {
                appleAnswered += 1
                XCTAssertEqual(routed.provenance.fallbackReason, .outOfCredits, "file \(index + 1)")
            }
        }
        XCTAssertEqual(claudeAnswered, 20)
        XCTAssertEqual(appleAnswered, 30)
        XCTAssertEqual(transport.requestCount, 21, "nothing more is sent once the credits ran out")
        XCTAssertEqual(apple.calls, 30)
        status = await router.status
        XCTAssertEqual(status, .paused(.outOfCredits, until: clock.now.addingTimeInterval(3600)))
        var snapshot = await router.snapshot
        XCTAssertEqual(snapshot.ledger.total(of: clock.now, calendar: calendar).files, 20, "the refused call cost nothing")
        XCTAssertEqual(snapshot.lastFailure?.kind, .outOfCredits)

        // Credits added at Anthropic, then Try Again: the next file goes to Claude at once.
        clock.advance(300)
        await router.tryAgainNow()
        status = await router.status
        XCTAssertEqual(status, .on(model: haiku, effort: .low))
        transport.enqueue(good)
        var routed = try await router.answer(input)
        XCTAssertEqual(routed.provenance.provider, .claude)

        // Wi-Fi drops while a file is out, and the next file finds the Mac offline.
        transport.enqueue(.failure(.networkConnectionLost))
        transport.enqueue(.failure(.notConnectedToInternet))
        routed = try await router.answer(input)
        XCTAssertEqual(routed.provenance.fallbackReason, .timedOut, "a dropped connection is this file only")
        status = await router.status
        XCTAssertEqual(status, .on(model: haiku, effort: .low))
        routed = try await router.answer(input)
        XCTAssertEqual(routed.provenance.fallbackReason, .unreachable)
        status = await router.status
        XCTAssertEqual(status, .paused(.unreachable, until: clock.now.addingTimeInterval(600)))
        let sentBeforeOffline = transport.requestCount
        for _ in 0..<5 {
            routed = try await router.answer(input)
            XCTAssertEqual(routed.provenance.fallbackReason, .unreachable)
        }
        XCTAssertEqual(transport.requestCount, sentBeforeOffline, "nothing is sent while offline")
        // The network comes back: the next file is the one test call, and it works.
        clock.advance(40)
        await router.networkCameBack()
        status = await router.status
        XCTAssertEqual(status, .readyToTest(after: .unreachable))
        transport.enqueue(good)
        routed = try await router.answer(input)
        XCTAssertEqual(routed.provenance.provider, .claude)
        status = await router.status
        XCTAssertEqual(status, .on(model: haiku, effort: .low))

        // Anthropic retires the model: Claude waits for the person.
        transport.enqueue(modelGone)
        routed = try await router.answer(input)
        XCTAssertEqual(routed.provenance.fallbackReason, .modelMissing)
        status = await router.status
        XCTAssertEqual(status, .paused(.modelMissing, until: nil))
        let sentBeforeRefresh = transport.requestCount
        routed = try await router.answer(input)
        XCTAssertEqual(routed.provenance.fallbackReason, .modelMissing)
        XCTAssertEqual(transport.requestCount, sentBeforeRefresh)
        // Refresh Models: the new list leaves the retired model out, so Latest Haiku comes to another one.
        let newList = ClaudeFixtures.models.filter { $0.id != "claude-haiku-5-5" }
        await router.update(settings: ClaudeSettings(isOn: true), key: firstKey, models: newList)
        status = await router.status
        guard case .on(let next, _) = status else { return XCTFail("Refresh Models should end the pause, got \(status)") }
        XCTAssertNotEqual(next.id, "claude-haiku-5-5")
        transport.enqueue(good)
        routed = try await router.answer(input)
        XCTAssertEqual(routed.provenance.provider, .claude)
        XCTAssertEqual(try sentModel(transport.requests.last), next.id)

        // The key is refused (revoked); a new one is pasted.
        transport.enqueue(badKey)
        routed = try await router.answer(input)
        XCTAssertEqual(routed.provenance.fallbackReason, .badKey)
        status = await router.status
        XCTAssertEqual(status, .paused(.badKey, until: nil))
        let secondKey = try XCTUnwrap(ClaudeAPIKey("second-test-key-not-real"))
        await router.tryAgainNow()
        await router.update(settings: ClaudeSettings(isOn: true), key: secondKey, models: newList)
        snapshot = await router.snapshot
        guard case .on(let model, _) = snapshot.status, model == next else { return XCTFail("a new key ends the pause, got \(snapshot.status)") }
        XCTAssertNil(snapshot.lastFailure, "the old key's refusal isn't shown for the new key")
        transport.enqueue(good)
        routed = try await router.answer(input)
        XCTAssertEqual(routed.provenance.provider, .claude)
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "x-api-key"), "second-test-key-not-real")

        // Out of credits again, then the app quits and starts again: the pause isn't kept, the use is.
        transport.enqueue(outOfCredits)
        _ = try await router.answer(input)
        status = await router.status
        XCTAssertEqual(status, .paused(.outOfCredits, until: clock.now.addingTimeInterval(3600)))
        let saved = try JSONDecoder().decode(ClaudeUsageLedger.self, from: JSONEncoder().encode(await router.ledger))
        let filesSoFar = saved.total(of: clock.now, calendar: calendar).files
        XCTAssertEqual(filesSoFar, 20 + 1 + 1 + 1 + 1, "every file Claude answered today")
        router = await launch(transport: transport, apple: apple, clock: clock, ledger: saved, key: secondKey, models: newList)
        snapshot = await router.snapshot
        guard case .on = snapshot.status else { return XCTFail("a relaunch starts without a pause, got \(snapshot.status)") }
        XCTAssertNil(snapshot.lastFailure)
        XCTAssertEqual(snapshot.ledger.total(of: clock.now, calendar: calendar).files, filesSoFar)
        transport.enqueue(good)
        routed = try await router.answer(input)
        XCTAssertEqual(routed.provenance.provider, .claude)
    }

    /// Wi-Fi drops while several files are out: each lost connection counts as a slow reply, and
    /// three of them pause Claude for two minutes. When the network comes back, that pause ends too,
    /// instead of Apple answering until the two minutes are up.
    func testBackOnlineEndsAPauseFromDroppedConnections() async throws {
        let transport = FakeClaudeTransport([.failure(.networkConnectionLost), .failure(.networkConnectionLost),
                                             .failure(.networkConnectionLost)])
        let apple = FakeApple()
        let clock = FakeClock()
        let router = await launch(transport: transport, apple: apple, clock: clock, ledger: ClaudeUsageLedger(), key: fakeKey)
        for _ in 0..<3 {
            let routed = try await router.answer(input)
            XCTAssertEqual(routed.provenance.fallbackReason, .timedOut)
        }
        var status = await router.status
        XCTAssertEqual(status, .paused(.timedOut, until: clock.now.addingTimeInterval(ClaudeRouter.timeoutPause)))
        clock.advance(20)
        await router.networkCameBack()
        status = await router.status
        XCTAssertEqual(status, .readyToTest(after: .timedOut))
        transport.enqueue(good)
        let routed = try await router.answer(input)
        XCTAssertEqual(routed.provenance.provider, .claude)
        status = await router.status
        guard case .on = status else { return XCTFail("the test call worked, got \(status)") }

        // Back online with no pause, or a pause that waits for the person: nothing changes.
        await router.networkCameBack()
        let still = await router.status
        XCTAssertEqual(still, status)
    }
}
