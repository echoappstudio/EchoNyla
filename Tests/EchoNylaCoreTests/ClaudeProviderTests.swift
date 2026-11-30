import Foundation
import XCTest
@testable import EchoNylaCore

final class ClaudeModelTests: XCTestCase {
    func testTheModelListDecodesTolerantly() throws {
        let page = try JSONDecoder().decode(ClaudeModelPage.self, from: Data(ClaudeFixtures.modelPage.utf8))
        XCTAssertEqual(page.models.count, 8, "the entry without an id is skipped, the rest load")
        XCTAssertFalse(page.hasMore)
        let sonnet = ClaudeFixtures.model("claude-sonnet-5-5")
        XCTAssertEqual(sonnet.name, "Claude Sonnet 5.5")
        XCTAssertEqual(sonnet.maxTokens, 128_000)
        XCTAssertEqual(sonnet.capabilities?.thinking, true)
        XCTAssertNotNil(sonnet.createdAt)
        XCTAssertNotNil(ClaudeFixtures.model("claude-haiku-5-5").createdAt, "fractional seconds parse too")
        XCTAssertTrue(ClaudeFixtures.model("claude-sonnet-5").isDeprecated)
        XCTAssertTrue(ClaudeFixtures.model("claude-sonnet-4").isRetired)
        XCTAssertNil(ClaudeFixtures.model("claude-sonnet-4").capabilities)
        XCTAssertEqual(ClaudeFixtures.model("claude-nova-1").name, "claude-nova-1", "no display name: the id")
        XCTAssertNil(ClaudeFixtures.model("claude-lineless").line)
    }

    func testADroppedConnectionIsOneFileNotAnOutage() {
        // A connection that drops mid-call (stale Wi-Fi) sends that file to Apple, like no reply in time;
        // being offline is still an outage.
        XCTAssertEqual((ClaudeErrorClassifier.classify(transportError: URLError(.networkConnectionLost)) as? ClaudeFailure)?.kind, .timedOut)
        XCTAssertEqual((ClaudeErrorClassifier.classify(transportError: URLError(.timedOut)) as? ClaudeFailure)?.kind, .timedOut)
        XCTAssertEqual((ClaudeErrorClassifier.classify(transportError: URLError(.notConnectedToInternet)) as? ClaudeFailure)?.kind, .unreachable)
        XCTAssertTrue(ClaudeErrorClassifier.classify(transportError: URLError(.cancelled)) is CancellationError)
    }

    func testLinesInDisplayOrder() {
        XCTAssertEqual(ClaudeLines.available(in: ClaudeFixtures.models), ["haiku", "sonnet", "nova"])
        XCTAssertEqual(ClaudeLines.displayName("haiku"), "Haiku")
    }

    func testLatestIsTheNewestActiveModelWithStructuredOutputs() {
        let models = ClaudeFixtures.models
        // The Haiku preview is newer but has no structured outputs; Haiku 4.5 is older.
        XCTAssertEqual(ClaudeModelChoice.latest(line: "haiku").resolve(in: models).model?.id, "claude-haiku-5-5")
        XCTAssertEqual(ClaudeModelChoice.latest(line: "Sonnet").resolve(in: models).model?.id, "claude-sonnet-5-5")
        XCTAssertEqual(ClaudeModelChoice.latest(line: "opus").resolve(in: models), .noModelInLine(line: "opus"))
        // A deprecated model is never the latest, even when it's the only one.
        let onlyDeprecated = models.filter { $0.id == "claude-sonnet-5" }
        XCTAssertEqual(ClaudeModelChoice.latest(line: "sonnet").resolve(in: onlyDeprecated), .noModelInLine(line: "sonnet"))
        // Order in the list doesn't matter: created_at decides.
        XCTAssertEqual(ClaudeModelChoice.latest(line: "haiku").resolve(in: models.reversed()).model?.id, "claude-haiku-5-5")
    }

    func testPinnedModelsAreNeverSwapped() {
        let models = ClaudeFixtures.models
        XCTAssertEqual(ClaudeModelChoice.pinned(id: "claude-haiku-4-5-20251001").resolve(in: models).model?.id, "claude-haiku-4-5-20251001")
        XCTAssertEqual(ClaudeModelChoice.pinned(id: "claude-sonnet-5").resolve(in: models).model?.id, "claude-sonnet-5",
                       "a deprecated model still works when pinned")
        XCTAssertEqual(ClaudeModelChoice.pinned(id: "claude-opus-4").resolve(in: models), .pinnedMissing(id: "claude-opus-4"))
        XCTAssertEqual(ClaudeModelChoice.pinned(id: "claude-sonnet-4").resolve(in: models), .pinnedRetired(id: "claude-sonnet-4"))
        XCTAssertEqual(ClaudeModelChoice.pinned(id: "claude-haiku-9-preview").resolve(in: models),
                       .pinnedLacksStructuredOutputs(id: "claude-haiku-9-preview"))
    }

    func testLabels() {
        let models = ClaudeFixtures.models
        XCTAssertEqual(ClaudeModelChoice.latest(line: "haiku").label(in: models), "Latest Haiku (Claude Haiku 5.5)")
        XCTAssertEqual(ClaudeModelChoice.latest(line: "opus").label(in: models), "Latest Opus")
        XCTAssertEqual(ClaudeModelChoice.pinned(id: "claude-sonnet-5").label(in: models), "Claude Sonnet 5")
        XCTAssertEqual(ClaudeModelChoice.pinned(id: "claude-gone").label(in: models), "claude-gone")
    }

    func testEffortLevelsAndValidation() {
        XCTAssertEqual(ClaudeEffort.appDefault, .low)
        XCTAssertEqual(ClaudeEffort.allCases.sorted(), [ClaudeEffort.low, .medium, .high, .xhigh, .max])
        XCTAssertTrue(ClaudeEffort.high < ClaudeEffort.xhigh)
        XCTAssertEqual(ClaudeFixtures.model("claude-haiku-5-5").supportedEfforts, [.low, .medium, .high, .xhigh, .max])
        XCTAssertEqual(ClaudeFixtures.model("claude-haiku-9-preview").supportedEfforts, [.low, .medium, .high, .max])
        XCTAssertEqual(ClaudeFixtures.model("claude-sonnet-5").supportedEfforts, [.medium, .high])
        XCTAssertEqual(ClaudeFixtures.model("claude-haiku-4-5-20251001").supportedEfforts, [])

        XCTAssertEqual(ClaudeEffortCheck.check(.low, for: ClaudeFixtures.model("claude-haiku-5-5")), .send(.low))
        XCTAssertEqual(ClaudeEffortCheck.check(.low, for: ClaudeFixtures.model("claude-haiku-4-5-20251001")), .modelHasNoEffort)
        XCTAssertNil(ClaudeEffortCheck.modelHasNoEffort.effortToSend)
        let check = ClaudeEffortCheck.check(.low, for: ClaudeFixtures.model("claude-sonnet-5"))
        XCTAssertEqual(check, .notSupported(saved: .low, supported: [.medium, .high]))
        XCTAssertFalse(check.isUsable)
        XCTAssertNil(check.effortToSend, "never changed by itself")
    }

    func testTheCacheRoundTripsAndOldCachesLoad() throws {
        let cache = ClaudeModelCache(models: ClaudeFixtures.models, fetchedAt: Date(timeIntervalSince1970: 1_790_000_000))
        let data = try JSONEncoder().encode(cache)
        let back = try JSONDecoder().decode(ClaudeModelCache.self, from: data)
        XCTAssertEqual(back, cache)
        XCTAssertEqual(back.models.first { $0.id == "claude-sonnet-5" }?.supportedEfforts, [.medium, .high])
        // An older or partial cache.
        let old = try JSONDecoder().decode(ClaudeModelCache.self, from: Data(#"{"models": [{"id": "claude-haiku-5-5"}, {"nope": 1}]}"#.utf8))
        XCTAssertEqual(old.models.map(\.id), ["claude-haiku-5-5"])
        XCTAssertNil(old.fetchedAt)
        XCTAssertTrue(old.isStale(now: Date()))
        XCTAssertEqual(try JSONDecoder().decode(ClaudeModelCache.self, from: Data("{}".utf8)).models, [])
        XCTAssertFalse(back.isStale(now: Date(timeIntervalSince1970: 1_790_000_000 + 3600)))
    }

    func testTheChoiceAndSettingsRoundTrip() throws {
        for choice in [ClaudeModelChoice.latest(line: "haiku"), .pinned(id: "claude-sonnet-5-5")] {
            XCTAssertEqual(try JSONDecoder().decode(ClaudeModelChoice.self, from: JSONEncoder().encode(choice)), choice)
        }
        let settings = ClaudeSettings(isOn: true, choice: .pinned(id: "claude-sonnet-5-5"), effort: .medium)
        XCTAssertEqual(try JSONDecoder().decode(ClaudeSettings.self, from: JSONEncoder().encode(settings)), settings)
        XCTAssertEqual(try JSONDecoder().decode(ClaudeSettings.self, from: Data(#"{"effort": "ultra"}"#.utf8)), ClaudeSettings())
    }
}

final class ClaudeRequestTests: XCTestCase {
    private let facts = FileFacts(fileName: "scan0001.pdf", text: "Acme Power electricity bill October total due")

    private func bodyObject(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    func testTheFileRequestShape() throws {
        let picture = try XCTUnwrap(ClaudePicture(data: Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]), mediaType: .jpeg))
        let input = FileAnswerInput(facts: facts, instructions: ModelPrompt.instructions(destinations: [], locked: []),
                                    folderNames: ["Bills", "Taxes", "Bills"], currentFolderName: "Downloads", picture: picture)
        let model = ClaudeFixtures.model("claude-haiku-5-5")
        let request = try ClaudeRequestBuilder.messageRequest(ClaudeFileCall.call(input), model: model, effort: .low, key: fakeKey)
        XCTAssertEqual(request.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.timeoutInterval, ClaudeRequestBuilder.timeout(for: .low))

        let body = try bodyObject(request)
        for removed in ["temperature", "top_p", "top_k", "thinking", "fallbacks", "stream"] {
            XCTAssertNil(body[removed], removed)
        }
        XCTAssertEqual(body["model"] as? String, "claude-haiku-5-5")
        XCTAssertEqual(body["max_tokens"] as? Int, 8_000)

        let system = try XCTUnwrap(body["system"] as? [[String: Any]])
        XCTAssertEqual(system.count, 1)
        XCTAssertEqual(system[0]["text"] as? String, input.instructions)
        XCTAssertEqual((system[0]["cache_control"] as? [String: Any])?["type"] as? String, "ephemeral")

        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0]["role"] as? String, "user")
        let content = try XCTUnwrap(messages[0]["content"] as? [[String: Any]])
        XCTAssertEqual(content.map { $0["type"] as? String }, ["text", "image"], "the picture comes after the facts, as the question says")
        XCTAssertEqual(content[0]["text"] as? String, input.question)
        XCTAssertTrue(input.question.hasPrefix("A picture of the file comes after these facts."))
        XCTAssertFalse((content[0]["text"] as? String ?? "").contains("Folders ("), "the folders are only in the cached instructions")
        let source = try XCTUnwrap(content[1]["source"] as? [String: Any])
        XCTAssertEqual(source["type"] as? String, "base64")
        XCTAssertEqual(source["media_type"] as? String, "image/jpeg")
        XCTAssertEqual(source["data"] as? String, picture.data.base64EncodedString())

        let output = try XCTUnwrap(body["output_config"] as? [String: Any])
        XCTAssertEqual(output["effort"] as? String, "low")
        let format = try XCTUnwrap(output["format"] as? [String: Any])
        XCTAssertEqual(format["type"] as? String, "json_schema")
        let schema = try XCTUnwrap(format["schema"] as? [String: Any])
        XCTAssertEqual(schema["type"] as? String, "object")
        XCTAssertEqual(schema["additionalProperties"] as? Bool, false)
        XCTAssertEqual(schema["required"] as? [String], ["whatItIs", "name", "nameConfidence", "folder", "folderConfidence"])
        let properties = try XCTUnwrap(schema["properties"] as? [String: [String: Any]])
        XCTAssertEqual(properties["folder"]?["enum"] as? [String], ["none", "Bills", "Taxes"])
        XCTAssertEqual(properties["nameConfidence"]?["type"] as? String, "integer")
        XCTAssertNil(properties["nameConfidence"]?["minimum"], "no numeric limits: structured outputs don't take them")
        XCTAssertNil(properties["nameConfidence"]?["maximum"])
        // Properties stay in Apple's order (the model answers in that order).
        let text = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
        let order = ["\"whatItIs\":{", "\"name\":{", "\"nameConfidence\":{", "\"folder\":{", "\"folderConfidence\":{"]
            .map { try! XCTUnwrap(text.range(of: $0)).lowerBound }
        XCTAssertEqual(order, order.sorted())
        // The same request has the same bytes every time.
        let again = try ClaudeRequestBuilder.messageRequest(ClaudeFileCall.call(input), model: model, effort: .low, key: fakeKey)
        XCTAssertEqual(again.httpBody, request.httpBody)
    }

    func testNoEffortAndAModelsLowerTokenLimit() throws {
        let input = FileAnswerInput(facts: facts, instructions: "Rules", folderNames: [])
        let call = ClaudeFileCall.call(input)
        let noEffort = try bodyObject(ClaudeRequestBuilder.messageRequest(call, model: ClaudeFixtures.model("claude-haiku-4-5-20251001"),
                                                                          effort: nil, key: fakeKey))
        let output = try XCTUnwrap(noEffort["output_config"] as? [String: Any])
        XCTAssertNil(output["effort"])
        XCTAssertNotNil(output["format"])
        let schema = try XCTUnwrap((output["format"] as? [String: Any])?["schema"] as? [String: Any])
        XCTAssertEqual(((schema["properties"] as? [String: [String: Any]])?["folder"])?["enum"] as? [String], ["none"])
        let messages = try XCTUnwrap(noEffort["messages"] as? [[String: Any]])
        XCTAssertEqual((messages[0]["content"] as? [[String: Any]])?.count, 1, "no picture, no image block")

        let small = try bodyObject(ClaudeRequestBuilder.messageRequest(call, model: ClaudeFixtures.model("claude-sonnet-5"), effort: .medium,
                                                                       key: fakeKey))
        XCTAssertEqual(small["max_tokens"] as? Int, 4096)
    }

    func testHeadersAndNoKeyInDescriptions() throws {
        let request = try ClaudeRequestBuilder.messageRequest(ClaudeFileCall.call(FileAnswerInput(facts: facts, instructions: "R", folderNames: [])),
                                                              model: ClaudeFixtures.model("claude-haiku-5-5"), effort: .low, key: fakeKey)
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), fakeKeyText)
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2026-10-21")
        XCTAssertEqual(request.value(forHTTPHeaderField: "content-type"), "application/json")
        XCTAssertNil(request.value(forHTTPHeaderField: "authorization"))
        XCTAssertFalse(String(data: try XCTUnwrap(request.httpBody), encoding: .utf8)!.contains(fakeKeyText))

        let models = ClaudeRequestBuilder.modelsRequest(key: fakeKey, afterID: "claude-x")
        XCTAssertEqual(models.httpMethod, "GET")
        XCTAssertEqual(models.url?.absoluteString, "https://api.anthropic.com/v1/models?limit=1000&after_id=claude-x")
        XCTAssertEqual(models.value(forHTTPHeaderField: "x-api-key"), fakeKeyText)

        let client = ClaudeClient(transport: FakeClaudeTransport())
        var dumped = ""
        dump(fakeKey, to: &dumped)
        for text in [request.description, request.debugDescription, models.description, fakeKey.description, String(reflecting: fakeKey),
                     "\(fakeKey)", dumped, client.description, String(reflecting: client)] {
            XCTAssertFalse(text.contains(fakeKeyText), text)
        }
        XCTAssertNil(ClaudeAPIKey("  \n"))
        XCTAssertEqual(ClaudeAPIKey("  \(fakeKeyText)\n"), fakeKey)
    }

    func testPicturesOverTheLimitAreRefused() {
        XCTAssertNil(ClaudePicture(data: Data(), mediaType: .png))
        XCTAssertNotNil(ClaudePicture(data: Data(count: 3 * 1024 * 1024), mediaType: .png))
        XCTAssertNil(ClaudePicture(data: Data(count: 4 * 1024 * 1024), mediaType: .png), "4 MB is over 5 MB once base64-encoded")
    }

    func testTheOtherCallsSchemas() throws {
        let groups = try XCTUnwrap(JSONSerialization.jsonObject(with: ClaudeGroupsCall.schema.encoded()) as? [String: Any])
        XCTAssertEqual(groups["additionalProperties"] as? Bool, false)
        XCTAssertEqual(groups["required"] as? [String], ["groups"])
        let groupList = try XCTUnwrap((groups["properties"] as? [String: [String: Any]])?["groups"])
        XCTAssertEqual(groupList["type"] as? String, "array")
        let group = try XCTUnwrap(groupList["items"] as? [String: Any])
        XCTAssertEqual(group["additionalProperties"] as? Bool, false)
        XCTAssertEqual(group["required"] as? [String], ["name", "files"])
        let files = try XCTUnwrap((group["properties"] as? [String: [String: Any]])?["files"])
        XCTAssertEqual((files["items"] as? [String: Any])?["type"] as? String, "integer")

        let search = try XCTUnwrap(JSONSerialization.jsonObject(with: ClaudeSearchCall.schema.encoded()) as? [String: Any])
        XCTAssertEqual(search["additionalProperties"] as? Bool, false)
        XCTAssertEqual(search["required"] as? [String], ["words", "kinds", "screenshotsOnly", "fromDay", "toDay", "source"])
        let fields = try XCTUnwrap(search["properties"] as? [String: [String: Any]])
        XCTAssertEqual(fields["screenshotsOnly"]?["type"] as? String, "boolean")
        XCTAssertEqual(fields["words"]?["type"] as? String, "array")
        XCTAssertEqual(fields["fromDay"]?["type"] as? String, "string")

        // Notes are plain text: no format, but the instructions are still cached.
        let note = ClaudeNoteCall.call(NoteQuestion(instructions: "Write a note", prompt: "Folder: Bills"))
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: ClaudeRequestBuilder.body(note, model: ClaudeFixtures.model("claude-haiku-5-5"),
                                                                                                effort: .low).encoded()) as? [String: Any])
        XCTAssertNil((body["output_config"] as? [String: Any])?["format"])
        XCTAssertEqual((body["output_config"] as? [String: Any])?["effort"] as? String, "low")
        XCTAssertNotNil(((body["system"] as? [[String: Any]])?.first)?["cache_control"])
        let noEffortNote = try XCTUnwrap(JSONSerialization.jsonObject(with: ClaudeRequestBuilder.body(
            note, model: ClaudeFixtures.model("claude-haiku-4-5-20251001"), effort: nil).encoded()) as? [String: Any])
        XCTAssertNil(noEffortNote["output_config"], "nothing to put there")
    }
}

final class ClaudeResponseTests: XCTestCase {
    func testAFileAnswerBecomesAModelAnswer() throws {
        let reply = try ClaudeReply.parse(Data(ClaudeFixtures.message(text: ClaudeFixtures.goodAnswer).utf8), requestedModel: "claude-haiku-5-5")
        XCTAssertEqual(reply.modelID, "claude-haiku-5-5")
        XCTAssertEqual(reply.usage, ClaudeUsage(inputTokens: 120, outputTokens: 45, cacheCreationInputTokens: 700, cacheReadInputTokens: 0))
        let answer = try ClaudeFileCall.answer(from: reply)
        XCTAssertEqual(answer, ModelAnswer(whatItIs: "An electricity bill from Acme Power for October", name: "Acme Power electricity bill",
                                           nameConfidence: 100, folder: "bills", folderConfidence: 88))
        // The same checks decide as for Apple: "bills" matches the folder "Bills" regardless of case.
        let folders = [Destination(id: "b", name: "Bills", purpose: "Utility bills and invoices")]
        let facts = FileFacts(fileName: "scan0001.pdf", text: "Acme Power electricity bill October total due")
        let checked = ModelDecisionCheck.check(answer, facts: facts, destinations: folders, locked: [])
        XCTAssertEqual(checked.namedFolderID, "b")
    }

    func testCodeAndSettingsFilesAreNeverOfferedANewName() {
        let answer = ModelAnswer(whatItIs: "The settings for a web app", name: "Cobalt setup", nameConfidence: 100,
                                 folder: "", folderConfidence: 0)
        let package = ModelDecisionCheck.check(answer, facts: FileFacts(fileName: "package.json", text: "cobalt setup"),
                                               destinations: [], locked: [])
        XCTAssertNil(package.decision.proposedName)
        XCTAssertFalse(package.renamesByItself)
        let scan = ModelDecisionCheck.check(answer, facts: FileFacts(fileName: "scan0001.pdf", text: "cobalt setup"),
                                            destinations: [], locked: [])
        XCTAssertNotNil(scan.decision.proposedName, "a document still gets one")
    }

    func testRefusalCutOffAndBadJSON() throws {
        XCTAssertThrowsError(try ClaudeReply.parse(Data(ClaudeFixtures.message(text: "", stopReason: "refusal").utf8), requestedModel: "m")) {
            XCTAssertEqual(($0 as? ClaudeReplyFailure)?.failure.kind, .refused)
            XCTAssertEqual(($0 as? ClaudeReplyFailure)?.reply.usage.outputTokens, 45, "the tokens still count")
        }
        XCTAssertThrowsError(try ClaudeReply.parse(Data(ClaudeFixtures.message(text: "{\"whatItIs\": \"An", stopReason: "max_tokens").utf8),
                                                   requestedModel: "m")) {
            XCTAssertEqual(($0 as? ClaudeReplyFailure)?.failure.kind, .cutOff)
        }
        let bad = try ClaudeReply.parse(Data(ClaudeFixtures.message(text: "Sure! Here is the answer.").utf8), requestedModel: "m")
        XCTAssertThrowsError(try ClaudeFileCall.answer(from: bad)) { XCTAssertEqual(($0 as? ClaudeReplyFailure)?.failure.kind, .badAnswer) }
        XCTAssertThrowsError(try ClaudeReply.parse(Data("<html>".utf8), requestedModel: "m")) {
            XCTAssertEqual(($0 as? ClaudeFailure)?.kind, .badAnswer)
        }
        let missingField = try ClaudeReply.parse(Data(ClaudeFixtures.message(text: #"{"name": "x"}"#).utf8), requestedModel: "m")
        XCTAssertThrowsError(try ClaudeFileCall.answer(from: missingField))
    }

    func testTheOtherAnswersDecode() throws {
        let groups = try ClaudeReply.parse(Data(ClaudeFixtures.message(
            text: #"{"groups": [{"name": "Kitchen remodel", "files": [1, 4, 7]}]}"#).utf8), requestedModel: "m")
        XCTAssertEqual(try ClaudeGroupsCall.answer(from: groups), GroupsAnswer(groups: [.init(name: "Kitchen remodel", files: [1, 4, 7])]))

        let search = try ClaudeReply.parse(Data(ClaudeFixtures.message(text: """
            {"words": ["dentist"], "kinds": ["pdf"], "screenshotsOnly": false, "fromDay": "2026-09-01", "toDay": "2026-09-30", "source": ""}
            """).utf8), requestedModel: "m")
        XCTAssertEqual(try ClaudeSearchCall.answer(from: search),
                       SearchAnswer(words: ["dentist"], kinds: ["pdf"], screenshotsOnly: false, fromDay: "2026-09-01", toDay: "2026-09-30", source: ""))

        let note = try ClaudeReply.parse(Data(ClaudeFixtures.message(text: "  Lease, utility bills and renters insurance\n").utf8), requestedModel: "m")
        XCTAssertEqual(try ClaudeNoteCall.answer(from: note), "Lease, utility bills and renters insurance")
        let empty = try ClaudeReply.parse(Data(ClaudeFixtures.message(text: " ").utf8), requestedModel: "m")
        XCTAssertThrowsError(try ClaudeNoteCall.answer(from: empty))
    }

    func testErrorClasses() {
        func kind(_ status: Int, _ body: String, _ headers: [String: String] = [:]) -> ClaudeFailureKind {
            ClaudeErrorClassifier.classify(status: status, body: Data(body.utf8), headers: headers).kind
        }
        XCTAssertEqual(kind(401, ClaudeFixtures.error("authentication_error", "invalid x-api-key")), .badKey)
        XCTAssertEqual(kind(403, ClaudeFixtures.error("permission_error", "Your API key does not have permission to use the specified resource.")),
                       .forbidden)
        XCTAssertEqual(kind(402, ClaudeFixtures.error("billing_error", "There is an issue with your payment method.")), .outOfCredits)
        XCTAssertEqual(kind(400, ClaudeFixtures.error("invalid_request_error",
                                                      "Your credit balance is too low to access the Claude API. Please go to Plans & Billing.")),
                       .outOfCredits)
        XCTAssertEqual(kind(400, ClaudeFixtures.error("invalid_request_error",
                                                      "You have reached your specified API usage limits. You will regain access on 2026-12-01.")),
                       .outOfCredits)
        XCTAssertEqual(kind(400, ClaudeFixtures.error("invalid_request_error", "temperature: Extra inputs are not permitted")), .badRequest)
        XCTAssertEqual(kind(400, ClaudeFixtures.error("invalid_request_error", "This organization has been disabled.", code: "organization_on_hold")),
                       .forbidden)
        XCTAssertEqual(kind(413, ClaudeFixtures.error("request_too_large", "Request exceeds the maximum allowed number of bytes.")), .badRequest)
        XCTAssertEqual(kind(404, ClaudeFixtures.error("not_found_error", "model: claude-gone")), .modelMissing)
        XCTAssertEqual(kind(429, ClaudeFixtures.error("rate_limit_error", "You have reached your API usage limits: ...",
                                                      code: "enforced_spend_limit_reached")), .outOfCredits)
        XCTAssertEqual(kind(429, ClaudeFixtures.error("rate_limit_error", "Number of request tokens has exceeded your per-minute rate limit"),
                            ["Retry-After": "30"]), .rateLimited(retryAfter: 30))
        XCTAssertEqual(kind(429, ClaudeFixtures.error("rate_limit_error", "Too many requests")), .rateLimited(retryAfter: nil))
        XCTAssertEqual(kind(529, ClaudeFixtures.error("overloaded_error", "Overloaded")), .overloaded)
        XCTAssertEqual(kind(500, ClaudeFixtures.error("api_error", "Internal server error")), .overloaded)
        XCTAssertEqual(kind(504, ClaudeFixtures.error("timeout_error", "Request timed out")), .overloaded)
        XCTAssertEqual(kind(503, "<html>Service Unavailable</html>"), .overloaded)
        XCTAssertEqual(kind(401, "not json"), .badKey)
        XCTAssertEqual(kind(418, "{}"), .badRequest)

        let failure = ClaudeErrorClassifier.classify(status: 429, body: Data(ClaudeFixtures.error("rate_limit_error", "Slow down").utf8),
                                                     headers: ["request-id": "req_header"])
        XCTAssertEqual(failure.errorType, "rate_limit_error")
        XCTAssertEqual(failure.message, "Slow down")
        XCTAssertEqual(failure.requestID, "req_test_01")
        XCTAssertEqual(failure.httpStatus, 429)
    }

    func testTheClientClassifiesTransportErrorsAndScrubsTheKey() async throws {
        let transport = FakeClaudeTransport([
            .failure(.timedOut),
            .http(status: 401, body: ClaudeFixtures.error("authentication_error", "invalid key \(fakeKeyText)"), headers: [:]),
            .failure(.cancelled)
        ])
        let client = ClaudeClient(transport: transport)
        let call = ClaudeNoteCall.call(NoteQuestion(instructions: "R", prompt: "P"))
        let model = ClaudeFixtures.model("claude-haiku-5-5")
        do {
            _ = try await client.send(call, model: model, effort: .low, key: fakeKey)
            XCTFail("should fail")
        } catch let failure as ClaudeFailure {
            XCTAssertEqual(failure.kind, .timedOut, "a slow reply is this file only, not a 10-minute pause")
            XCTAssertEqual(ClaudePausePolicy.length(for: failure.kind), .noPause)
        }
        do {
            _ = try await client.send(call, model: model, effort: .low, key: fakeKey)
            XCTFail("should fail")
        } catch let failure as ClaudeFailure {
            XCTAssertEqual(failure.kind, .badKey)
            XCTAssertFalse(failure.description.contains(fakeKeyText))
            XCTAssertEqual(failure.message, "invalid key [redacted]")
        }
        do {
            _ = try await client.send(call, model: model, effort: .low, key: fakeKey)
            XCTFail("should fail")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testListingModelsFollowsPages() async throws {
        let first = #"{"data": [{"id": "claude-a", "line": "haiku", "created_at": "2026-01-01T00:00:00Z"}], "has_more": true, "last_id": "claude-a"}"#
        let second = #"{"data": [{"id": "claude-b"}], "has_more": false, "last_id": "claude-b"}"#
        let transport = FakeClaudeTransport([.http(status: 200, body: first, headers: [:]), .http(status: 200, body: second, headers: [:])])
        let models = try await ClaudeClient(transport: transport).listModels(key: fakeKey)
        XCTAssertEqual(models.map(\.id), ["claude-a", "claude-b"])
        XCTAssertEqual(transport.requests.map { $0.url?.query }, ["limit=1000", "limit=1000&after_id=claude-a"])
    }
}

final class ClaudeRouterTests: XCTestCase {
    private let input = FileAnswerInput(facts: FileFacts(fileName: "scan0001.pdf", text: "Acme Power electricity bill"),
                                        instructions: "Rules", folderNames: ["Bills"],
                                        picture: ClaudePicture(data: Data([1, 2, 3]), mediaType: .png))
    private let search = SearchQuestion(instructions: "Search rules", prompt: "Find: the dentist bill")

    private func makeRouter(_ replies: [FakeClaudeTransport.Reply] = [], settings: ClaudeSettings = ClaudeSettings(isOn: true),
                            key: ClaudeAPIKey? = fakeKey) async -> (ClaudeRouter, FakeClaudeTransport, FakeApple, FakeClock) {
        let transport = FakeClaudeTransport(replies)
        let apple = FakeApple()
        let clock = FakeClock()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let router = ClaudeRouter(client: ClaudeClient(transport: transport), apple: apple, calendar: calendar, clock: { clock.now })
        await router.update(settings: settings, key: key, models: ClaudeFixtures.models)
        return (router, transport, apple, clock)
    }

    private var good: FakeClaudeTransport.Reply { .http(status: 200, body: ClaudeFixtures.message(text: ClaudeFixtures.goodAnswer), headers: [:]) }

    func testClaudeAnswersWhenOn() async throws {
        let (router, transport, apple, clock) = await makeRouter([good])
        let routed = try await router.answer(input)
        XCTAssertEqual(routed.value.name, "Acme Power electricity bill")
        XCTAssertEqual(routed.provenance, AnswerProvenance(provider: .claude, modelID: "claude-haiku-5-5", modelDisplayName: "Claude Haiku 5.5",
                                                           effort: "low", sentText: true, sentPicture: true, date: clock.now))
        XCTAssertEqual(routed.usage?.cacheCreationInputTokens, 700)
        XCTAssertEqual(apple.calls, 0)
        XCTAssertEqual(transport.requestCount, 1)
        let status = await router.status
        XCTAssertEqual(status, .on(model: ClaudeFixtures.model("claude-haiku-5-5"), effort: .low))
        let ledger = await router.ledger
        XCTAssertEqual(ledger.month(of: clock.now)["claude-haiku-5-5"]?.files, 1)
    }

    func testOffAndSetupProblemsGoToAppleWithoutSending() async throws {
        let (off, offTransport, offApple, _) = await makeRouter(settings: ClaudeSettings(isOn: false))
        let offAnswer = try await off.answer(input)
        XCTAssertEqual(offAnswer.provenance.provider, .apple)
        XCTAssertNil(offAnswer.provenance.fallbackReason, "Claude isn't on, so nothing was skipped")
        XCTAssertEqual(offApple.calls, 1)
        XCTAssertEqual(offTransport.requestCount, 0)
        let offStatus = await off.status
        XCTAssertEqual(offStatus, .off)

        let (noKey, noKeyTransport, _, _) = await makeRouter(key: nil)
        let noKeyAnswer = try await noKey.answer(input)
        XCTAssertEqual(noKeyAnswer.provenance.fallbackReason, .noKey)
        XCTAssertEqual(noKeyTransport.requestCount, 0)
        let noKeyStatus = await noKey.status
        XCTAssertEqual(noKeyStatus, .needsSetup(.noKey))

        let (badEffort, badEffortTransport, _, _) = await makeRouter(settings: ClaudeSettings(isOn: true, choice: .pinned(id: "claude-sonnet-5"),
                                                                                            effort: .low))
        let badEffortAnswer = try await badEffort.search(search)
        XCTAssertEqual(badEffortAnswer.provenance.fallbackReason, .effortNotSupported)
        XCTAssertEqual(badEffortTransport.requestCount, 0)

        let (gone, _, _, _) = await makeRouter(settings: ClaudeSettings(isOn: true, choice: .pinned(id: "claude-sonnet-4")))
        let goneStatus = await gone.status
        XCTAssertEqual(goneStatus, .needsSetup(.modelUnavailable))
    }

    func testOutOfCreditsPausesEveryKindOfCallForAnHour() async throws {
        let spend = FakeClaudeTransport.Reply.http(status: 429, body: ClaudeFixtures.error("rate_limit_error", "You have reached your API usage limits",
                                                                                       code: "enforced_spend_limit_reached"), headers: [:])
        let (router, transport, apple, clock) = await makeRouter([spend])
        let first = try await router.answer(input)
        XCTAssertEqual(first.provenance.provider, .apple)
        XCTAssertEqual(first.provenance.fallbackReason, .outOfCredits)
        let paused = await router.status
        XCTAssertEqual(paused, .paused(.outOfCredits, until: clock.now.addingTimeInterval(3600)))
        let lastFailure = await router.lastFailure
        XCTAssertEqual(lastFailure?.errorCode, "enforced_spend_limit_reached")

        // Search shares the pause.
        clock.advance(3599)
        let searched = try await router.search(search)
        XCTAssertEqual(searched.provenance.fallbackReason, .outOfCredits)
        XCTAssertEqual(transport.requestCount, 1, "nothing sent while paused")
        XCTAssertEqual(apple.calls, 2)

        // The pause ends: the next file is the one test call, and it works.
        clock.advance(2)
        let ready = await router.status
        XCTAssertEqual(ready, .readyToTest(after: .outOfCredits))
        transport.enqueue(good)
        let tested = try await router.answer(input)
        XCTAssertEqual(tested.provenance.provider, .claude)
        let pause = await router.pause
        XCTAssertNil(pause)
        XCTAssertEqual(transport.requestCount, 2)
    }

    func testAFailedTestCallPausesAgain() async throws {
        let (router, transport, _, clock) = await makeRouter([.failure(.notConnectedToInternet)])
        _ = try await router.answer(input)
        let first = await router.status
        XCTAssertEqual(first, .paused(.unreachable, until: clock.now.addingTimeInterval(600)))
        clock.advance(601)
        transport.enqueue(.http(status: 529, body: ClaudeFixtures.error("overloaded_error", "Overloaded"), headers: [:]))
        let tested = try await router.answer(input)
        XCTAssertEqual(tested.provenance.fallbackReason, .overloaded)
        let second = await router.status
        XCTAssertEqual(second, .paused(.overloaded, until: clock.now.addingTimeInterval(120)))
    }

    func testRateLimitsUseRetryAfter() async throws {
        let limited = FakeClaudeTransport.Reply.http(status: 429, body: ClaudeFixtures.error("rate_limit_error", "Too many requests"),
                                                    headers: ["retry-after": "30"])
        let (router, transport, _, clock) = await makeRouter([limited, .http(status: 429, body: "{}", headers: [:])])
        _ = try await router.answer(input)
        let status = await router.status
        XCTAssertEqual(status, .paused(.rateLimited, until: clock.now.addingTimeInterval(30)))
        clock.advance(31)
        _ = try await router.answer(input)
        let again = await router.status
        XCTAssertEqual(again, .paused(.rateLimited, until: clock.now.addingTimeInterval(60)), "no retry-after: a minute")
        XCTAssertEqual(transport.requestCount, 2)
    }

    func testAnUnusableAnswerNeverPausesEvenWhenAppleFails() async throws {
        let (router, _, apple, _) = await makeRouter([.http(status: 200, body: ClaudeFixtures.message(text: "not json"), headers: [:])])
        apple.failNext = true
        do { _ = try await router.answer(input); XCTFail("Apple's error should come through") } catch {}
        let pause = await router.pause
        XCTAssertNil(pause, "Claude answered; Apple failing is not Claude being unreachable")
    }

    func testOnlyTheTestCallEndsAPause() async throws {
        let (router, transport, _, clock) = await makeRouter([.failure(.notConnectedToInternet)])
        _ = try await router.answer(input)
        clock.advance(601)
        transport.enqueue(good)
        _ = try await router.answer(input)
        let cleared = await router.pause
        XCTAssertNil(cleared)
    }

    // MARK: Calls that overlap

    private func makeHeldRouter() async -> (ClaudeRouter, HeldClaudeTransport, FakeApple, FakeClock) {
        let transport = HeldClaudeTransport()
        let apple = FakeApple()
        let clock = FakeClock()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let router = ClaudeRouter(client: ClaudeClient(transport: transport), apple: apple, calendar: calendar, clock: { clock.now })
        await router.update(settings: ClaudeSettings(isOn: true), key: fakeKey, models: ClaudeFixtures.models)
        return (router, transport, apple, clock)
    }

    private var outOfCredits: FakeClaudeTransport.Reply {
        .http(status: 400, body: ClaudeFixtures.error("billing_error", "Your credit balance is too low to access the Claude API."), headers: [:])
    }

    private var overloaded: FakeClaudeTransport.Reply {
        .http(status: 529, body: ClaudeFixtures.error("overloaded_error", "Overloaded"), headers: [:])
    }

    func testOnlyOneTestCallGoesOutAfterAPause() async throws {
        let (router, transport, apple, clock) = await makeHeldRouter()
        let input = self.input
        async let first = router.answer(input)
        try await transport.waitUntil(1)
        transport.answer(0, with: .failure(.notConnectedToInternet))
        _ = try await first
        clock.advance(601)
        let test = Task { try await router.answer(input) }
        try await transport.waitUntil(1)
        // While the test call is out, the next file goes to Apple without sending.
        let second = try await router.answer(input)
        XCTAssertEqual(second.provenance.provider, .apple)
        XCTAssertEqual(transport.waitingCount, 1)
        transport.answer(0, with: good)
        let tested = try await test.value
        XCTAssertEqual(tested.provenance.provider, .claude)
        let pause = await router.pause
        XCTAssertNil(pause, "the test call passed")
        XCTAssertEqual(apple.calls, 2)
    }

    func testAStaleTestCallCantEndANewerPause() async throws {
        let (router, transport, _, clock) = await makeHeldRouter()
        let input = self.input
        async let first = router.answer(input)
        try await transport.waitUntil(1)
        transport.answer(0, with: .failure(.notConnectedToInternet))
        _ = try await first
        clock.advance(601)
        let test = Task { try await router.answer(input) }
        try await transport.waitUntil(1)
        // The person taps Try Again while the test is out; the next file finds credits gone.
        await router.tryAgainNow()
        let ordinary = Task { try await router.answer(input) }
        try await transport.waitUntil(2)
        transport.answer(1, with: outOfCredits)
        _ = try await ordinary.value
        transport.answer(0, with: good)
        _ = try await test.value
        let pause = await router.pause
        XCTAssertEqual(pause?.until, clock.now.addingTimeInterval(3600), "the out-of-credits pause stays")
    }

    func testATestCallFromBeforeTryAgainDoesntBlockTheNextTest() async throws {
        let (router, transport, _, clock) = await makeHeldRouter()
        let input = self.input
        async let first = router.answer(input)
        try await transport.waitUntil(1)
        transport.answer(0, with: .failure(.notConnectedToInternet))
        _ = try await first
        clock.advance(601)
        // A slow test call goes out, then the person taps Try Again.
        let staleTest = Task { try await router.answer(input) }
        try await transport.waitUntil(1)
        await router.tryAgainNow()
        let ordinary = Task { try await router.answer(input) }
        try await transport.waitUntil(2)
        transport.answer(1, with: overloaded)
        _ = try await ordinary.value
        clock.advance(121)
        // The overloaded pause is over: the next file is its test, even with the old test still out.
        let newTest = Task { try await router.answer(input) }
        try await transport.waitUntil(2)
        transport.answer(1, with: good)
        let tested = try await newTest.value
        XCTAssertEqual(tested.provenance.provider, .claude)
        var pause = await router.pause
        XCTAssertNil(pause)
        transport.answer(0, with: .failure(.timedOut))
        _ = try await staleTest.value
        pause = await router.pause
        XCTAssertNil(pause)
    }

    func testANewModelFromARefreshEndsAModelGonePause() async throws {
        let gone = FakeClaudeTransport.Reply.http(status: 404, body: ClaudeFixtures.error("not_found_error", "model: claude-haiku-5-5"), headers: [:])
        let (router, transport, _, _) = await makeRouter([gone])
        _ = try await router.answer(input)
        var status = await router.status
        XCTAssertEqual(status, .paused(.modelMissing, until: nil))
        // Refresh Models: the retired model is gone from the list and Latest Haiku is another model.
        let newer = ClaudeModelInfo(id: "claude-haiku-6", displayName: "Claude Haiku 6", createdAt: "2026-11-25T00:00:00Z", line: "haiku",
                                    capabilities: ClaudeFixtures.model("claude-haiku-5-5").capabilities)
        let models = [newer] + ClaudeFixtures.models.filter { $0.id != "claude-haiku-5-5" }
        await router.update(settings: ClaudeSettings(isOn: true), key: fakeKey, models: models)
        status = await router.status
        XCTAssertEqual(status, .on(model: newer, effort: .low))
        transport.enqueue(good)
        let answer = try await router.answer(input)
        XCTAssertEqual(answer.provenance.provider, .claude)
    }

    func testARefreshWithTheSameModelKeepsTheModelGonePause() async throws {
        let gone = FakeClaudeTransport.Reply.http(status: 404, body: ClaudeFixtures.error("not_found_error", "model: claude-haiku-5-5"), headers: [:])
        let (router, _, _, _) = await makeRouter([gone])
        _ = try await router.answer(input)
        await router.update(settings: ClaudeSettings(isOn: true), key: fakeKey, models: ClaudeFixtures.models)
        let status = await router.status
        XCTAssertEqual(status, .paused(.modelMissing, until: nil))
    }

    func testACallToTheOldModelCantPauseTheNewOne() async throws {
        let (router, transport, _, _) = await makeHeldRouter()
        let input = self.input
        let call = Task { try await router.answer(input) }
        try await transport.waitUntil(1)
        let newer = ClaudeModelInfo(id: "claude-haiku-6", displayName: "Claude Haiku 6", createdAt: "2026-11-25T00:00:00Z", line: "haiku",
                                    capabilities: ClaudeFixtures.model("claude-haiku-5-5").capabilities)
        await router.update(settings: ClaudeSettings(isOn: true), key: fakeKey, models: [newer] + ClaudeFixtures.models)
        transport.answer(0, with: .http(status: 404, body: ClaudeFixtures.error("not_found_error", "model: claude-haiku-5-5"), headers: [:]))
        _ = try await call.value
        let pause = await router.pause
        XCTAssertNil(pause, "the old model being gone says nothing about the new one")
    }

    func testALongerPauseSetMeanwhileIsKept() async throws {
        let (router, transport, _, clock) = await makeHeldRouter()
        let input = self.input
        let a = Task { try await router.answer(input) }
        let b = Task { try await router.answer(input) }
        try await transport.waitUntil(2)
        // Whichever arrived first runs out of credits; then the other comes back overloaded.
        transport.answer(0, with: outOfCredits)
        for _ in 0..<2000 {
            if await router.pause != nil { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        transport.answer(0, with: overloaded)
        _ = try await a.value
        _ = try await b.value
        let pause = await router.pause
        XCTAssertEqual(pause?.until, clock.now.addingTimeInterval(3600), "overloaded doesn't shorten the hour")
    }

    func testSeveralSlowRepliesInARowPauseBriefly() async throws {
        let (router, _, apple, clock) = await makeRouter([.failure(.timedOut), .failure(.timedOut), .failure(.timedOut)])
        _ = try await router.answer(input)
        _ = try await router.answer(input)
        let afterTwo = await router.pause
        XCTAssertNil(afterTwo, "one or two slow replies are a long think")
        _ = try await router.answer(input)
        let pause = await router.pause
        XCTAssertEqual(pause?.until, clock.now.addingTimeInterval(ClaudeRouter.timeoutPause))
        XCTAssertEqual(apple.calls, 3)
    }

    func testASlowTestCallDoesntEndThePause() async throws {
        let (router, transport, _, clock) = await makeRouter([.failure(.notConnectedToInternet), .failure(.timedOut)])
        _ = try await router.answer(input)
        clock.advance(601)
        _ = try await router.answer(input)
        let status = await router.status
        XCTAssertEqual(status, .readyToTest(after: .unreachable), "no reply proves nothing: the next file is the test again")
        transport.enqueue(good)
        _ = try await router.answer(input)
        let pause = await router.pause
        XCTAssertNil(pause)
    }

    func testSlowRepliesDontShortenAKeyPause() async throws {
        let (router, transport, _, _) = await makeHeldRouter()
        let input = self.input
        for _ in 0..<2 {
            let call = Task { try await router.answer(input) }
            try await transport.waitUntil(1)
            transport.answer(0, with: .failure(.timedOut))
            _ = try await call.value
        }
        let third = Task { try await router.answer(input) }
        try await transport.waitUntil(1)
        // The model list finds the key refused while the third slow call is out.
        await router.noteKeyProblem(ClaudeFailure(kind: .badKey, httpStatus: 401))
        transport.answer(0, with: .failure(.timedOut))
        _ = try await third.value
        let status = await router.status
        XCTAssertEqual(status, .paused(.badKey, until: nil))
    }

    func testTryAgainResetsTheSlowReplyCount() async throws {
        let (router, _, _, _) = await makeRouter([.failure(.timedOut), .failure(.timedOut), .failure(.timedOut)])
        _ = try await router.answer(input)
        _ = try await router.answer(input)
        await router.tryAgainNow()
        _ = try await router.answer(input)
        let pause = await router.pause
        XCTAssertNil(pause, "one slow reply after Try Again doesn't pause")
    }

    func testBackOnlineEndsAnUnreachablePause() async throws {
        let (router, transport, _, _) = await makeRouter([.failure(.notConnectedToInternet)])
        _ = try await router.answer(input)
        await router.networkCameBack()
        let status = await router.status
        XCTAssertEqual(status, .readyToTest(after: .unreachable))
        transport.enqueue(good)
        _ = try await router.answer(input)
        let pause = await router.pause
        XCTAssertNil(pause)
    }

    func testARefusedKeyFromTheModelListPausesClaude() async throws {
        let (router, _, _, _) = await makeRouter()
        await router.noteKeyProblem(ClaudeFailure(kind: .badKey, httpStatus: 401))
        let status = await router.status
        XCTAssertEqual(status, .paused(.badKey, until: nil))
        await router.noteKeyProblem(ClaudeFailure(kind: .overloaded))
        let still = await router.status
        XCTAssertEqual(still, .paused(.badKey, until: nil), "only key problems count")

        // A new key: the old key's refusal is gone too, so Settings doesn't keep saying it was refused.
        await router.update(settings: ClaudeSettings(isOn: true), key: ClaudeAPIKey("another-test-key-not-real"), models: [])
        let failure = await router.lastFailure
        XCTAssertNil(failure)
        let fresh = await router.status
        XCTAssertEqual(fresh, .needsSetup(.modelUnavailable))
        // The same key again (a model list arriving) keeps what went wrong.
        await router.noteKeyProblem(ClaudeFailure(kind: .forbidden, httpStatus: 403))
        await router.update(settings: ClaudeSettings(isOn: true), key: ClaudeAPIKey("another-test-key-not-real"), models: ClaudeFixtures.models)
        let kept = await router.lastFailure
        XCTAssertEqual(kept?.kind, .forbidden)
    }

    func testTheModelListComingBackEndsARefusedKey() async throws {
        let (router, _, _, _) = await makeRouter()
        await router.noteKeyProblem(ClaudeFailure(kind: .badKey, httpStatus: 401))
        // The same key pasted again after fixing it at Anthropic: the list now comes back.
        await router.noteKeyAccepted()
        let failure = await router.lastFailure
        XCTAssertNil(failure, "Settings mustn't keep saying the key was refused")
        let status = await router.status
        XCTAssertEqual(status, .on(model: ClaudeFixtures.model("claude-haiku-5-5"), effort: .low))
        // A pause for another reason isn't the key's to end.
        await router.noteKeyProblem(ClaudeFailure(kind: .forbidden, httpStatus: 403))
        await router.noteKeyAccepted()
        let still = await router.status
        XCTAssertEqual(still, .paused(.forbidden, until: nil))
    }

    func testAnAnswerClearsAnOldKeyFailure() async throws {
        let (router, _, _, _) = await makeRouter([.http(status: 401, body: ClaudeFixtures.error("authentication_error", "invalid x-api-key"),
                                                        headers: [:]), good])
        _ = try await router.answer(input)
        await router.tryAgainNow()
        _ = try await router.answer(input)
        let failure = await router.lastFailure
        XCTAssertNil(failure, "the key works now, so a later setup problem isn't blamed on it")
    }

    func testANewKeyEndsATimedPause() async throws {
        let (router, _, _, _) = await makeRouter([outOfCredits])
        _ = try await router.answer(input)
        let paused = await router.pause
        XCTAssertNotNil(paused)
        await router.update(settings: ClaudeSettings(isOn: true), key: ClaudeAPIKey("another-test-key-not-real"), models: ClaudeFixtures.models)
        let after = await router.pause
        XCTAssertNil(after)
    }

    func testReviewRoundThreeFixes() throws {
        // A folder named Billing or Credit Cards quoted in an error isn't running out of money.
        let quoted = ClaudeErrorClassifier.classify(status: 400, body: Data(ClaudeFixtures.error("invalid_request_error", "Bad enum value: Credit Cards / Billing").utf8))
        XCTAssertEqual(quoted.kind, .badRequest)
        let money = ClaudeErrorClassifier.classify(status: 400, body: Data(ClaudeFixtures.error("invalid_request_error", "Your credit balance is too low").utf8))
        XCTAssertEqual(money.kind, .outOfCredits)
        // The line comes from the id when the list leaves it out.
        let bare = ClaudeModelInfo(id: "claude-opus-5-5", line: nil)
        XCTAssertEqual(bare.family, "opus")
        XCTAssertNil(ClaudeModelInfo(id: "claude-3-5-sonnet-20241022", line: nil).family)
        // A reply that ran out of context is cut off, not a whole answer.
        XCTAssertThrowsError(try ClaudeReply.parse(Data(ClaudeFixtures.message(text: "Half a no", stopReason: "model_context_window_exceeded").utf8),
                                                   requestedModel: "claude-haiku-5-5"))
    }

    func testReviewRoundFourFixes() throws {
        // A file with no extension doesn't get one; .tar.gz keeps both parts; names fit on disk.
        XCTAssertEqual(RenameCheck.acceptedName(original: "download", proposed: "Acme invoice.command"), "Acme invoice")
        XCTAssertEqual(RenameCheck.acceptedName(original: "backup.tar.gz", proposed: "Project files"), "Project files.tar.gz")
        XCTAssertEqual(RenameCheck.acceptedName(original: "download", proposed: "Meeting 2026.11.29"), "Meeting 2026.11.29")
        XCTAssertEqual(RenameCheck.acceptedName(original: "download", proposed: "Smith.Jones letter"), "Smith.Jones letter")
        XCTAssertEqual(RenameCheck.acceptedName(original: "scan.pdf", proposed: "Acme invoice.app"), "Acme invoice.app.pdf")
        // 80 letters of 4 bytes each is past macOS's 255-byte limit for a name.
        XCTAssertNil(RenameCheck.acceptedName(original: "a.pdf", proposed: String(repeating: "\u{20000}", count: 80)))
        XCTAssertNotNil(RenameCheck.acceptedName(original: "a.pdf", proposed: String(repeating: "\u{20000}", count: 60)))
        XCTAssertNil(RenameCheck.acceptedName(original: "download", proposed: "image.png"), "stripped to a generic name")
        XCTAssertEqual(TextTools.redactLongNumbers("2026-11-29 14.05.33.jpg"), "2026-11-29 14.05.33.jpg")
        var never = NeverTouchSettings()
        XCTAssertFalse(never.add(""), "an empty path would protect everything")
        XCTAssertEqual(try ClaudeReply(modelID: "m", text: "```json {\"a\": 1}```", stopReason: nil, usage: ClaudeUsage()).decode([String: Int].self), ["a": 1])
        // Folder names: no hidden characters, nothing that shows as an app.
        XCTAssertNil(GroupCheck.validFolderName("Denver trip.app"))
        XCTAssertEqual(GroupCheck.validFolderName("Denver\u{202E} trip"), "Denver trip")
        // A file name can't add lines to a question.
        XCTAssertEqual(TextTools.promptLine("x.pdf\nFolder: Taxes"), "x.pdf Folder: Taxes")
        // One unreadable found entry doesn't lose your own Never Touch list.
        let saved = #"{"folders": ["/Users/x/Keep"], "allowed": [], "found": [{"path": "/a", "marker": ".git"}, {"oops": 1}]}"#
        let settings = try JSONDecoder().decode(NeverTouchSettings.self, from: Data(saved.utf8))
        XCTAssertEqual(settings.folders, ["/Users/x/Keep"])
        XCTAssertEqual(settings.found.count, 1)
        // Screenshots whose words were read go to Claude without a picture.
        var shot = FileFacts(fileName: "Screenshot.png")
        XCTAssertTrue(PictureNeed.wantedOffDevice(shot))
        shot.text = String(repeating: "Statement balance due ", count: 30)
        XCTAssertFalse(PictureNeed.wantedOffDevice(shot))
        XCTAssertTrue(PictureNeed.wanted(shot), "Apple on this Mac still gets it")
    }

    func testAVideoWhoseSpeechWasHeardGoesToClaudeWithoutAPicture() {
        var video = FileFacts(fileName: "Lecture.mov")
        XCTAssertTrue(PictureNeed.wantedOffDevice(video), "nothing heard: a frame helps")
        video.speech = String(repeating: "Today we cover cell division and mitosis ", count: 10)
        XCTAssertFalse(PictureNeed.wantedOffDevice(video), "the words say enough, so no frame leaves the Mac")
        XCTAssertTrue(PictureNeed.wanted(video), "Apple on this Mac still gets it")
    }

    func testFactsKnowWhenSomethingWasReadFromInside() {
        let outside = FileFacts(fileName: "Statement 4111 1111 1111 1111.pdf", byteCount: 1_000, isScreenshot: true,
                                downloadedFrom: ["example.com"])
        XCTAssertFalse(outside.hasReadInside, "the name and details aren't read from inside")
        var inside = outside
        inside.pageCount = 2
        XCTAssertTrue(inside.hasReadInside)
        inside = outside
        inside.imageLabels = ["document"]
        XCTAssertTrue(inside.hasReadInside)
        inside = outside
        inside.speech = "hello"
        XCTAssertTrue(inside.hasReadInside)
    }

    func testTryAgainResetsTheBadRequestCount() async throws {
        let bad = FakeClaudeTransport.Reply.http(status: 400, body: ClaudeFixtures.error("invalid_request_error", "Could not process image"), headers: [:])
        let (router, _, _, _) = await makeRouter([bad, bad, bad, bad])
        for _ in 0..<3 { _ = try await router.answer(input) }
        await router.tryAgainNow()
        _ = try await router.answer(input)
        let pause = await router.pause
        XCTAssertNil(pause, "one bad request after Try Again doesn't pause again")
    }

    func testEffortSetsRoomAndTime() {
        XCTAssertEqual(ClaudeRequestBuilder.maxTokens(for: .low, wanted: 8000), 8000)
        XCTAssertEqual(ClaudeRequestBuilder.maxTokens(for: .max, wanted: 8000), 32_000)
        XCTAssertGreaterThan(ClaudeRequestBuilder.timeout(for: .xhigh), ClaudeRequestBuilder.timeout(for: .low))
        XCTAssertEqual(ClaudeFileCall.folderChoices(["Taxes", "taxes", "None", "Bills"]), ["none", "Taxes", "Bills"])
        XCTAssertNil(ClaudePrice.forModel("claude-sonnet-5-6-not-a-date"))
    }

    func testOneBadRequestOnlyFallsBackForThatFileButSeveralInARowPause() async throws {
        let bad = FakeClaudeTransport.Reply.http(status: 400, body: ClaudeFixtures.error("invalid_request_error", "Could not process image"), headers: [:])
        let (router, transport, _, _) = await makeRouter([bad, good, bad, bad, bad])
        let first = try await router.answer(input)
        XCTAssertEqual(first.provenance.fallbackReason, .badRequest)
        let afterOne = await router.pause
        XCTAssertNil(afterOne, "one bad file doesn't pause Claude")
        let second = try await router.answer(input)
        XCTAssertEqual(second.provenance.provider, .claude)
        _ = try await router.answer(input)
        _ = try await router.answer(input)
        let afterTwo = await router.pause
        XCTAssertNil(afterTwo, "the good answer reset the count")
        _ = try await router.answer(input)
        let status = await router.status
        XCTAssertEqual(status, .paused(.badRequest, until: nil))
        XCTAssertEqual(transport.requestCount, 5)
    }

    func testABadKeyWaitsForThePerson() async throws {
        let (router, transport, _, clock) = await makeRouter([.http(status: 401, body: ClaudeFixtures.error("authentication_error", "invalid x-api-key"),
                                                                    headers: [:])])
        _ = try await router.answer(input)
        let status = await router.status
        XCTAssertEqual(status, .paused(.badKey, until: nil))
        clock.advance(86_400)
        let later = try await router.answer(input)
        XCTAssertEqual(later.provenance.fallbackReason, .badKey)
        XCTAssertEqual(transport.requestCount, 1)

        // Try Again Now sends the next file.
        await router.tryAgainNow()
        transport.enqueue(good)
        let retried = try await router.answer(input)
        XCTAssertEqual(retried.provenance.provider, .claude)
        XCTAssertEqual(transport.requestCount, 2)

        // A new key also clears it, and so does a relaunch.
        transport.enqueue(.http(status: 403, body: ClaudeFixtures.error("permission_error", "No access"), headers: [:]))
        _ = try await router.answer(input)
        let forbidden = await router.status
        XCTAssertEqual(forbidden, .paused(.forbidden, until: nil))
        await router.update(settings: ClaudeSettings(isOn: true), key: ClaudeAPIKey("another-test-key-not-real"), models: ClaudeFixtures.models)
        let afterNewKey = await router.status
        XCTAssertEqual(afterNewKey, .on(model: ClaudeFixtures.model("claude-haiku-5-5"), effort: .low))

        transport.enqueue(.http(status: 404, body: ClaudeFixtures.error("not_found_error", "model: claude-haiku-5-5"), headers: [:]))
        _ = try await router.answer(input)
        let missing = await router.status
        XCTAssertEqual(missing, .paused(.modelMissing, until: nil))
        await router.resetOnLaunch()
        let relaunched = await router.status
        XCTAssertEqual(relaunched, .on(model: ClaudeFixtures.model("claude-haiku-5-5"), effort: .low))
    }

    func testRefusalsCutOffsAndBadAnswersDontPause() async throws {
        let (router, transport, apple, clock) = await makeRouter([
            .http(status: 200, body: ClaudeFixtures.message(text: "", stopReason: "refusal"), headers: [:]),
            .http(status: 200, body: ClaudeFixtures.message(text: "{\"whatItIs\":", stopReason: "max_tokens"), headers: [:]),
            .http(status: 200, body: ClaudeFixtures.message(text: "not json"), headers: [:])
        ])
        for reason in [ClaudeSkipReason.refused, .cutOff, .badAnswer] {
            let routed = try await router.answer(input)
            XCTAssertEqual(routed.provenance.provider, .apple)
            XCTAssertEqual(routed.provenance.fallbackReason, reason)
            let pause = await router.pause
            XCTAssertNil(pause)
        }
        XCTAssertEqual(apple.calls, 3)
        XCTAssertEqual(transport.requestCount, 3)
        let ledger = await router.ledger
        XCTAssertEqual(ledger.month(of: clock.now)["claude-haiku-5-5"]?.calls, 3, "tokens spent on unusable answers still count")
    }

    func testAModelThatCantSeePicturesGetsWordsOnly() async throws {
        let answer = ClaudeFixtures.message(text: ClaudeFixtures.goodAnswer, model: "claude-sonnet-5")
        let (router, transport, _, _) = await makeRouter([.http(status: 200, body: answer, headers: [:])],
                                                         settings: ClaudeSettings(isOn: true, choice: .pinned(id: "claude-sonnet-5"), effort: .medium))
        let routed = try await router.answer(input)
        XCTAssertEqual(routed.provenance.sentPicture, false)
        XCTAssertEqual(routed.provenance.effort, "medium")
        let body = String(decoding: try XCTUnwrap(transport.requests.first?.httpBody), as: UTF8.self)
        XCTAssertFalse(body.contains("\"image\""))
        XCTAssertFalse(body.contains("A picture of the file"))
    }

    func testOtherCallsGoThroughClaude() async throws {
        let (router, _, _, clock) = await makeRouter([
            .http(status: 200, body: ClaudeFixtures.message(text: #"{"groups": []}"#), headers: [:]),
            .http(status: 200, body: ClaudeFixtures.message(text: "Utility bills"), headers: [:])
        ])
        let groups = try await router.groups(GroupsQuestion(instructions: "Group rules", prompt: "1. a.pdf"))
        XCTAssertEqual(groups.value, GroupsAnswer(groups: []))
        XCTAssertEqual(groups.provenance.provider, .claude)
        XCTAssertNil(groups.provenance.sentText)
        let note = try await router.folderNote(NoteQuestion(instructions: "Note rules", prompt: "Folder: Bills"))
        XCTAssertEqual(note.value, "Utility bills")
        let counts = await router.ledger.month(of: clock.now)["claude-haiku-5-5"]
        XCTAssertEqual(counts?.calls, 2)
        XCTAssertEqual(counts?.files, 0)
    }
}

final class ClaudeRecordTests: XCTestCase {
    func testTheLedgerRollsOverByMonthAndEstimatesCost() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let november = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 23)))
        let december = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 1)))
        var ledger = ClaudeUsageLedger()
        let million = ClaudeUsage(inputTokens: 1_000_000, outputTokens: 1_000_000, cacheCreationInputTokens: 1_000_000,
                                  cacheReadInputTokens: 1_000_000)
        ledger.record(million, modelID: "claude-haiku-5-5", kind: .file, date: november, calendar: calendar)
        ledger.record(ClaudeUsage(inputTokens: 10, outputTokens: 5), modelID: "claude-haiku-5-5", kind: .search, date: december, calendar: calendar)
        ledger.record(ClaudeUsage(inputTokens: 10, outputTokens: 5), modelID: "claude-mystery-1", kind: .file, date: december, calendar: calendar)

        XCTAssertEqual(ClaudeUsageLedger.monthKey(for: november, calendar: calendar), "2026-11")
        XCTAssertEqual(ledger.month(of: november, calendar: calendar)["claude-haiku-5-5"]?.files, 1)
        XCTAssertEqual(ledger.total(of: december, calendar: calendar).calls, 2)
        XCTAssertEqual(ledger.total(of: december, calendar: calendar).files, 1)
        // $0.10 input + $0.50 output + $0.125 cache writes + $0.01 cache reads.
        let cost = ledger.estimatedCost(of: november, calendar: calendar)
        XCTAssertEqual(cost.dollars, 0.735, accuracy: 0.000_001)
        XCTAssertTrue(cost.isComplete)
        XCTAssertEqual(ledger.estimatedCost(of: december, calendar: calendar).unpricedModels, ["claude-mystery-1"])

        XCTAssertEqual(try JSONDecoder().decode(ClaudeUsageLedger.self, from: JSONEncoder().encode(ledger)), ledger)
        XCTAssertEqual(try JSONDecoder().decode(ClaudeUsageLedger.self, from: Data("{}".utf8)), ClaudeUsageLedger())
        let old = try JSONDecoder().decode(ClaudeUsageLedger.self,
                                           from: Data(#"{"months": {"2026-10": {"claude-haiku-5-5": {"files": 3, "inputTokens": 900}}}}"#.utf8))
        XCTAssertEqual(old.months["2026-10"]?["claude-haiku-5-5"], ClaudeTokenCounts(files: 3, inputTokens: 900))
    }

    func testPrices() {
        XCTAssertEqual(ClaudePrice.forModel("claude-haiku-5-5")?.cacheRead ?? 0, 0.01, accuracy: 0.000_001)
        XCTAssertEqual(ClaudePrice.forModel("claude-haiku-5-5")?.cacheWrite ?? 0, 0.125, accuracy: 0.000_001)
        XCTAssertEqual(ClaudePrice.forModel("claude-haiku-4-5-20251001"), ClaudePrice.table["claude-haiku-4-5"])
        XCTAssertEqual(ClaudePrice.forModel("claude-sonnet-5-5"), ClaudePrice.table["claude-sonnet-5-5"], "not mistaken for Sonnet 5")
        XCTAssertNil(ClaudePrice.forModel("claude-unknown-9"))
    }

    func testProvenanceRoundTripsAndOldDataLoads() throws {
        let provenance = AnswerProvenance(provider: .claude, modelID: "claude-haiku-5-5", modelDisplayName: "Claude Haiku 5.5", effort: "low",
                                          sentText: true, sentPicture: false, fallbackReason: nil, date: Date(timeIntervalSince1970: 1_795_000_000))
        XCTAssertEqual(try JSONDecoder().decode(AnswerProvenance.self, from: JSONEncoder().encode(provenance)), provenance)
        let fallback = AnswerProvenance(provider: .apple, sentText: false, sentPicture: false, fallbackReason: .outOfCredits)
        XCTAssertEqual(try JSONDecoder().decode(AnswerProvenance.self, from: JSONEncoder().encode(fallback)), fallback)

        XCTAssertEqual(try JSONDecoder().decode(AnswerProvenance.self, from: Data("{}".utf8)), AnswerProvenance(provider: nil))
        let older = try JSONDecoder().decode(AnswerProvenance.self, from: Data(#"{"provider": "apple"}"#.utf8))
        XCTAssertEqual(older.provider, .apple)
        XCTAssertNil(older.sentText)
        // Values from a newer version don't stop the rest loading.
        let newer = try JSONDecoder().decode(AnswerProvenance.self, from: Data(
            #"{"provider": "someone-new", "modelID": "claude-x", "fallbackReason": "aNewReason", "sentText": "yes"}"#.utf8))
        XCTAssertNil(newer.provider)
        XCTAssertNil(newer.fallbackReason)
        XCTAssertNil(newer.sentText)
        XCTAssertEqual(newer.modelID, "claude-x")
    }
}

/// Each kind of question, fed answers Claude should never give but might: every one ends with
/// Apple's answer for that item (or a safe one), no pause, and the tokens counted.
final class ClaudeMalformedAnswerTests: XCTestCase {
    private let folders = [
        Destination(id: "acme", name: "Acme Inc.", purpose: "Invoices and contracts from Acme"),
        Destination(id: "bills", name: "Bills", purpose: "Utility and phone bills")
    ]

    private func makeRouter(_ replies: [FakeClaudeTransport.Reply]) async -> (ClaudeRouter, FakeClaudeTransport, FakeApple, FakeClock) {
        let transport = FakeClaudeTransport(replies)
        let apple = FakeApple()
        let clock = FakeClock()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let router = ClaudeRouter(client: ClaudeClient(transport: transport), apple: apple, calendar: calendar, clock: { clock.now })
        await router.update(settings: ClaudeSettings(isOn: true), key: fakeKey, models: ClaudeFixtures.models)
        return (router, transport, apple, clock)
    }

    private func reply(_ text: String, stopReason: String = "end_turn") -> FakeClaudeTransport.Reply {
        .http(status: 200, body: ClaudeFixtures.message(text: text, stopReason: stopReason), headers: [:])
    }

    func testAFolderWhoseNameEndsInAFullStopCanBeChosen() {
        // The schema offers "Acme Inc." exactly; trimming the stop used to leave no match.
        XCTAssertEqual(DecisionCheck.destination(for: "Acme Inc.", destinations: folders, locked: [])?.id, "acme")
        XCTAssertEqual(DecisionCheck.destination(for: "acme inc.", destinations: folders, locked: [])?.id, "acme")
        XCTAssertEqual(DecisionCheck.destination(for: "\"Bills\".", destinations: folders, locked: [])?.id, "bills")
        XCTAssertNil(DecisionCheck.destination(for: "Acme", destinations: folders, locked: []))
        // In quotes, as Apple's model sometimes answers: the stop is part of the name.
        XCTAssertEqual(DecisionCheck.destination(for: "\"Acme Inc.\"", destinations: folders, locked: [])?.id, "acme")
        XCTAssertEqual(DecisionCheck.destination(for: "“Acme Inc.”", destinations: folders, locked: [])?.id, "acme")
        // Two folders "Bills" and "Bills.": each answer picks its own, quoted or not.
        let twins = [Destination(id: "plain", name: "Bills", purpose: "Bills"), Destination(id: "stop", name: "Bills.", purpose: "Other bills")]
        XCTAssertEqual(DecisionCheck.destination(for: "Bills", destinations: twins, locked: [])?.id, "plain")
        XCTAssertEqual(DecisionCheck.destination(for: "Bills.", destinations: twins, locked: [])?.id, "stop")
        XCTAssertEqual(DecisionCheck.destination(for: "'Bills'", destinations: twins, locked: [])?.id, "plain")
        XCTAssertEqual(DecisionCheck.destination(for: "\"Bills.\"", destinations: twins, locked: [])?.id, "stop")
        let facts = FileFacts(fileName: "scan0001.pdf", text: "Acme Inc. invoice for consulting, contract 12")
        let answer = ModelAnswer(whatItIs: "An invoice from Acme Inc.", name: "Acme invoice", nameConfidence: 90,
                                 folder: "Acme Inc.", folderConfidence: 95)
        let checked = ModelDecisionCheck.check(answer, facts: facts, destinations: folders, locked: [])
        XCTAssertEqual(checked.namedFolderID, "acme")
        XCTAssertEqual(checked.decision.destinationID, "acme")
    }

    func testOddFileAnswersAreMadeSafe() async throws {
        // Extra keys, a folder that isn't offered, a name with path separators and an extension,
        // and scores outside 0...100 (one a fraction).
        let odd = """
        {"whatItIs": "A bill", "name": "../Acme/power bill.docx", "nameConfidence": 0.9, "folder": "Receipts",
         "folderConfidence": 250, "reasoning": "extra", "folders": ["Bills"]}
        """
        let (router, _, apple, _) = await makeRouter([reply(odd)])
        let input = FileAnswerInput(facts: FileFacts(fileName: "scan0001.pdf", text: "Acme power bill"), instructions: "Rules",
                                    folderNames: folders.map(\.name))
        let routed = try await router.answer(input)
        XCTAssertEqual(routed.provenance.provider, .claude)
        XCTAssertEqual(apple.calls, 0)
        XCTAssertEqual(routed.value.folderConfidence, 100)
        XCTAssertEqual(routed.value.nameConfidence, 1)
        let checked = ModelDecisionCheck.check(routed.value, facts: input.facts, destinations: folders, locked: [])
        XCTAssertNil(checked.namedFolderID, "a folder that wasn't offered is no folder")
        XCTAssertNil(checked.decision.destinationID)
        XCTAssertFalse(checked.decision.isConfident)
        XCTAssertNil(checked.decision.proposedName, "a 1% name isn't shown")
        let named = RenameCheck.acceptedName(original: "scan0001.pdf", proposed: SmartName.clean("../Acme/power bill.docx"))
        XCTAssertEqual(named, "Acmepower bill.pdf", "no path separators, and the file keeps its own extension")
    }

    func testBadGroupNoteAndSearchAnswersGoToApple() async throws {
        let (router, transport, apple, clock) = await makeRouter([
            reply("not json"),
            reply(#"{"groups": [{"name": "Denver trip", "files": [1, 2"#, stopReason: "max_tokens"),
            reply(#"{"groups": [{"name": "Denver trip"}]}"#),
            reply("  \n "),
            reply("", stopReason: "refusal"),
            reply(#"{"words": ["dentist"]}"#),
            reply(#"{"words": ["dent"#, stopReason: "max_tokens")
        ])
        let groupsQuestion = GroupsQuestion(instructions: "Group rules", prompt: "1. a.pdf\n2. b.pdf")
        for reason in [ClaudeSkipReason.badAnswer, .cutOff, .badAnswer] {
            let groups = try await router.groups(groupsQuestion)
            XCTAssertEqual(groups.provenance.provider, .apple)
            XCTAssertEqual(groups.provenance.fallbackReason, reason)
            XCTAssertEqual(groups.value, GroupsAnswer(groups: []))
        }
        let noteQuestion = NoteQuestion(instructions: "Note rules", prompt: "Folder: Bills")
        for reason in [ClaudeSkipReason.badAnswer, .refused] {
            let note = try await router.folderNote(noteQuestion)
            XCTAssertEqual(note.provenance.provider, .apple)
            XCTAssertEqual(note.provenance.fallbackReason, reason)
            XCTAssertEqual(note.value, "none")
        }
        let searchQuestion = SearchQuestion(instructions: "Search rules", prompt: "Find: the dentist bill")
        for reason in [ClaudeSkipReason.badAnswer, .cutOff] {
            let found = try await router.search(searchQuestion)
            XCTAssertEqual(found.provenance.provider, .apple)
            XCTAssertEqual(found.provenance.fallbackReason, reason)
            XCTAssertEqual(found.value.words, ["apple"])
        }
        XCTAssertEqual(apple.calls, 7)
        XCTAssertEqual(transport.requestCount, 7)
        let pause = await router.pause
        XCTAssertNil(pause, "an unusable answer is about one item only")
        let counts = await router.ledger.month(of: clock.now)["claude-haiku-5-5"]
        XCTAssertEqual(counts?.calls, 7, "tokens spent on unusable answers still count")
        XCTAssertEqual(counts?.files, 0)
    }
}
