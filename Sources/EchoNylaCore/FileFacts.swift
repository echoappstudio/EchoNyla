import Darwin
import Foundation
import UniformTypeIdentifiers

/// Broad file kinds, from the file extension.
public enum FileKind: String, Codable, Sendable, CaseIterable {
    case pdf, document, spreadsheet, presentation, image, audio, video, archive, installer, text, code, other

    private static let extensions: [FileKind: Set<String>] = [
        .pdf: ["pdf"],
        .document: ["doc", "docx", "pages", "rtf", "rtfd", "odt"],
        .spreadsheet: ["xls", "xlsx", "numbers", "csv", "tsv", "ods"],
        .presentation: ["ppt", "pptx", "key", "odp"],
        .image: ["png", "jpg", "jpeg", "heic", "heif", "gif", "tif", "tiff", "webp", "bmp", "svg", "raw", "dng"],
        .audio: ["mp3", "m4a", "wav", "aiff", "aif", "flac", "aac", "ogg"],
        .video: ["mov", "mp4", "m4v", "avi", "mkv", "webm"],
        .archive: ["zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar"],
        .installer: ["dmg", "pkg", "mpkg", "app"],
        .text: ["txt", "md", "markdown", "log"],
        .code: ["swift", "py", "js", "ts", "json", "html", "css", "sh", "yml", "yaml", "xml", "c", "h", "m", "java", "rb", "go", "rs"]
    ]

    public static func from(fileExtension: String) -> FileKind {
        let ext = fileExtension.lowercased()
        for kind in FileKind.allCases where extensions[kind]?.contains(ext) == true { return kind }
        return .other
    }

    public var label: String {
        switch self {
        case .pdf: return "PDF"
        case .document: return "document"
        case .spreadsheet: return "spreadsheet"
        case .presentation: return "presentation"
        case .image: return "image"
        case .audio: return "audio"
        case .video: return "video"
        case .archive: return "archive"
        case .installer: return "installer"
        case .text: return "text file"
        case .code: return "code"
        case .other: return "file"
        }
    }
}

/// What EchoNyla found out about one file, all on this Mac: its name, kind, where it was
/// downloaded from, and (when allowed) text and image labels from inside it.
public struct FileFacts: Equatable, Sendable {
    public var fileName: String
    public var kind: FileKind
    public var byteCount: Int64?
    public var modified: Date?
    public var isScreenshot: Bool
    /// Websites the file was downloaded from (host names, e.g. "chase.com").
    public var downloadedFrom: [String]
    /// Text read from inside the file (PDF, document, text, or recognized in an image). May be empty.
    public var text: String
    /// What an image shows, from Apple's on-device image classification (e.g. "receipt", "document").
    public var imageLabels: [String]
    public var pageCount: Int?
    /// Words spoken at the start of a recording or video (its first minute), from Apple's on-device speech recognition.
    public var speech: String
    /// People, places and companies named in the text, from Apple's Natural Language framework.
    public var names: [String]
    /// The text's language when it isn't English ("French"), from Natural Language.
    public var language: String?

    public init(fileName: String, byteCount: Int64? = nil, modified: Date? = nil, isScreenshot: Bool = false,
                downloadedFrom: [String] = [], text: String = "", imageLabels: [String] = [], pageCount: Int? = nil,
                speech: String = "", names: [String] = [], language: String? = nil) {
        self.fileName = fileName
        self.kind = FileKind.from(fileExtension: URL(fileURLWithPath: fileName).pathExtension)
        self.byteCount = byteCount
        self.modified = modified
        self.isScreenshot = isScreenshot
        self.downloadedFrom = downloadedFrom
        self.text = text
        self.imageLabels = imageLabels
        self.pageCount = pageCount
        self.speech = speech
        self.names = names
        self.language = language
    }

    public var fileExtension: String { URL(fileURLWithPath: fileName).pathExtension.lowercased() }

    /// True when something beyond the file name tells what the file is.
    public var hasContentEvidence: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !speech.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !imageLabels.isEmpty || !downloadedFrom.isEmpty
    }

    /// True when anything here was read from inside the file (its text, speech, what's in a
    /// picture, names, language or page count), which only happens with "Look inside files" on.
    public var hasReadInside: Bool {
        !text.isEmpty || !speech.isEmpty || !imageLabels.isEmpty || !names.isEmpty || language != nil || pageCount != nil
    }

    /// The facts as Apple Intelligence sees them. Long numbers (account, card, order and phone
    /// numbers) are hidden, and the text is shortened.
    public func promptText(textLimit: Int = 1_200) -> String {
        var lines = ["File name: \(TextTools.redactLongNumbers(TextTools.promptLine(fileName)))", "Kind: \(kind.label)"]
        if isScreenshot { lines.append("macOS marks this as a screenshot.") }
        if let pageCount { lines.append("Pages: \(pageCount)") }
        if !downloadedFrom.isEmpty { lines.append("Downloaded from: \(downloadedFrom.joined(separator: ", "))") }
        if !imageLabels.isEmpty { lines.append("The image shows: \(TextTools.promptLine(imageLabels.joined(separator: ", ")))") }
        if !names.isEmpty { lines.append("Names in it: \(TextTools.redactLongNumbers(TextTools.promptLine(names.joined(separator: ", "))))") }
        if let language { lines.append("Language: \(language)") }
        // Invisible marks go first: a zero-width space or soft hyphen between digit groups would
        // otherwise split a card number into short pieces that each stay.
        let cleanText = TextTools.promptLine(text)
        if !cleanText.isEmpty {
            // Numbers are hidden before the text is cut, so a card number at the cut can't keep half its digits.
            lines.append("Text inside the file (start): \(String(TextTools.redactLongNumbers(cleanText).prefix(textLimit)))")
        }
        let cleanSpeech = TextTools.promptLine(speech)
        if !cleanSpeech.isEmpty {
            lines.append("Spoken in the first minute: \(String(TextTools.redactLongNumbers(cleanSpeech).prefix(textLimit)))")
        }
        return lines.joined(separator: "\n")
    }
}

public enum TextTools {
    /// True when the text has the "#####" EchoNyla puts in place of long numbers.
    public static func hasNumberMask(_ text: String) -> Bool {
        text.contains("###")
    }

    /// The text without "#####" masks (and the spaces or dashes left around them).
    public static func removeNumberMasks(_ text: String) -> String {
        guard hasNumberMask(text) else { return text }
        let cleaned = text.replacingOccurrences(of: #"[\s\-–—_]*#{3,}[\s\-–—_]*"#, with: " ", options: .regularExpression)
        return cleaned.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Hides account, card, phone and ID numbers so they never reach the model: a run of 5 or more
    /// digits, or digits broken up by spaces, dashes, dots, slashes, underscores or brackets ("4111 1111 1111 1111",
    /// "123-45-6789", "(555) 123-4567") that come to 9 or more in all, become # signs. Dates
    /// ("2026-11-29") and amounts ("1,234.56") stay. Digits in any script count.
    public static func redactLongNumbers(_ text: String, minimumRun: Int = 5, minimumSpread: Int = 9) -> String {
        let characters = Array(text)
        // Spaces of any width (no-break, thin, figure, ideographic) and dashes of any kind (figure,
        // en, em, minus, full-width), so "4111 1111 1111 1111" with thin spaces or em dashes is one number.
        let spaces: Set<Character> = [" ", "\u{00A0}", "\u{2007}", "\u{2009}", "\u{202F}", "\u{3000}"]
        let dashes: Set<Character> = ["-", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "\u{2212}", "\u{FF0D}"]
        let closing: Set<Character> = [")", "\u{FF09}"]
        let separators = spaces.union(dashes).union(closing).union([".", "/", "(", "_", "\u{FF0E}", "\u{FF0F}", "\u{FF08}"])
        // A digit with a mark on it ("4" plus an accent) or a superscript is still a digit.
        func isDigit(_ character: Character) -> Bool {
            guard let first = character.unicodeScalars.first else { return false }
            return first.properties.numericType == .decimal || first.properties.numericType == .digit
        }
        var result = ""
        var index = 0
        while index < characters.count {
            guard isDigit(characters[index]) else {
                result.append(characters[index])
                index += 1
                continue
            }
            // The whole number: digit groups joined by at most three separators in a row.
            var cursor = index, end = index, digits = 0, run = 0, longestRun = 0
            var groups: [Int] = []
            // The separators before the current group: "." before two digits is an amount's cents.
            var before: [Character] = []
            while cursor < characters.count {
                if isDigit(characters[cursor]) {
                    digits += 1
                    run += 1
                    longestRun = max(longestRun, run)
                    cursor += 1
                    end = cursor
                    if cursor == characters.count || !isDigit(characters[cursor]) { groups.append(run) }
                    continue
                }
                var gap = cursor
                while gap < characters.count, gap - cursor < 3, separators.contains(characters[gap]) { gap += 1 }
                guard gap > cursor, gap < characters.count, isDigit(characters[gap]) else { break }
                // A plain space joins groups of the same size ("4111 1111", "06 12") or of two to four
                // digits ("415 555 0123", "123 45 6789"), or follows a bracket ("(555) 123"): a column of
                // amounts ("12.50 3.25 8.99") is separate numbers.
                let between = Array(characters[cursor..<gap])
                if between.allSatisfy({ spaces.contains($0) }) {
                    // "12.50 125.00": a space after cents ends the amount.
                    guard !(run == 2 && before == ["."]) else { break }
                    var next = gap
                    while next < characters.count, isDigit(characters[next]) { next += 1 }
                    let following = next - gap
                    let sameOrShort = run >= 2 && (following == run || ((2...4).contains(run) && (2...4).contains(following)))
                    // A run of 5 or more is hidden anyway, so the groups before it go with it
                    // ("030 12345678", "4222 2222 22222"), unless they are a date or a year ("2026-11-29 100234").
                    // (Once a long run is in, the number is hidden anyway: no need to look at it all again.)
                    let beforeLong = run >= 2 && following >= minimumRun
                        && (longestRun >= minimumRun || !Self.looksLikeDatesOrCounts(String(characters[index..<cursor]), groups: groups))
                    // "+33 6 12 34 56 78": a lone digit before pairs.
                    let loneBeforePair = run == 1 && following == 2
                    // Amex and Diners: "3782 822463 10005", "3056 930902 5904". (Indexed: `suffix(2) == [4, 6]`
                    // copies every group so far, which made long lists of numbers slow.)
                    let cardEnd = groups.count >= 2 && groups[groups.count - 2] == 4 && groups[groups.count - 1] == 6
                        && (4...5).contains(following)
                    // UK mobiles: "07700 900 123".
                    let mobileEnd = run >= minimumRun && following == 3 && next + 1 < characters.count
                        && spaces.contains(characters[next]) && isDigit(characters[next + 1])
                    guard sameOrShort || beforeLong || loneBeforePair || cardEnd || mobileEnd else { break }
                } else if between.contains(where: { spaces.contains($0) }), !between.contains(where: { closing.contains($0) }) {
                    // A dash with a space on each side ("4111 - 1111") joins like a dash.
                    guard between.count == 3, spaces.contains(between[0]), dashes.contains(between[1]), spaces.contains(between[2]) else { break }
                }
                run = 0
                before = between
                cursor = gap
            }
            // Dates, years and short counts ("2026-11-29 3 items", "2019 2020 2021", "5 10 15 20")
            // aren't account numbers: groups of one or two digits and years, with a year among them
            // or at most four groups.
            let span = String(characters[index..<end])
            let spread = digits >= minimumSpread && !Self.looksLikeDatesOrCounts(span, groups: groups)
            if (longestRun >= minimumRun || spread)
                && !Self.isZipCode(characters, from: index, to: end, groups: groups)
                && !Self.isCompactDate(characters, from: index, to: end, groups: groups) {
                result += String(repeating: "#", count: digits)
            } else {
                result += String(characters[index..<end])
            }
            index = end
        }
        return result
    }

    private static func looksLikeDatesOrCounts(_ span: String, groups: [Int]) -> Bool {
        let numbers = span.split(whereSeparator: { !$0.isNumber }).map(String.init)
        let isYear: (String) -> Bool = { $0.count == 4 && ($0.hasPrefix("19") || $0.hasPrefix("20")) }
        guard numbers.allSatisfy({ $0.count <= 2 || isYear($0) }) else { return false }
        return numbers.contains(where: isYear) || numbers.count <= 4
    }

    private static let stateCodes: Set<String> = Set(("AL AK AZ AR CA CO CT DE DC FL GA HI ID IL IN IA KS KY LA ME MD MA MI MN MS MO "
        + "MT NE NV NH NJ NM NY NC ND OH OK OR PA RI SC SD TN TX UT VT VA WA WV WI WY PR VI GU AS MP AA AE AP")
        .split(separator: " ").map(String.init))

    /// "Springfield, IL 62704", "CA 90210-1234": a ZIP code after a state is an address, not an account.
    private static func isZipCode(_ characters: [Character], from start: Int, to end: Int, groups: [Int]) -> Bool {
        guard groups == [5] || (groups == [5, 4] && characters[start + 5] == "-" && end - start == 10),
              start >= 3, characters[start - 1] == " " else { return false }
        let state = String(characters[start - 3..<start - 1])
        guard stateCodes.contains(state) else { return false }
        return start == 3 || characters[start - 4] == " " || characters[start - 4] == ","
    }

    /// "IMG_20261129_143005.jpg", "PXL_20261129_143005123", "Scan_20261129.pdf": a date (and time) written
    /// without separators, as phones and scanners name files. A lone 8-digit date only counts glued to a
    /// word by "_" or "-" or a letter, so "Account 20150612" stays hidden.
    private static func isCompactDate(_ characters: [Character], from start: Int, to end: Int, groups: [Int]) -> Bool {
        func value(_ from: Int, _ count: Int) -> Int? {
            var total = 0
            for offset in 0..<count {
                guard from + offset < characters.count, let digit = characters[from + offset].wholeNumberValue,
                      characters[from + offset].isASCII else { return nil }
                total = total * 10 + digit
            }
            return total
        }
        guard groups.first == 8, let year = value(start, 4), let month = value(start + 4, 2), let day = value(start + 6, 2),
              (1970...2099).contains(year), (1...12).contains(month), (1...31).contains(day) else { return false }
        switch groups.count {
        case 1:
            let glue: (Character) -> Bool = { $0 == "_" || $0 == "-" || $0.isLetter }
            return (start > 0 && glue(characters[start - 1])) || (end < characters.count && glue(characters[end]))
        case 2:
            guard [6, 9].contains(groups[1]), let hour = value(end - groups[1], 2), let minute = value(end - groups[1] + 2, 2),
                  let second = value(end - groups[1] + 4, 2) else { return false }
            return hour <= 23 && minute <= 59 && second <= 59
        default:
            return false
        }
    }

    /// The text without control, format (zero-width, right-to-left override) or other invisible
    /// characters, which could disguise a name or a message.
    public static func removingInvisibles(_ text: String) -> String {
        var kept = String.UnicodeScalarView()
        let scalars = Array(text.unicodeScalars)
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            index += 1
            // Page breaks ("\f" from Word and RTF files) and other line breaks keep the words apart.
            if ["\n", "\t", "\r", "\u{0B}", "\u{0C}", "\u{85}"].contains(scalar) { kept.append(" "); continue }
            // Joiners stay: emoji like 👨‍👩‍👧 and Persian or Indic names need them.
            if scalar == "\u{200C}" || scalar == "\u{200D}" { kept.append(scalar); continue }
            // The flags of England, Scotland and Wales are 🏴 plus a short code in invisible tag letters
            // ("gbsct") and an end tag. Only that shape stays: other tags could hide a message.
            if scalar == "\u{1F3F4}" {
                kept.append(scalar)
                var end = index
                while end < scalars.count, end - index < 6,
                      (0xE0030...0xE0039).contains(scalars[end].value) || (0xE0061...0xE007A).contains(scalars[end].value) { end += 1 }
                if end - index >= 3, end < scalars.count, scalars[end] == "\u{E007F}" {
                    kept.append(contentsOf: scalars[index...end])
                    index = end + 1
                }
                continue
            }
            if CharacterSet.controlCharacters.contains(scalar) { continue }
            // Hangul fillers and the blank Braille cell count as letters but show nothing.
            if ["\u{115F}", "\u{1160}", "\u{3164}", "\u{FFA0}", "\u{2800}"].contains(scalar) { continue }
            kept.append(scalar)
        }
        return String(kept)
    }

    /// An ending macOS knows as a file type ("command", "pdf", "app"), so adding it would change what
    /// the file is. Words and numbers after a dot ("Smith.Jones", "v1.2") aren't.
    public static func isKnownExtension(_ ending: String) -> Bool {
        guard !ending.isEmpty, ending.count <= 12, ending.allSatisfy({ $0.isLetter || $0.isNumber }),
              ending.contains(where: \.isLetter) else { return false }
        guard let type = UTType(filenameExtension: ending) else { return false }
        return !type.isDynamic
    }

    /// Folder endings macOS shows as an app or a package rather than a folder.
    static let bundleExtensions: Set<String> = ["app", "bundle", "framework", "plugin", "kext", "pkg", "mpkg", "photoslibrary",
                                                "rtfd", "workflow", "action", "prefpane", "saver", "appex", "xpc", "playground",
                                                "xcodeproj", "xcworkspace", "lproj", "scptd", "band", "logicx", "fcpbundle", "key", "pages", "numbers"]

    /// "Denver trip.app" would show up as a broken app, not a folder.
    public static func looksLikeBundle(_ name: String) -> Bool {
        bundleExtensions.contains(URL(fileURLWithPath: name).pathExtension.lowercased())
    }

    /// A name made safe to put on one line of a prompt: a file name with line breaks in it can't
    /// pose as more lines.
    public static func promptLine(_ text: String) -> String {
        collapseWhitespace(removingInvisibles(text))
    }

    public static func collapseWhitespace(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
    }

    /// "https://www.chase.com/statements?id=1" → "chase.com". Nil for anything that isn't a web address.
    public static func host(fromWhereFrom value: String) -> String? {
        guard let components = URLComponents(string: value.trimmingCharacters(in: .whitespaces)),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = components.host?.lowercased(), !host.isEmpty,
              // The host comes back decoded: "%0A" would put a line break in the prompt.
              host.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || ".-_:[]".unicodeScalars.contains($0) })
        else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    /// Lowercased words of 2+ letters or digits.
    public static func words(_ text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 2 }
    }
}

/// Where macOS recorded a file was downloaded from (Safari, Chrome and others set this).
public enum DownloadSource {
    static let attributeName = "com.apple.metadata:kMDItemWhereFroms"

    public static func hosts(at url: URL) -> [String] {
        hosts(fromWhereFroms: rawWhereFroms(at: url))
    }

    public static func hosts(fromWhereFroms values: [String]) -> [String] {
        var seen: [String] = []
        for value in values {
            guard let host = TextTools.host(fromWhereFrom: value), !seen.contains(host) else { continue }
            seen.append(host)
        }
        return seen
    }

    static func rawWhereFroms(at url: URL) -> [String] {
        let size = url.path.withCString { path in
            attributeName.withCString { name in getxattr(path, name, nil, 0, 0, 0) }
        }
        guard size > 0 else { return [] }
        var data = Data(count: size)
        let readSize = data.withUnsafeMutableBytes { buffer in
            url.path.withCString { path in
                attributeName.withCString { name in getxattr(path, name, buffer.baseAddress, size, 0, 0) }
            }
        }
        guard readSize == size,
              let value = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else { return [] }
        return (value as? [Any])?.compactMap { $0 as? String } ?? []
    }
}
