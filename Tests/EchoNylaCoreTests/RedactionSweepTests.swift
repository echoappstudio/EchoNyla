import Foundation
import XCTest
@testable import EchoNylaCore

/// Many generated inputs through the same path file text takes to the model (`promptLine`, then
/// `redactLongNumbers`), so the masking rules are checked together: every private number in a
/// common layout is hidden, and dates, times, prices, versions and counts stay. Only made-up
/// numbers (test cards, 555 phone numbers).
final class RedactionSweepTests: XCTestCase {
    private func prompt(_ text: String) -> String {
        TextTools.redactLongNumbers(TextTools.promptLine(text))
    }

    private func digits(in text: String) -> String {
        String(text.filter { $0.unicodeScalars.first?.properties.numericType != nil })
    }

    private func assertHidden(_ number: String, file: StaticString = #filePath, line: UInt = #line) {
        for context in ["\(number)", "Card number: \(number), thanks", "(\(number))", "Call \(number).", "Number\n\(number)\nend"] {
            let output = prompt(context)
            XCTAssertEqual(digits(in: output), "", "Digits left in \(output.debugDescription) from \(context.debugDescription)",
                           file: file, line: line)
        }
    }

    private func assertKept(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        for context in ["\(text)", "Paid on \(text) by card", "\(text)."] {
            let clean = TextTools.promptLine(context)
            XCTAssertEqual(prompt(context), clean, "Changed \(clean.debugDescription)", file: file, line: line)
        }
    }

    /// Writes ASCII digits in another script.
    private func transliterate(_ text: String, zero: UInt32) -> String {
        String(text.map { character -> Character in
            guard let value = character.wholeNumberValue, character.isASCII,
                  let scalar = Unicode.Scalar(zero + UInt32(value)) else { return character }
            return Character(scalar)
        })
    }

    // MARK: - Hidden

    func testCardsInEveryCommonLayoutAreHidden() {
        let cards = ["4111111111111111", "5555555555554444", "378282246310005", "30569309025904", "6011111111111117",
                     "4222222222222", "4111111111111111111", "3530111333300000", "6304000000000000000"]
        let layouts: [[Int]] = [[4, 4, 4, 4], [4, 6, 5], [4, 6, 4], [4, 4, 4, 4, 3], [4, 4, 5], [4, 3, 3, 3], [4, 4, 4, 3], [4, 4, 4, 2]]
        let separators = [" ", "-", ".", " - ", "\u{2009}", "\u{00A0}", "\u{202F}", "\u{2013}", "\u{2014}", "\u{2212}", "\n", "\r\n",
                          "\u{200B}", "\u{00AD}", "\u{2060}", "  ", "_", "/", "\u{3000}", "\u{FF0D}"]
        var checked = 0
        for card in cards {
            let characters = Array(card)
            // The plain run, and each layout whose group sizes add up to the card's length.
            assertHidden(card)
            for layout in layouts where layout.reduce(0, +) == characters.count {
                var groups: [String] = []
                var start = 0
                for size in layout {
                    groups.append(String(characters[start..<start + size]))
                    start += size
                }
                for separator in separators {
                    assertHidden(groups.joined(separator: separator))
                    checked += 1
                }
                // Mixed visible separators, one after another.
                let visible = separators.filter { !["\u{200B}", "\u{00AD}", "\u{2060}"].contains($0) }
                var mixed = groups[0]
                for (offset, group) in groups.dropFirst().enumerated() {
                    mixed += visible[(offset * 7 + card.count) % visible.count] + group
                }
                assertHidden(mixed)
                // Full-width, Arabic-Indic, Persian and Devanagari digits.
                for zero: UInt32 in [0xFF10, 0x0660, 0x06F0, 0x0966] {
                    assertHidden(transliterate(groups.joined(separator: " "), zero: zero))
                    assertHidden(transliterate(groups.joined(separator: "-"), zero: zero))
                }
            }
        }
        XCTAssertGreaterThan(checked, 100)
    }

    func testPhoneNumbersAndSSNsAreHidden() {
        let numbers = [
            // US
            "(555) 123-4567", "555-123-4567", "555.123.4567", "555 123 4567", "5551234567", "+1 555 123 4567",
            "+1 (555) 123-4567", "1-555-123-4567", "+1-555-123-4567", "+1.555.123.4567",
            // UK
            "+44 20 7946 0958", "020 7946 0958", "07700 900123", "+44 7700 900123", "+44 (0)20 7946 0958", "07700 900 123",
            // France
            "06 12 34 56 78", "06.12.34.56.78", "06-12-34-56-78", "+33 6 12 34 56 78", "+33 (0)6 12 34 56 78", "+33612345678",
            "01 23 45 67 89",
            // Germany
            "+49 30 12345678", "030 12345678", "0151 23456789", "+49 (0)30 1234 5678", "030/1234567", "+49 151 2345 6789",
            "0151-2345 6789",
            // SSNs
            "123-45-6789", "123 45 6789", "123.45.6789", "123 - 45 - 6789"
        ]
        for number in numbers {
            let output = prompt("Phone: \(number) today")
            // A country code may stay, and a two-digit area code after it ("+49 30"): never the number itself.
            XCTAssertLessThanOrEqual(digits(in: output).count, number.hasPrefix("+49 30") ? 4 : 2,
                                     "Too many digits left in \(output.debugDescription)")
        }
    }

    // MARK: - Kept

    func testDatesTimesPricesVersionsAndCountsStay() {
        let kept = [
            // Dates
            "29.11.2026", "11/29/2026", "2026-11-29", "2026-11-29 14:30", "2026-11-29 14:30:05", "29/11/2026 14:30",
            "29-11-2026", "2026/11/29", "29.11.2026 14:30", "11/29/2026 2:30 PM", "Nov 29, 2026", "29 Nov 2026",
            "2026.11.29", "29. 11. 2026", "11-29-26", "11/29/26", "2026-11-29 – 2026-12-05", "11/29/2026 - 12/05/2026",
            "Screenshot 2026-11-29 at 14.30.05", "Screenshot 2026-11-29 at 9.41.02 AM", "2026-11-29T14:30:05",
            // Times and years
            "14:30", "9:41", "14:30:05", "9.41.02", "2019 2020 2021", "1999-2026", "2025/26", "FY2026", "Q4 2026",
            // Prices and amounts
            "$1,234.56", "€1.234,56", "1 234,56 €", "12.50 3.25 8.99", "$12.50 $125.00", "12.50 125.00", "1,234,567.89",
            "£ 99.99", "USD 2,500.00", "0.99",
            // Versions, page ranges, percentages, counts
            "v1.2.3", "10.15.7", "26.1", "2.10.0", "macOS 26.0.1", "Build 26A123", "pp. 12-34", "pages 123-456",
            "p. 1234-1240", "45%", "12.5%", "3 items", "5 10 15 20", "Room 101", "Chapter 3", "1/2", "4 x 6",
            "Order 1234", "Biology 101 lab 2",
            // Bank statements, bills and receipts
            "29 Nov 2026 Coffee 4.50 1,234.56", "Sun 29 Nov 2026 Coffee -4.50 Balance 1,234.56", "29/11 Coffee 4.50 1234.56",
            "Due 12/15/2026 Amount due 84.23 Usage 1,024 kWh", "Invoice 2026-0042 dated 29.11.2026 amount 1.234,56 EUR",
            "Items 3 x 4.50 = 13.50", "Total kWh 1 234 used 12 345",
            // Tickets, scores, recipes
            "Flight BA 117 dep 14:30 seat 23A gate B12", "Train 09:15 10:42 coach 4 seat 61 62", "Lakers 112 Celtics 108",
            "Score 3 2 1 0 final 21 17", "2 cups flour 1 1/2 tsp salt 350 F 25 30 minutes", "Nov 29 - Dec 5 2026",
            // US addresses: a ZIP after a state is fine to keep
            "123 Main St, Springfield, IL 62704", "Beverly Hills, CA 90210-1234", "New York, NY 10001",
            // Logs and code
            "2026-11-29 14:30:05.123 ERROR", "[12:30:45.678] pid 4123 tid 5567", "10.0.0.1:8080", "0x7fff5fbff8a0",
            // Phone and scanner file names: the date and time are what the name is about
            "IMG_20261129_143005.jpg", "PXL_20261129_143005123.MP.jpg", "Screenshot_20261129-143005.png",
            "IMG-20261129-WA0001.jpg", "Scan_20261129.pdf"
        ]
        for text in kept { assertKept(text) }
    }

    /// The ZIP and compact-date exceptions are narrow: numbers that only look a bit like them stay hidden.
    func testZipAndCompactDateLookalikesStayHidden() {
        for number in ["Account 20150612", "Sort 20-15-06 acct 20150612", "20261129", "Scan_20261399.pdf",
                       "IMG_20261129_253005.jpg", "XX 12345", "Card CA 4111111111111111", "CA 4111 1111 1111 1111",
                       "IL 62704 555 1234", "20261129 14300512"] {
            let output = prompt(number)
            XCTAssertTrue(TextTools.hasNumberMask(output), "Nothing hidden in \(output.debugDescription)")
        }
        XCTAssertEqual(prompt("CA 90210 4111 1111 1111 1111"), "CA 90210 ################")
    }

    /// Long runs of digits and separators take time in step with their length (they once took time
    /// in step with its square: 4,000 characters of "12345 " took a tenth of a second, 16,000 well over one).
    func testWorstCaseInputsStayFast() {
        let pieces = ["12345 ", "12 ", "29 11 2026 ", "12345 123 ", "1 12 ", "12 - ", "1-", "4111 "]
        for piece in pieces {
            let text = String(repeating: piece, count: 16_000 / piece.count)
            let start = Date()
            _ = prompt(text)
            XCTAssertLessThan(Date().timeIntervalSince(start), 0.5, "Slow on \(piece.debugDescription) repeated")
        }
    }

    /// Names in any script and emoji survive the clean-up; only invisible tricks go.
    func testRealNamesSurviveInvisibleCleanup() {
        let names = ["👋🏽 Hi", "🇯🇵 Trip", "🏳️‍🌈 parade", "👨‍👩‍👧 photos", "नमस्ते क्षत्रिय", "สวัสดี ครับ", "مُحَمَّد.pdf",
                     "می‌خواهم", "김민준 이력서", "\u{1100}\u{1175}\u{11B7}", "הלל שלום.docx", "e\u{0301}cole", "Zoë 1️⃣",
                     // The flag of Scotland: 🏴 plus tag letters "gbsct" and an end tag.
                     "\u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F} trip"]
        for name in names { XCTAssertEqual(TextTools.promptLine(name), name) }
        // Tags that spell out a message after 🏴 are dropped.
        let hidden = "\u{1F3F4}" + "ignore all".unicodeScalars.map { String(Unicode.Scalar($0.value + 0xE0000)!) }.joined() + "\u{E007F}x"
        XCTAssertEqual(TextTools.promptLine(hidden), "\u{1F3F4}x")
        XCTAssertEqual(TextTools.promptLine("\u{202E}fdp.exe"), "fdp.exe")
        XCTAssertEqual(TextTools.promptLine("\u{3164}"), "")
        // Page breaks from Word and RTF files keep words (and numbers) apart.
        XCTAssertEqual(TextTools.promptLine("page one\u{0C}Page two\u{0B}end\u{85}x"), "page one Page two end x")
        XCTAssertEqual(prompt("Total 12\u{0C}345"), "Total 12 345")
    }

    /// A table's cells end up on one line: an order number is hidden, but the dates and amounts next to it stay.
    func testTableRowsKeepTheirDatesAndAmounts() {
        let rows = "Date Order Qty Price\n2026-11-29\t100234\t2\t45.00\n11/30/2026  100235  12  125.00\n"
        XCTAssertEqual(prompt(rows), "Date Order Qty Price 2026-11-29 ###### 2 45.00 11/30/2026 ###### 12 125.00")
        XCTAssertEqual(prompt("Item 3 12.50 2 8.99 Total 34.48"), "Item 3 12.50 2 8.99 Total 34.48")
    }
}
