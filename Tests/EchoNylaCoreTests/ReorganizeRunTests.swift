import XCTest
@testable import EchoNylaCore

/// Deep Reorganize from start to finish, in a temporary folder: which files a run takes, and Undo All.
final class ReorganizeRunTests: XCTestCase {
    private var root: URL!
    private let fileManager = FileManager.default
    private let mover = FileMoveService()

    override func setUpWithError() throws {
        root = fileManager.temporaryDirectory.appendingPathComponent("ReorganizeRunTests-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fileManager.removeItem(at: root)
    }

    @discardableResult
    private func file(_ relative: String, _ text: String = "x") throws -> URL {
        let url = root.appendingPathComponent(relative)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func folder(_ relative: String) throws -> URL {
        let url = root.appendingPathComponent(relative, isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func exists(_ url: URL) -> Bool { fileManager.fileExists(atPath: url.path) }

    private func text(_ url: URL) throws -> String { String(decoding: try Data(contentsOf: url), as: UTF8.self) }

    private var never: NeverTouch { NeverTouch(settings: NeverTouchSettings(), home: root.path) }

    // MARK: Which files a run takes

    func testFilesAlreadyLookedAtDontUseUpTheLimit() throws {
        let source = try folder("Downloads")
        var reviewed = ReviewedFiles()
        for number in 0..<6 {
            let url = try file("Downloads/a\(number).pdf")
            reviewed.insert(try XCTUnwrap(ReviewedFiles.key(of: url)))
        }
        for number in 0..<6 { try file("Downloads/b\(number).pdf") }
        // Before 3.7.1 the limit was reached by files already looked at, so the next files were never
        // reached however many runs: a folder with more than 3,000 files got stuck.
        let found = ReorganizeScope.files(in: [source], protector: never, targets: [], reviewed: reviewed, limit: 4)
        XCTAssertEqual(found.files.count, 4)
        XCTAssertTrue(found.files.allSatisfy { $0.lastPathComponent.hasPrefix("b") })
        XCTAssertEqual(found.protected, 0)
        let all = ReorganizeScope.files(in: [source], protector: never, targets: [], reviewed: reviewed)
        XCTAssertEqual(all.files.count, 6)
        XCTAssertEqual(all.reviewed, 6)
        // Edited since it was looked at: it's looked at again.
        try Data("changed".utf8).write(to: root.appendingPathComponent("Downloads/a0.pdf"))
        XCTAssertEqual(ReorganizeScope.files(in: [source], protector: never, targets: [], reviewed: reviewed).files.count, 7)
    }

    func testRunLeavesOutProtectedFoldersSortIntoFoldersAndHiddenFiles() throws {
        let source = try folder("Desktop")
        try file("Desktop/loose.pdf")
        try file("Desktop/.hidden")
        try file("Desktop/Code/.git/HEAD")
        try file("Desktop/Code/main.swift")
        try file("Desktop/Kept/inside.pdf")
        let target = try folder("Desktop/Invoices")
        try file("Desktop/Invoices/sorted.pdf")
        try file("Desktop/Deep/er/note.txt")
        let protector = NeverTouch(settings: NeverTouchSettings(folders: [root.appendingPathComponent("Desktop/Kept").path]), home: root.path)
        let found = ReorganizeScope.files(in: [source], protector: protector, targets: [target.standardizedFileURL.path])
        XCTAssertEqual(Set(found.files.map(\.lastPathComponent)), ["loose.pdf", "note.txt"])
        XCTAssertEqual(found.protected, 2)
    }

    func testTenThousandFilesAreListedQuicklyAndCapped() throws {
        let source = try folder("Big")
        for group in 0..<10 {
            let sub = try folder("Big/\(group)")
            for number in 0..<1_000 { try Data().write(to: sub.appendingPathComponent("f\(number).txt")) }
        }
        let started = Date()
        let found = ReorganizeScope.files(in: [source], protector: never, targets: [])
        XCTAssertEqual(found.files.count, ReorganizeScope.fileLimit)
        XCTAssertLessThan(Date().timeIntervalSince(started), 20)
        // The saved run of a full run stays small enough to write every 20 changes.
        let receipts = found.files.map { FileMoveReceipt(originalURL: $0, movedURL: root.appendingPathComponent("Docs/\($0.lastPathComponent)")) }
        XCTAssertLessThan(try JSONEncoder().encode(receipts).count, 3_000_000)
    }

    // MARK: Undo All

    func testUndoAllPutsBackMovesRenamesAndCopiesInTheTrash() throws {
        let docs = try folder("Docs")
        let trash = try folder("Trash")
        let scan = try file("Downloads/scan.pdf", "lease")
        let copy = try file("Downloads/scan copy.pdf", "lease")
        let photo = try file("Downloads/IMG_1.jpg", "beach")
        var changes: [FileMoveReceipt] = []
        let moved = try mover.move(scan, to: docs)
        changes.append(moved)
        changes.append(try mover.rename(moved.movedURL, to: "Lease.pdf"))
        changes.append(try mover.rename(photo, to: "Beach.jpg"))
        changes.append(try mover.move(copy, to: trash))
        let result = mover.undoRun(changes)
        XCTAssertEqual(result.undone.count, 4)
        XCTAssertEqual(result.left, [])
        XCTAssertEqual(try text(scan), "lease")
        XCTAssertEqual(try text(copy), "lease")
        XCTAssertEqual(try text(photo), "beach")
        XCTAssertEqual(try fileManager.contentsOfDirectory(atPath: docs.path), [])
    }

    func testAChangeThatCantGoBackYetIsKeptToTryAgain() throws {
        let docs = try folder("Docs")
        let photos = try folder("Photos")
        let scan = try file("Downloads/scan.pdf", "lease")
        let other = try file("Downloads/notes.txt", "notes")
        let moved = try mover.move(scan, to: docs)
        let renamed = try mover.rename(moved.movedURL, to: "Lease.pdf")
        let notes = try mover.move(other, to: docs)
        // The watcher moved the renamed file on since.
        let onward = try mover.move(renamed.movedURL, to: photos)
        let first = mover.undoRun([moved, renamed, notes])
        XCTAssertEqual(first.undone, [notes])
        XCTAssertEqual(first.left, [moved, renamed])
        XCTAssertTrue(exists(other))
        // That move undone in Activity: Undo All again puts back the rest.
        try mover.undo(onward)
        let second = mover.undoRun(first.left)
        XCTAssertEqual(second.undone, [moved, renamed])
        XCTAssertEqual(second.left, [])
        XCTAssertEqual(try text(scan), "lease")
    }

    func testAnotherFileWhereTheRunLeftOneIsNeverTaken() throws {
        let docs = try folder("Docs")
        let scan = try file("Downloads/scan.pdf", "lease")
        let moved = try mover.move(scan, to: docs)
        let renamed = try mover.rename(moved.movedURL, to: "Lease.pdf")
        // Something else is now called scan.pdf in Docs, so the name can't be put back.
        let stranger = try file("Docs/scan.pdf", "someone else's")
        let result = mover.undoRun([moved, renamed])
        XCTAssertEqual(result.undone, [])
        XCTAssertEqual(result.left, [moved, renamed])
        XCTAssertEqual(try text(stranger), "someone else's")
        XCTAssertFalse(exists(scan), "the older move would have taken the other file back to Downloads")
        // Moved out of the way: both go back.
        try fileManager.removeItem(at: stranger)
        XCTAssertEqual(mover.undoRun(result.left).left, [])
        XCTAssertEqual(try text(scan), "lease")
    }

    func testAFileMovedBackByHandCountsAsPutBack() throws {
        let docs = try folder("Docs")
        let scan = try file("Downloads/scan.pdf", "lease")
        let photo = try file("Downloads/IMG_1.jpg", "beach")
        let moved = try mover.move(scan, to: docs)
        let renamed = try mover.rename(moved.movedURL, to: "Lease.pdf")
        let photoRename = try mover.rename(photo, to: "Beach.jpg")
        // Dragged back to Downloads in Finder, with its first name.
        try fileManager.moveItem(at: renamed.movedURL, to: scan)
        let result = mover.undoRun([moved, renamed, photoRename])
        XCTAssertEqual(result.undone, [photoRename])
        XCTAssertEqual(Set(result.putBack.map(\.movedURL)), [moved.movedURL, renamed.movedURL])
        XCTAssertEqual(result.left, [])
        XCTAssertEqual(try text(scan), "lease")
        XCTAssertEqual(try text(photo), "beach")
    }

    func testAFileDeletedSinceIsLeftAndStopsNothingElse() throws {
        let docs = try folder("Docs")
        let gone = try file("Downloads/old.pdf")
        let kept = try file("Downloads/keep.pdf", "keep")
        let goneMove = try mover.move(gone, to: docs)
        let keptMove = try mover.move(kept, to: docs)
        try fileManager.removeItem(at: goneMove.movedURL)
        let result = mover.undoRun([goneMove, keptMove])
        XCTAssertEqual(result.undone, [keptMove])
        XCTAssertEqual(result.left, [goneMove])
        XCTAssertEqual(try text(kept), "keep")
    }
}
