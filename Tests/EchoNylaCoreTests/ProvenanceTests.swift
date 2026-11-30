import Foundation
import XCTest
@testable import EchoNylaCore

final class ProvenanceTests: XCTestCase {
    func testOldActivityEntriesStillDecode() throws {
        let json = """
            [{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","date":786000000,"kind":"autoMoved","fileName":"bill.pdf",
              "detail":"Your rule","filePath":"/tmp/Bills/bill.pdf","isUndone":false}]
            """
        let entries = try JSONDecoder().decode([ActivityEntry].self, from: Data(json.utf8))
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].fileName, "bill.pdf")
        XCTAssertNil(entries[0].provenance)
    }

    func testOldFileInsightsStillDecode() throws {
        let json = """
            {"summary":"A water bill","nameIsSure":false,"folderIsSure":true,"reason":"Bills","names":[],"speech":""}
            """
        let insight = try JSONDecoder().decode(FileInsight.self, from: Data(json.utf8))
        XCTAssertEqual(insight.summary, "A water bill")
        XCTAssertNil(insight.provenance)
    }

    func testProvenanceRoundTrips() throws {
        let provenance = AnswerProvenance(provider: .claude, modelID: "claude-haiku-5-5", modelDisplayName: "Claude Haiku 5.5",
                                          effort: "low", sentText: true, sentPicture: false, date: Date(timeIntervalSince1970: 1_800_000_000))
        var entry = ActivityEntry(kind: .suggested, fileName: "a.pdf", detail: "", filePath: "/tmp/a.pdf")
        entry.provenance = provenance
        let back = try JSONDecoder().decode(ActivityEntry.self, from: JSONEncoder().encode(entry))
        XCTAssertEqual(back.provenance, provenance)
        let insight = FileInsight(summary: "A", provenance: .apple(date: Date(timeIntervalSince1970: 1_800_000_000)))
        XCTAssertEqual(try JSONDecoder().decode(FileInsight.self, from: JSONEncoder().encode(insight)).provenance?.provider, .apple)
    }

    func testASearchAnswerIsGroundedInTheSentence() {
        let answer = SearchAnswer(words: ["dentist", "invoice"], kinds: ["pdf", "spreadsheet"], screenshotsOnly: false,
                                  fromDay: "2026-10-01", toDay: "not a day", source: "")
        let request = answer.request(for: "the pdf from the dentist last month")
        XCTAssertEqual(request.words, ["dentist"])
        XCTAssertEqual(request.kinds, [.pdf])
        XCTAssertEqual(request.fromDay, "2026-10-01")
        XCTAssertNil(request.toDay)
        XCTAssertNil(request.source)
    }

    func testReasonsNameTheModelThatAnswered() {
        let claude = AnswerProvenance(provider: .claude, modelID: "claude-haiku-5-5", modelDisplayName: "Claude Haiku 5.5")
        let ai = FileDecision(destinationID: "bills", isConfident: false, reason: "A water bill", proposedName: nil, summary: "",
                              provenance: claude)
        let decision = AutoMovePolicy.decide(fileName: "scan.pdf", local: nil, ai: ai, aiHadContentEvidence: true,
                                             autoMoveEnabled: true, locked: [])
        XCTAssertEqual(decision, .suggest(destinationID: "bills", reason: "Claude Haiku 5.5: A water bill"))
        XCTAssertEqual(SuggestionWhy.from(reason: "Claude Haiku 5.5: A water bill")?.label, "Claude Haiku 5.5")
        var apple = ai
        apple.provenance = .apple(date: Date())
        XCTAssertEqual(AutoMovePolicy.decide(fileName: "scan.pdf", local: nil, ai: apple, aiHadContentEvidence: true,
                                             autoMoveEnabled: true, locked: []),
                       .suggest(destinationID: "bills", reason: "Apple Intelligence: A water bill"))
    }
}
