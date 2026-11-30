import Foundation
import XCTest
@testable import EchoNylaCore

final class FileMoveTests: XCTestCase {
    private func makeSandbox() throws -> (root: URL, source: URL, destination: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("EchoNylaTests-\(UUID().uuidString)", isDirectory: true)
        let source = root.appendingPathComponent("Source", isDirectory: true)
        let destination = root.appendingPathComponent("Destination", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return (root, source, destination)
    }

    func testMoveThenUndoRestoresOriginalFile() throws {
        let box = try makeSandbox()
        let original = box.source.appendingPathComponent("report.pdf")
        try Data("private test content".utf8).write(to: original)
        let mover = FileMoveService()

        let receipt = try mover.move(original, to: box.destination)
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        XCTAssertEqual(try Data(contentsOf: receipt.movedURL), Data("private test content".utf8))

        try mover.undo(receipt)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: receipt.movedURL.path))
    }

    func testMoveUsesUniqueNameInsteadOfOverwriting() throws {
        let box = try makeSandbox()
        let original = box.source.appendingPathComponent("report.pdf")
        try Data("new".utf8).write(to: original)
        try Data("existing".utf8).write(to: box.destination.appendingPathComponent("report.pdf"))

        let receipt = try FileMoveService().move(original, to: box.destination)

        XCTAssertEqual(receipt.movedURL.lastPathComponent, "report 2.pdf")
        XCTAssertEqual(try String(contentsOf: box.destination.appendingPathComponent("report.pdf"), encoding: .utf8), "existing")
        XCTAssertEqual(try String(contentsOf: receipt.movedURL, encoding: .utf8), "new")
    }

    func testMoveRejectsDirectoriesAndUndoWillNotOverwriteOriginal() throws {
        let box = try makeSandbox()
        let folder = box.source.appendingPathComponent("Nested", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let mover = FileMoveService()
        XCTAssertThrowsError(try mover.move(folder, to: box.destination))

        let original = box.source.appendingPathComponent("notes.txt")
        try Data("source".utf8).write(to: original)
        let receipt = try mover.move(original, to: box.destination)
        try Data("replacement".utf8).write(to: original)
        XCTAssertThrowsError(try mover.undo(receipt))
        XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "replacement")
    }

    func testFilesAreaMovesRenamesAndCopiesFolders() throws {
        let box = try makeSandbox()
        let folder = box.source.appendingPathComponent("Trip", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("ticket".utf8).write(to: folder.appendingPathComponent("ticket.pdf"))
        let mover = FileMoveService()

        let moved = try mover.move(folder, to: box.destination, allowFolders: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.movedURL.appendingPathComponent("ticket.pdf").path))
        // A folder can't go inside itself.
        let inner = moved.movedURL.appendingPathComponent("Inner", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        XCTAssertThrowsError(try mover.move(moved.movedURL, to: inner, allowFolders: true)) { error in
            XCTAssertEqual(error as? FileMoveError, .destinationInsideSource)
        }
        let renamed = try mover.rename(moved.movedURL, to: "Trip 2026", allowFolders: true)
        XCTAssertEqual(renamed.movedURL.lastPathComponent, "Trip 2026")
        XCTAssertThrowsError(try mover.rename(renamed.movedURL, to: "Other"), "Folders only with allowFolders")

        let copy = try mover.copy(renamed.movedURL, to: box.source)
        XCTAssertEqual(copy.lastPathComponent, "Trip 2026")
        let second = try mover.copy(renamed.movedURL, to: box.source)
        XCTAssertEqual(second.lastPathComponent, "Trip 2026 2")
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.movedURL.path), "Copying leaves the original")
        XCTAssertThrowsError(try mover.copy(renamed.movedURL, to: renamed.movedURL.appendingPathComponent("Inner")))

        try mover.undo(renamed)
        try mover.undo(moved)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("ticket.pdf").path))
    }

    func testUndoBatchRestoresFilesAndRemovesCreatedFolderWhenEmpty() throws {
        let box = try makeSandbox()
        let cleanup = box.source
        let newFolder = cleanup.appendingPathComponent("Acme", isDirectory: true)
        try FileManager.default.createDirectory(at: newFolder, withIntermediateDirectories: false)
        let first = cleanup.appendingPathComponent("Acme invoice.pdf")
        let second = cleanup.appendingPathComponent("Acme contract.docx")
        try Data("invoice".utf8).write(to: first)
        try Data("contract".utf8).write(to: second)

        let mover = FileMoveService()
        let receipts = [try mover.move(first, to: newFolder), try mover.move(second, to: newFolder)]
        let batch = MoveBatchReceipt(moves: receipts, createdFolders: [newFolder])
        try mover.undo(batch)

        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: newFolder.path))
    }

    func testUndoBatchKeepsCreatedFolderIfItIsNotEmpty() throws {
        let box = try makeSandbox()
        let newFolder = box.source.appendingPathComponent("Acme", isDirectory: true)
        try FileManager.default.createDirectory(at: newFolder, withIntermediateDirectories: false)
        let original = box.source.appendingPathComponent("Acme invoice.pdf")
        try Data("invoice".utf8).write(to: original)
        let mover = FileMoveService()
        let receipt = try mover.move(original, to: newFolder)
        try Data("not ours".utf8).write(to: newFolder.appendingPathComponent("keep.txt"))

        try mover.undo(MoveBatchReceipt(moves: [receipt], createdFolders: [newFolder]))

        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: newFolder.appendingPathComponent("keep.txt").path))
    }

    /// Moved, then renamed, then only the name put back: the move's Undo must look for the file under
    /// its old name. The receipt that still names the new name would take whatever file got it since.
    func testUndoOfAMoveAfterItsNameWasPutBack() throws {
        let box = try makeSandbox()
        let original = box.source.appendingPathComponent("scan.pdf")
        try Data("mine".utf8).write(to: original)
        let mover = FileMoveService()
        let move = try mover.move(original, to: box.destination)
        let rename = try mover.rename(move.movedURL, to: "Tax return.pdf")
        let moveAfterRename = FileMoveReceipt(originalURL: move.originalURL, movedURL: rename.movedURL)
        try mover.undo(rename)
        // Another file gets the new name.
        try Data("someone else's".utf8).write(to: rename.movedURL)

        // What the app keeps after the name is put back (AppModel.followNamePutBack).
        let followed = FileMoveReceipt(originalURL: moveAfterRename.originalURL, movedURL: rename.originalURL)
        try mover.undo(followed)
        XCTAssertEqual(try Data(contentsOf: original), Data("mine".utf8))
        XCTAssertEqual(try Data(contentsOf: rename.movedURL), Data("someone else's".utf8), "the other file stays")
    }

    /// A file moved by itself and later renamed where it landed (Check This Folder): the move's
    /// Undo, in Activity and in a whole Undo Last Move batch, brings it back from its new name.
    func testMoveFollowsALaterRenameInActivityAndInABatch() throws {
        let box = try makeSandbox()
        let first = box.source.appendingPathComponent("scan.pdf")
        let second = box.source.appendingPathComponent("notes.txt")
        try Data("mine".utf8).write(to: first)
        try Data("other".utf8).write(to: second)
        let mover = FileMoveService()
        let moveA = try mover.move(first, to: box.destination)
        let moveB = try mover.move(second, to: box.destination)
        let batch = MoveBatchReceipt(moves: [moveA, moveB])
        let entries = [
            ActivityEntry(kind: .autoMoved, fileName: "scan.pdf", detail: "", receipt: moveA, filePath: moveA.movedURL.path),
            ActivityEntry(kind: .autoMoved, fileName: "notes.txt", detail: "", receipt: moveB, filePath: moveB.movedURL.path),
        ]
        let rename = try mover.rename(moveA.movedURL, to: "Electric bill.pdf")

        let followed = try XCTUnwrap(ActivityEntry.followingName(entries, from: rename.originalURL, to: rename.movedURL))
        XCTAssertEqual(followed[0].receipt?.movedURL, rename.movedURL)
        XCTAssertEqual(followed[0].filePath, rename.movedURL.path)
        XCTAssertEqual(followed[1], entries[1], "another file's move is unchanged")
        XCTAssertNil(ActivityEntry.followingName(entries, from: box.root.appendingPathComponent("x"), to: rename.movedURL))

        let followedBatch = try XCTUnwrap(batch.followingName(from: rename.originalURL, to: rename.movedURL))
        // A new file gets the old name since; Undo Last Move must not take it.
        try Data("someone else's".utf8).write(to: moveA.movedURL)
        try mover.undo(followedBatch)
        XCTAssertEqual(try Data(contentsOf: first), Data("mine".utf8))
        XCTAssertEqual(try Data(contentsOf: second), Data("other".utf8))
        XCTAssertEqual(try Data(contentsOf: moveA.movedURL), Data("someone else's".utf8), "the other file stays")
    }

    /// Putting a name back leaves the rename itself alone in a batch, and skips undone moves.
    func testFollowingANamePutBackLeavesTheRenameAndUndoneMoves() throws {
        let box = try makeSandbox()
        let moved = box.destination.appendingPathComponent("scan.pdf")
        let renamed = box.destination.appendingPathComponent("Bill.pdf")
        let rename = FileMoveReceipt(originalURL: moved, movedURL: renamed)
        let batch = MoveBatchReceipt(moves: [rename])
        XCTAssertNil(batch.followingName(from: renamed, to: moved, except: rename))

        let move = FileMoveReceipt(originalURL: box.source.appendingPathComponent("scan.pdf"), movedURL: renamed)
        let entries = [
            ActivityEntry(kind: .renamed, fileName: "scan.pdf", detail: "", receipt: rename, filePath: renamed.path),
            ActivityEntry(kind: .moved, fileName: "scan.pdf", detail: "", receipt: move, filePath: renamed.path, isUndone: true),
        ]
        XCTAssertNil(ActivityEntry.followingName(entries, from: renamed, to: moved))
    }

    /// A file that left the place an older change put it, and another file landing there since:
    /// the older change loses its Undo, so it can't take the new file. Undone changes stay as they are.
    func testANewFileAtAnOldPlaceTakesAwayTheStaleUndo() throws {
        let box = try makeSandbox()
        let place = box.destination.appendingPathComponent("invoice.pdf")
        let old = FileMoveReceipt(originalURL: box.source.appendingPathComponent("invoice.pdf"), movedURL: place)
        let undone = FileMoveReceipt(originalURL: box.root.appendingPathComponent("invoice.pdf"), movedURL: place)
        let other = FileMoveReceipt(originalURL: box.source.appendingPathComponent("b.pdf"), movedURL: box.destination.appendingPathComponent("b.pdf"))
        let entries = [
            ActivityEntry(kind: .autoMoved, fileName: "invoice.pdf", detail: "", receipt: old, filePath: place.path),
            ActivityEntry(kind: .moved, fileName: "invoice.pdf", detail: "", receipt: undone, filePath: place.path, isUndone: true),
            ActivityEntry(kind: .moved, fileName: "b.pdf", detail: "", receipt: other, filePath: other.movedURL.path),
        ]
        let updated = try XCTUnwrap(ActivityEntry.forgettingUndo(entries, at: place))
        XCTAssertNil(updated[0].receipt)
        XCTAssertEqual(updated[1], entries[1])
        XCTAssertEqual(updated[2], entries[2])
        XCTAssertNil(ActivityEntry.forgettingUndo(entries, at: box.destination.appendingPathComponent("c.pdf")))
    }

    /// A/p to B/p, then B/p to C/p, then another file renamed to B/p: the first move keeps its Undo
    /// (undoing newest first brings p back to B/p before it goes), and Undo waits for the newer changes.
    func testAChangeWhoseFileMovedOnKeepsItsUndoAndWaits() throws {
        let box = try makeSandbox()
        let a = box.root.appendingPathComponent("A/p.pdf"), b = box.source.appendingPathComponent("p.pdf")
        let c = box.destination.appendingPathComponent("p.pdf"), q = box.source.appendingPathComponent("q.pdf")
        let m1 = ActivityEntry(kind: .moved, fileName: "p.pdf", detail: "", receipt: FileMoveReceipt(originalURL: a, movedURL: b), filePath: b.path)
        let m2 = ActivityEntry(kind: .moved, fileName: "p.pdf", detail: "", receipt: FileMoveReceipt(originalURL: b, movedURL: c), filePath: c.path)
        let rename = ActivityEntry(kind: .renamed, fileName: "q.pdf", detail: "", receipt: FileMoveReceipt(originalURL: q, movedURL: b), filePath: b.path)

        // The rename is about to be added: M1 keeps its Undo.
        XCTAssertNil(ActivityEntry.forgettingUndo([m2, m1], at: b))
        // With M2 undone, nothing brings p back to B/p: M1 loses it.
        var undoneM2 = m2
        undoneM2.isUndone = true
        XCTAssertNil(try XCTUnwrap(ActivityEntry.forgettingUndo([undoneM2, m1], at: b))[1].receipt)

        var list = [rename, m2, m1]
        XCTAssertNotNil(ActivityEntry.undoBlocker(list, for: m1.id))
        XCTAssertNil(ActivityEntry.undoBlocker(list, for: m2.id), "nothing newer took C/p")
        list[0].isUndone = true
        XCTAssertEqual(ActivityEntry.undoBlocker(list, for: m1.id)?.id, m2.id)
        list[1].isUndone = true
        XCTAssertNil(ActivityEntry.undoBlocker(list, for: m1.id), "free once the newer changes are undone")

        // The rename stands, M2 undone: the rename's file is at B/p now, so M1 still waits.
        list[0].isUndone = false
        XCTAssertEqual(ActivityEntry.undoBlocker(list, for: m1.id)?.id, rename.id)
    }

    /// A move followed by a rename of the same file: the move's Undo already takes the renamed file,
    /// so the rename doesn't block it. A rename isn't exempt from a newer move of its file.
    func testAFollowedMoveIsNotBlockedByItsOwnRename() {
        let original = URL(fileURLWithPath: "/tmp/EchoNylaTests/Source/scan.pdf")
        let moved = URL(fileURLWithPath: "/tmp/EchoNylaTests/Bills/scan.pdf")
        let renamed = URL(fileURLWithPath: "/tmp/EchoNylaTests/Bills/Bill.pdf")
        // After the rename, followingName points the move at the new name.
        let move = ActivityEntry(kind: .moved, fileName: "scan.pdf", detail: "", receipt: FileMoveReceipt(originalURL: original, movedURL: renamed),
                                 filePath: renamed.path)
        let rename = ActivityEntry(kind: .renamed, fileName: "scan.pdf", detail: "", receipt: FileMoveReceipt(originalURL: moved, movedURL: renamed),
                                   filePath: renamed.path)
        XCTAssertNil(ActivityEntry.undoBlocker([rename, move], for: move.id))
        XCTAssertNil(ActivityEntry.undoBlocker([rename, move], for: rename.id))

        let later = ActivityEntry(kind: .moved, fileName: "Bill.pdf", detail: "",
                                  receipt: FileMoveReceipt(originalURL: renamed, movedURL: URL(fileURLWithPath: "/tmp/EchoNylaTests/Old/Bill.pdf")),
                                  filePath: "/tmp/EchoNylaTests/Old/Bill.pdf")
        XCTAssertEqual(ActivityEntry.undoBlocker([later, rename, move], for: rename.id)?.id, later.id)
        XCTAssertEqual(ActivityEntry.undoBlocker([later, rename, move], for: move.id)?.id, later.id)
    }

    /// The folder a change made is saved with it, and Activity saved before it existed still loads.
    func testCreatedFolderIsSavedAndOldActivityStillLoads() throws {
        let folder = URL(fileURLWithPath: "/tmp/EchoNylaTests/Trip", isDirectory: true)
        let entry = ActivityEntry(kind: .moved, fileName: "a.jpg", detail: "Moved by Clean Up", filePath: "/tmp/EchoNylaTests/Trip/a.jpg",
                                  createdFolder: folder)
        let decoded = try JSONDecoder().decode(ActivityEntry.self, from: JSONEncoder().encode(entry))
        XCTAssertEqual(decoded.createdFolder, folder)

        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)) as? [String: Any])
        old["createdFolder"] = nil
        let loaded = try JSONDecoder().decode(ActivityEntry.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(loaded.createdFolder)
        XCTAssertEqual(loaded.fileName, "a.jpg")
    }

    /// A move undone on its own leaves Undo Last Move, so a file that gets its place later stays put.
    func testABatchWithoutAnUndoneMoveLeavesTheNewFileAtItsPlace() throws {
        let box = try makeSandbox()
        let first = box.source.appendingPathComponent("a.pdf")
        let second = box.source.appendingPathComponent("b.pdf")
        try Data("a".utf8).write(to: first)
        try Data("b".utf8).write(to: second)
        let mover = FileMoveService()
        let moveA = try mover.move(first, to: box.destination)
        let moveB = try mover.move(second, to: box.destination)
        let batch = MoveBatchReceipt(moves: [moveA, moveB])
        try mover.undo(moveA)
        // Another a.pdf arrives where the first one was.
        try Data("new".utf8).write(to: moveA.movedURL)
        let rest = try XCTUnwrap(batch.removing([moveA]))
        XCTAssertEqual(rest.moves, [moveB])
        try mover.undo(rest)
        XCTAssertEqual(try Data(contentsOf: moveA.movedURL), Data("new".utf8), "the new file stays")
        XCTAssertEqual(try Data(contentsOf: second), Data("b".utf8))
        XCTAssertNil(MoveBatchReceipt(moves: [moveA]).removing([moveA]))
    }

    func testPartialDownloadsAreRecognised() {
        for name in ["report.pdf.crdownload", "movie.mp4.part", "Song.m4a.download", "a.OPDOWNLOAD", "x.partial"] {
            XCTAssertTrue(AutoMovePolicy.isPartialDownload(fileName: name), name)
        }
        for name in ["report.pdf", "Setup.dmg", "part", "download.pdf"] {
            XCTAssertFalse(AutoMovePolicy.isPartialDownload(fileName: name), name)
        }
    }

    func testActivityNeverCutsABatchInTwo() {
        let run = UUID()
        var list: [ActivityEntry] = []
        // A 250-file batch, then 10 single changes: the whole batch stays for Undo All.
        for number in 0..<250 {
            list = ActivityEntry.adding(ActivityEntry(kind: .autoMoved, fileName: "\(number).pdf", detail: "", filePath: "/x/\(number).pdf",
                                                      runID: run, runTitle: "Sorted"), to: list)
        }
        for number in 0..<10 {
            list = ActivityEntry.adding(ActivityEntry(kind: .moved, fileName: "s\(number).pdf", detail: "", filePath: "/y/s\(number).pdf"), to: list)
        }
        XCTAssertEqual(list.filter { $0.runID == run }.count, 250)
        XCTAssertEqual(list.count, 260)
        // Once all of it is older than the newest 200, the batch goes as a whole, never partly.
        for number in 0..<200 {
            list = ActivityEntry.adding(ActivityEntry(kind: .moved, fileName: "n\(number).pdf", detail: "", filePath: "/z/n\(number).pdf"), to: list)
        }
        XCTAssertEqual(list.filter { $0.runID == run }.count, 0)
        XCTAssertEqual(list.count, 200)
    }

    func testUndoingABatchKeepsGoingPastAFileThatCantGoBack() throws {
        let box = try makeSandbox()
        let mover = FileMoveService()
        let made = box.destination.appendingPathComponent("New folder", isDirectory: true)
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        var moves: [FileMoveReceipt] = []
        for name in ["a.pdf", "b.pdf", "c.pdf"] {
            let file = box.source.appendingPathComponent(name)
            try Data(name.utf8).write(to: file)
            moves.append(try mover.move(file, to: made))
        }
        // b.pdf was moved on since; Finder left its .DS_Store in the folder.
        try FileManager.default.moveItem(at: moves[1].movedURL, to: box.root.appendingPathComponent("b.pdf"))
        try Data().write(to: made.appendingPathComponent(".DS_Store"))

        let result = mover.undoAll(MoveBatchReceipt(moves: moves, createdFolders: [made]))

        XCTAssertEqual(result.undone, [moves[2], moves[0]])
        XCTAssertEqual(result.failed, [moves[1]])
        XCTAssertTrue(FileManager.default.fileExists(atPath: box.source.appendingPathComponent("a.pdf").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: box.source.appendingPathComponent("c.pdf").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: made.path), "a folder with only .DS_Store left goes")
    }

    func testBrokenSymlinkAtTheDestinationTakesTheNextNumber() throws {
        let box = try makeSandbox()
        let file = box.source.appendingPathComponent("Report.pdf")
        try Data("real".utf8).write(to: file)
        let link = box.destination.appendingPathComponent("Report.pdf")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/nonexistent/EchoNylaTest")

        let receipt = try FileMoveService().move(file, to: box.destination)
        XCTAssertEqual(receipt.movedURL.lastPathComponent, "Report 2.pdf")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), "/nonexistent/EchoNylaTest", "the link is left as it was")
        XCTAssertEqual(try Data(contentsOf: receipt.movedURL), Data("real".utf8))
    }

    func testLongNameStillGetsANumberWithin255Bytes() throws {
        let box = try makeSandbox()
        // 251 bytes of "é" (decomposed, 3 bytes each) and "ab", then ".pdf": 255 in all.
        let stem = String(repeating: "e\u{301}", count: 83) + "ab"
        let name = stem + ".pdf"
        XCTAssertEqual(name.utf8.count, 255)
        try Data("old".utf8).write(to: box.destination.appendingPathComponent(name))
        let file = box.source.appendingPathComponent(name)
        try Data("new".utf8).write(to: file)

        let receipt = try FileMoveService().move(file, to: box.destination)
        XCTAssertLessThanOrEqual(receipt.movedURL.lastPathComponent.decomposedStringWithCanonicalMapping.utf8.count, 255)
        XCTAssertTrue(receipt.movedURL.lastPathComponent.hasSuffix(" 2.pdf"))
        XCTAssertEqual(try Data(contentsOf: receipt.movedURL), Data("new".utf8))
        XCTAssertEqual(try Data(contentsOf: box.destination.appendingPathComponent(name)), Data("old".utf8), "nothing is replaced")
        XCTAssertEqual(FileMoveService.fitting("Report", before: " 2.pdf"), "Report")
    }

    func testRenameToANameTakenInOtherUnicodeFormNeverReplacesIt() throws {
        let box = try makeSandbox()
        let other = box.source.appendingPathComponent("Caf\u{e9}.pdf")
        try Data("keep".utf8).write(to: other)
        let file = box.source.appendingPathComponent("scan.pdf")
        try Data("scan".utf8).write(to: file)

        let receipt = try FileMoveService().rename(file, to: "Cafe\u{301}.pdf")
        XCTAssertEqual(receipt.movedURL.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping, "Caf\u{e9} 2")
        XCTAssertEqual(try Data(contentsOf: other), Data("keep".utf8))
    }

    func testMoveIntoTheSameFolderSpelledThroughPrivateVarIsRefused() throws {
        let box = try makeSandbox()
        let file = box.source.appendingPathComponent("a.pdf")
        try Data("a".utf8).write(to: file)
        let path = box.source.path
        let other = path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : "/private" + path
        guard FileManager.default.fileExists(atPath: other) else { throw XCTSkip("no /private spelling for the temporary folder") }

        XCTAssertThrowsError(try FileMoveService().move(file, to: URL(fileURLWithPath: other, isDirectory: true)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testEmptyFolderRemovalKeepsAFileThatArrived() throws {
        let box = try makeSandbox()
        let made = box.destination.appendingPathComponent("Made", isDirectory: true)
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        try Data().write(to: made.appendingPathComponent(".DS_Store"))
        FileMoveService().removeFolderIfEmpty(made)
        XCTAssertFalse(FileManager.default.fileExists(atPath: made.path))

        // A folder with a file in it is never removed.
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: made.appendingPathComponent("new.pdf"))
        FileMoveService().removeFolderIfEmpty(made)
        XCTAssertTrue(FileManager.default.fileExists(atPath: made.appendingPathComponent("new.pdf").path))
    }

    func testFirefoxStandInWaitsUntilTheDownloadIsDone() {
        let start = Date()
        var state = FolderWatchState()
        state.baseline([], now: start)
        let standIn = FileSnapshot(path: "/D/Report.pdf", size: 0, modified: start)
        let part = FileSnapshot(path: "/D/Report.pdf.part", size: 500, modified: start)
        XCTAssertEqual(state.update([standIn, part], now: start), [])
        XCTAssertFalse(state.update([standIn, part], now: start.addingTimeInterval(60)).contains(standIn.path), "not sorted while .part is beside it")
        // Done: the real file replaces the stand-in, and is sorted once it settles.
        let done = FileSnapshot(path: "/D/Report.pdf", size: 900, modified: start.addingTimeInterval(61))
        XCTAssertEqual(state.update([done], now: start.addingTimeInterval(61)), [])
        XCTAssertEqual(state.update([done], now: start.addingTimeInterval(90)), ["/D/Report.pdf"])
        XCTAssertTrue(AutoMovePolicy.isWaitingForDownload(fileName: "a.zip", siblingNames: ["a.zip.crdownload"]))
        XCTAssertFalse(AutoMovePolicy.isWaitingForDownload(fileName: "a.zip", siblingNames: ["a.zip", "b.zip.part"]))
    }
}
