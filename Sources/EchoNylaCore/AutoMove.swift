import Foundation

/// What to do with one new or dropped file.
public enum AutoMoveDecision: Equatable, Sendable {
    /// Move it now: the folder is certain.
    case move(destinationID: String, reason: String)
    /// Show a suggestion (or none) and wait for you.
    case suggest(destinationID: String?, reason: String)
    /// Leave it alone (still downloading, hidden, an installer…).
    case skip(reason: String)

    /// The decision for a file that already sits in the favorite folder `currentFolderID`: a move
    /// or suggestion to that same folder becomes a suggestion without a folder, so nothing is moved
    /// (or offered) into the place it's already in. The reason stays, and a sure name can still be applied.
    public func keepingInPlace(currentFolderID: String?) -> AutoMoveDecision {
        guard let currentFolderID else { return self }
        switch self {
        case .move(let destinationID, let reason) where destinationID == currentFolderID:
            return .suggest(destinationID: nil, reason: reason)
        case .suggest(let destinationID?, let reason) where destinationID == currentFolderID:
            return .suggest(destinationID: nil, reason: reason)
        default:
            return self
        }
    }
}

/// Decides when EchoNyla may move a file by itself.
///
/// Sure: your rules, macOS screenshots, patterns learned from 3+ of your moves, and Apple
/// Intelligence answers for a folder you described, marked confident and backed by more than the
/// file name (text inside the file, what an image shows, or the website it came from) or agreeing
/// with a local hint.
/// Everything else is only a suggestion. Folders reserved by a rule are never chosen by anything
/// but that rule.
public enum AutoMovePolicy {
    /// Partial downloads, temporary files and installers are never moved automatically.
    public static let ignoredExtensions: Set<String> = [
        "download", "crdownload", "part", "partial", "opdownload", "tmp", "icloud", "dmg", "pkg", "mpkg", "app"
    ]

    /// Downloads still being written by a browser. Clean Up leaves them out: moving or renaming one
    /// breaks the download.
    public static let partialDownloadExtensions: Set<String> = ["download", "crdownload", "part", "partial", "opdownload"]

    public static func isPartialDownload(fileName: String) -> Bool {
        partialDownloadExtensions.contains(URL(fileURLWithPath: fileName).pathExtension.lowercased())
    }

    /// True for the empty stand-in a browser makes under the final name while the real download is
    /// still written beside it (Firefox's "Report.pdf" next to "Report.pdf.part"). The finished file
    /// replaces it, so moving it early would sort an empty file and leave the real one behind.
    public static func isWaitingForDownload(fileName: String, siblingNames: Set<String>) -> Bool {
        partialDownloadExtensions.contains { siblingNames.contains(fileName + "." + $0) }
    }

    public static func isIgnored(fileName: String) -> Bool {
        fileName.hasPrefix(".") || ignoredExtensions.contains(URL(fileURLWithPath: fileName).pathExtension.lowercased())
    }

    public static func decide(fileName: String, local: RankedSuggestion?, ai: FileDecision?, aiHadContentEvidence: Bool,
                              autoMoveEnabled: Bool, locked: Set<String>) -> AutoMoveDecision {
        if isIgnored(fileName: fileName) {
            return .skip(reason: "Partial downloads, hidden files and installers are left alone.")
        }
        if let local, local.strength.isSure {
            let suggestion = local.suggestion
            return autoMoveEnabled ? .move(destinationID: suggestion.destinationID, reason: suggestion.reason)
                : .suggest(destinationID: suggestion.destinationID, reason: suggestion.reason)
        }
        if let ai, let destinationID = ai.destinationID, !locked.contains(destinationID) {
            if let local, local.suggestion.destinationID != destinationID {
                // Two different answers: let the person decide.
                return .suggest(destinationID: destinationID, reason: "\(ai.answeredBy): \(ai.reason)")
            }
            let agreesWithLocal = local?.suggestion.destinationID == destinationID
            let backed = aiHadContentEvidence || agreesWithLocal
            if autoMoveEnabled, ai.isConfident, backed {
                return .move(destinationID: destinationID, reason: "\(ai.answeredBy): \(ai.reason)")
            }
            return .suggest(destinationID: destinationID, reason: "\(ai.answeredBy): \(ai.reason)")
        }
        if let local {
            return .suggest(destinationID: local.suggestion.destinationID, reason: local.suggestion.reason)
        }
        return .suggest(destinationID: nil, reason: "No confident match. Choose a folder.")
    }
}

/// One file in a watched folder at one moment.
public struct FileSnapshot: Equatable, Sendable {
    public var path: String
    public var size: Int64
    public var modified: Date

    public init(path: String, size: Int64, modified: Date) {
        self.path = path
        self.size = size
        self.modified = modified
    }
}

/// Finds files that arrived in a watched folder and have finished arriving. Files that were
/// already there when watching started are never touched.
public struct FolderWatchState: Sendable {
    struct Tracked: Sendable {
        var size: Int64
        var modified: Date
        var stableSince: Date
        var handled: Bool
        /// Already there when watching started.
        var fromBaseline: Bool
    }

    var tracked: [String: Tracked] = [:]
    public private(set) var hasBaseline = false
    /// Files that arrived while watching and have gone again since the last update (moved away in
    /// Finder, renamed, deleted, or filed by EchoNyla itself), as they last looked.
    public private(set) var departed: [FileSnapshot] = []

    public init() {}

    /// A new file is still waiting to stop changing.
    public var isSettling: Bool { tracked.values.contains { !$0.handled } }

    /// The first look at the folder: everything already there counts as handled.
    public mutating func baseline(_ files: [FileSnapshot], now: Date) {
        tracked = [:]
        for file in files {
            tracked[file.path] = Tracked(size: file.size, modified: file.modified, stableSince: now, handled: true, fromBaseline: true)
        }
        departed = []
        hasBaseline = true
    }

    /// Paths of new files whose size and date haven't changed for `settleSeconds`, each reported once.
    public mutating func update(_ files: [FileSnapshot], now: Date, settleSeconds: TimeInterval = 20) -> [String] {
        guard hasBaseline else {
            baseline(files, now: now)
            return []
        }
        var present: Set<String> = []
        var ready: [String] = []
        let names = Set(files.map { ($0.path as NSString).lastPathComponent })
        for file in files {
            present.insert(file.path)
            if var entry = tracked[file.path] {
                let downloading = AutoMovePolicy.isWaitingForDownload(fileName: (file.path as NSString).lastPathComponent, siblingNames: names)
                if entry.size != file.size || entry.modified != file.modified || downloading {
                    entry.size = file.size
                    entry.modified = file.modified
                    entry.stableSince = now
                }
                if !entry.handled, now.timeIntervalSince(entry.stableSince) >= settleSeconds {
                    entry.handled = true
                    ready.append(file.path)
                }
                tracked[file.path] = entry
            } else {
                tracked[file.path] = Tracked(size: file.size, modified: file.modified, stableSince: now, handled: false, fromBaseline: false)
            }
        }
        departed = []
        for (path, entry) in tracked where !present.contains(path) {
            if !entry.fromBaseline { departed.append(FileSnapshot(path: path, size: entry.size, modified: entry.modified)) }
            tracked[path] = nil
        }
        departed.sort { $0.path < $1.path }
        return ready.sorted()
    }

    /// Marks a path as handled (for example a file EchoNyla itself renamed in place).
    public mutating func markHandled(_ path: String) {
        tracked[path]?.handled = true
    }
}

/// One thing EchoNyla did or suggested, shown in Activity with Undo.
public struct ActivityEntry: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case autoMoved, moved, renamed, suggested
        /// You moved a new file into a favorite folder in Finder, and EchoNyla learned from it.
        case learned
    }

    public var id: UUID
    public var date: Date
    public var kind: Kind
    public var fileName: String
    public var detail: String
    public var destinationID: String?
    public var destinationName: String?
    public var receipt: FileMoveReceipt?
    /// Where the file is now (for suggestions: where it was found).
    public var filePath: String
    public var proposedName: String?
    public var summary: String?
    public var isUndone: Bool
    /// The batch this change belongs to (a Clean Up, a folder check, new files sorted together), for Undo All.
    /// Nil for single changes and for everything saved before 3.1.
    public var runID: UUID?
    /// What the batch was, like "Checked Bills"; set on the batch's entries.
    public var runTitle: String?
    /// Which model gave the answer behind this change, and what left the Mac. Nil for your own
    /// changes and for everything saved before Claude could answer.
    public var provenance: AnswerProvenance?
    /// A folder this change made (Clean Up's new folder for a group). Undoing the change removes it
    /// once nothing is left in it. Nil for most changes and for everything saved before 3.7.1.
    public var createdFolder: URL?

    public init(id: UUID = UUID(), date: Date = Date(), kind: Kind, fileName: String, detail: String, destinationID: String? = nil,
                destinationName: String? = nil, receipt: FileMoveReceipt? = nil, filePath: String, proposedName: String? = nil,
                summary: String? = nil, isUndone: Bool = false, runID: UUID? = nil, runTitle: String? = nil,
                provenance: AnswerProvenance? = nil, createdFolder: URL? = nil) {
        self.id = id
        self.date = date
        self.kind = kind
        self.fileName = fileName
        self.detail = detail
        self.destinationID = destinationID
        self.destinationName = destinationName
        self.receipt = receipt
        self.filePath = filePath
        self.proposedName = proposedName
        self.summary = summary
        self.isUndone = isUndone
        self.runID = runID
        self.runTitle = runTitle
        self.provenance = provenance
        self.createdFolder = createdFolder
    }

    /// The list after a file that was moved (and not put back) got another name where it is now
    /// (`old` to `new`): each such move's Undo then brings the file back from its new name, and
    /// can't take a different file that gets the old name later. Renames are left as they are.
    /// Nil when no entry is about that file.
    public static func followingName(_ list: [ActivityEntry], from old: URL, to new: URL) -> [ActivityEntry]? {
        let oldPath = old.standardizedFileURL.path
        var result = list
        var changed = false
        for index in result.indices where result[index].kind != .renamed && !result[index].isUndone {
            guard let move = result[index].receipt, move.movedURL.standardizedFileURL.path == oldPath else { continue }
            result[index].receipt = FileMoveReceipt(originalURL: move.originalURL, movedURL: new)
            result[index].filePath = new.path
            changed = true
        }
        return changed ? result : nil
    }

    /// The list once a change put a file at `path`, which was free just before: an older change
    /// that left its file there (since moved on, renamed or put in the Trash elsewhere) can no
    /// longer be undone, and its Undo would take this other file. Those changes lose their Undo.
    /// An entry keeps its Undo when a newer change in the list (not undone) moved its file on from
    /// there: undoing newest first brings the file back to that place before this one goes.
    /// Nil when no entry points there.
    public static func forgettingUndo(_ list: [ActivityEntry], at path: URL) -> [ActivityEntry]? {
        let target = path.standardizedFileURL.path
        var result = list
        var changed = false
        for index in result.indices where !result[index].isUndone {
            guard let receipt = result[index].receipt, receipt.movedURL.standardizedFileURL.path == target else { continue }
            let movedOn = list[..<index].contains {
                !$0.isUndone && $0.receipt?.originalURL.standardizedFileURL.path == target
            }
            if movedOn { continue }
            result[index].receipt = nil
            changed = true
        }
        return changed ? result : nil
    }

    /// A newer change (not undone) that must be undone before `entryID` can be: one that moved the
    /// file on from where this change left it, or one that put another file there. The rename that
    /// followed a move (the move's Undo already takes the file from its new name) doesn't count.
    /// Nil when nothing stands in the way.
    public static func undoBlocker(_ list: [ActivityEntry], for entryID: UUID) -> ActivityEntry? {
        guard let index = list.firstIndex(where: { $0.id == entryID }), let receipt = list[index].receipt else { return nil }
        let entry = list[index]
        let place = receipt.movedURL.standardizedFileURL.path
        for newerIndex in list[..<index].indices.reversed() {
            let newer = list[newerIndex]
            guard !newer.isUndone, newer.kind != .suggested, let other = newer.receipt else { continue }
            if other.originalURL.standardizedFileURL.path == place { return newer }
            guard other.movedURL.standardizedFileURL.path == place else { continue }
            // The rename that followed this move: no change in between moved a file away from here.
            let followed = entry.kind != .renamed && newer.kind == .renamed
                && !list[(newerIndex + 1)..<index].contains { $0.receipt?.originalURL.standardizedFileURL.path == place }
            if !followed { return newer }
        }
        return nil
    }

    /// The renames that go back with these undone moves: renames made after a move, where the move
    /// left the file (the move followed them, so its Undo already took the file from the newest
    /// name). Only renames newer than their move count: an older rename that once left another
    /// file at the same place (and still waits for its own Undo) is not one of them.
    public static func renamesFollowing(_ list: [ActivityEntry], undone receipts: [FileMoveReceipt]) -> Set<UUID> {
        var ids = Set<UUID>()
        for (moveIndex, move) in list.enumerated() {
            guard move.kind != .renamed, move.kind != .suggested, let receipt = move.receipt, receipts.contains(receipt) else { continue }
            var place = receipt.movedURL.standardizedFileURL.path
            var lower = 0
            // Moved, renamed, renamed again: each rename leads to the one before it.
            while let found = list[lower..<moveIndex].firstIndex(where: {
                $0.kind == .renamed && !$0.isUndone && $0.receipt?.movedURL.standardizedFileURL.path == place
            }) {
                // A change in between that took a file away from there: that rename is of another file.
                guard !list[(found + 1)..<moveIndex].contains(where: { $0.receipt?.originalURL.standardizedFileURL.path == place }),
                      let rename = list[found].receipt else { break }
                ids.insert(list[found].id)
                place = rename.originalURL.standardizedFileURL.path
                lower = found + 1
            }
        }
        return ids
    }

    /// True when an Undo still to come (a change not undone) puts a file back inside `folder`: a
    /// folder EchoNyla made stays, even empty, until then (a watched folder moved a file on from it).
    public static func undoNeeds(_ list: [ActivityEntry], folder: URL) -> Bool {
        let path = folder.standardizedFileURL.path
        return list.contains { entry in
            guard !entry.isUndone, entry.kind != .suggested, let receipt = entry.receipt else { return false }
            let parent = receipt.originalURL.deletingLastPathComponent().standardizedFileURL.path
            return parent == path || parent.hasPrefix(path + "/")
        }
    }

    /// The saved Activity list, read entry by entry: one entry this version can't read (saved by a
    /// newer version, or damaged) doesn't lose the rest. `complete` is false when one was left out.
    /// Nil when the data isn't a list at all.
    public static func decodeList(from data: Data) -> (entries: [ActivityEntry], complete: Bool)? {
        struct Lenient: Decodable {
            let entry: ActivityEntry?
            init(from decoder: Decoder) throws { entry = try? ActivityEntry(from: decoder) }
        }
        guard let list = try? JSONDecoder().decode([Lenient].self, from: data) else { return nil }
        let entries = list.compactMap(\.entry)
        return (entries, entries.count == list.count)
    }

    /// Newest first, about `limit` entries; a new suggestion replaces an older one for the same file.
    /// A batch is never cut in two: while any of its changes is among the newest `limit`, all of them
    /// stay, however many, so Undo All puts back the whole batch. A batch goes only once all of it is older.
    public static func adding(_ entry: ActivityEntry, to list: [ActivityEntry], limit: Int = 200) -> [ActivityEntry] {
        var result = list.filter { !(entry.kind == .suggested && $0.kind == .suggested && $0.filePath == entry.filePath) }
        result.insert(entry, at: 0)
        guard result.count > limit else { return result }
        let newest = result.prefix(limit)
        let keptRuns = Set(newest.compactMap(\.runID))
        return Array(newest) + result.dropFirst(limit).filter { $0.runID.map(keptRuns.contains) ?? false }
    }
}

/// How often watched folders are looked at. macOS says when a file arrives or leaves, so the
/// folders are only checked often while a new file is still being written (it must stop changing
/// for 20 seconds); otherwise a check a minute is only a backstop.
public enum WatchPace {
    public static let settling: TimeInterval = 4
    public static let quiet: TimeInterval = 60

    public static func nextCheck(isSettling: Bool) -> TimeInterval {
        isSettling ? settling : quiet
    }
}
