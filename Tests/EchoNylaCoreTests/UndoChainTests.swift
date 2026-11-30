import Foundation
import XCTest
@testable import EchoNylaCore

/// Real sequences of moves and renames in a temporary folder, undone the way Activity does it:
/// newest first, waiting for newer changes, and marking renames that went back with their move.
final class UndoChainTests: XCTestCase {
    private let mover = FileMoveService()

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("EchoNylaUndo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func folder(_ name: String, in root: URL) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func file(_ name: String, in folder: URL, _ text: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    // A small copy of what AppModel does when a change is made and undone.

    private func add(_ entry: ActivityEntry, to list: inout [ActivityEntry]) {
        if let receipt = entry.receipt, let updated = ActivityEntry.forgettingUndo(list, at: receipt.movedURL) { list = updated }
        list = ActivityEntry.adding(entry, to: list)
    }

    private func rename(_ url: URL, to name: String, run: UUID?, in list: inout [ActivityEntry]) throws -> URL {
        let receipt = try mover.rename(url, to: name)
        add(ActivityEntry(kind: .renamed, fileName: url.lastPathComponent, detail: "", receipt: receipt, filePath: receipt.movedURL.path,
                          runID: run), to: &list)
        if let updated = ActivityEntry.followingName(list, from: url, to: receipt.movedURL) { list = updated }
        return receipt.movedURL
    }

    private func move(_ url: URL, into folder: URL, run: UUID?, createdFolder: URL? = nil, in list: inout [ActivityEntry]) throws -> URL {
        let receipt = try mover.move(url, to: folder)
        add(ActivityEntry(kind: .moved, fileName: url.lastPathComponent, detail: "", receipt: receipt, filePath: receipt.movedURL.path,
                          runID: run, createdFolder: createdFolder), to: &list)
        return receipt.movedURL
    }

    @discardableResult
    private func undo(_ id: UUID, in list: inout [ActivityEntry]) -> Bool {
        guard let entry = list.first(where: { $0.id == id }), !entry.isUndone, let receipt = entry.receipt,
              ActivityEntry.undoBlocker(list, for: id) == nil else { return false }
        let byHand = mover.looksPutBack(receipt, changedAt: entry.date)
        do {
            if !byHand { try mover.undo(receipt) }
        } catch {
            return false
        }
        let followed = ActivityEntry.renamesFollowing(list, undone: [receipt])
        for index in list.indices where list[index].receipt == receipt || followed.contains(list[index].id) { list[index].isUndone = true }
        if entry.kind == .renamed, let updated = ActivityEntry.followingName(list, from: receipt.movedURL, to: receipt.originalURL) {
            // followNamePutBack: the rename itself is left as it is.
            list = updated
        }
        if let made = entry.createdFolder, !ActivityEntry.undoNeeds(list, folder: made) { mover.removeFolderIfEmpty(made) }
        return true
    }

    /// Undo All: newest first, a rename whose move takes it along is left to the move and retried after.
    private func undoRun(_ run: UUID, in list: inout [ActivityEntry]) {
        let entries = list.filter { $0.runID == run && !$0.isUndone && $0.receipt != nil }
        let movedTo = Set(entries.filter { $0.kind != .renamed }.compactMap { $0.receipt?.movedURL.path })
        var skipped: [UUID] = []
        for entry in entries {
            if entry.kind == .renamed, let path = entry.receipt?.movedURL.path, movedTo.contains(path) {
                skipped.append(entry.id)
                continue
            }
            undo(entry.id, in: &list)
        }
        for id in skipped { undo(id, in: &list) }
    }

    // MARK: The sequences

    /// Clean Up renames IMG_1 to Trip and moves it on; a later Clean Up names another file Trip in the
    /// same folder. Undoing the second must not take the first rename's Undo with it.
    func testUndoingANewerRenameKeepsAnOlderRenameToTheSameName() throws {
        let root = try makeRoot()
        let downloads = try folder("Downloads", in: root), pictures = try folder("Pictures", in: root)
        let one = try file("IMG_1.jpg", in: downloads, "one"), two = try file("IMG_2.jpg", in: downloads, "two")
        var list: [ActivityEntry] = []

        let first = UUID(), second = UUID()
        let renamedOne = try rename(one, to: "Trip.jpg", run: first, in: &list)
        _ = try move(renamedOne, into: pictures, run: first, in: &list)
        let renamedTwo = try rename(two, to: "Trip.jpg", run: second, in: &list)
        XCTAssertEqual(renamedTwo.lastPathComponent, "Trip.jpg", "the name was free again")

        undoRun(second, in: &list)
        XCTAssertEqual(text(two), "two")
        let olderRename = try XCTUnwrap(list.first { $0.runID == first && $0.kind == .renamed })
        XCTAssertFalse(olderRename.isUndone, "the older rename still waits for its own Undo")

        undoRun(first, in: &list)
        XCTAssertEqual(text(one), "one", "Undo All of the first Clean Up puts the old name back too")
        XCTAssertFalse(FileManager.default.fileExists(atPath: downloads.appendingPathComponent("Trip.jpg").path))
        XCTAssertTrue(list.filter { $0.receipt != nil }.allSatisfy(\.isUndone))
    }

    /// A move then two renames where it landed: the move's Undo takes the file straight back, and
    /// both renames go with it (none is left behind with an Undo that can only fail).
    func testAMoveTakesEveryRenameAfterItAlong() throws {
        let root = try makeRoot()
        let source = try folder("Source", in: root), bills = try folder("Bills", in: root)
        let scan = try file("scan.pdf", in: source, "bill")
        var list: [ActivityEntry] = []
        let landed = try move(scan, into: bills, run: nil, in: &list)
        let once = try rename(landed, to: "Bill.pdf", run: nil, in: &list)
        _ = try rename(once, to: "Power bill.pdf", run: nil, in: &list)
        let moveEntry = try XCTUnwrap(list.last)
        XCTAssertEqual(moveEntry.receipt?.movedURL.lastPathComponent, "Power bill.pdf")

        XCTAssertTrue(undo(moveEntry.id, in: &list))
        XCTAssertEqual(text(scan), "bill")
        XCTAssertTrue(list.allSatisfy(\.isUndone))
    }

    /// Move, rename, move (chained): Undo waits for the newest change, then everything goes back.
    func testChainedMoveRenameMoveUndoesNewestFirst() throws {
        let root = try makeRoot()
        let a = try folder("A", in: root), b = try folder("B", in: root), c = try folder("C", in: root)
        let p = try file("p.pdf", in: a, "p")
        var list: [ActivityEntry] = []
        let run = UUID()
        let atB = try move(p, into: b, run: run, in: &list)
        let renamed = try rename(atB, to: "q.pdf", run: run, in: &list)
        _ = try move(renamed, into: c, run: nil, in: &list)
        let firstMove = try XCTUnwrap(list.last), lastMove = try XCTUnwrap(list.first)

        XCTAssertEqual(ActivityEntry.undoBlocker(list, for: firstMove.id)?.id, lastMove.id)
        XCTAssertFalse(undo(firstMove.id, in: &list), "waits for the newer move")
        undoRun(run, in: &list)
        XCTAssertFalse(FileManager.default.fileExists(atPath: p.path), "the batch can't go back while the newer move stands")

        XCTAssertTrue(undo(lastMove.id, in: &list))
        undoRun(run, in: &list)
        XCTAssertEqual(text(p), "p")
        XCTAssertTrue(list.allSatisfy(\.isUndone))
    }

    /// Clean Up renames and moves files into a folder it made; then a watched folder moves one of
    /// them on. Undo All of either batch first, then the other: everything goes back and the made
    /// folder goes.
    func testCleanUpThenAnAutoMoveUndoneInBothOrders() throws {
        for cleanUpFirst in [true, false] {
            let root = try makeRoot()
            let downloads = try folder("Downloads", in: root), archive = try folder("Archive", in: root)
            let one = try file("IMG_1.jpg", in: downloads, "1"), two = try file("IMG_2.jpg", in: downloads, "2")
            var list: [ActivityEntry] = []
            let cleanUp = UUID(), watched = UUID()
            let trip = try folder("Trip", in: downloads)
            let renamed = try rename(one, to: "Beach.jpg", run: cleanUp, in: &list)
            let inTrip = try move(renamed, into: trip, run: cleanUp, createdFolder: trip, in: &list)
            _ = try move(two, into: trip, run: cleanUp, createdFolder: trip, in: &list)
            _ = try move(inTrip, into: archive, run: watched, in: &list)

            if cleanUpFirst {
                undoRun(cleanUp, in: &list)
                XCTAssertEqual(text(two), "2")
                XCTAssertTrue(FileManager.default.fileExists(atPath: archive.appendingPathComponent("Beach.jpg").path), "waits for the newer move")
                undoRun(watched, in: &list)
                undoRun(cleanUp, in: &list)
            } else {
                undoRun(watched, in: &list)
                undoRun(cleanUp, in: &list)
            }
            XCTAssertEqual(text(one), "1")
            XCTAssertEqual(text(two), "2")
            XCTAssertFalse(FileManager.default.fileExists(atPath: trip.path), "the folder Clean Up made is gone")
            XCTAssertTrue(list.allSatisfy(\.isUndone))
        }
    }

    /// A file Clean Up renamed and moved was dragged back by hand: Undo All counts the move as put
    /// back and still gives the file its old name.
    func testUndoAllAfterAFileWasMovedBackByHand() throws {
        let root = try makeRoot()
        let downloads = try folder("Downloads", in: root), bills = try folder("Bills", in: root)
        let scan = try file("scan.pdf", in: downloads, "bill")
        var list: [ActivityEntry] = []
        let run = UUID()
        let renamed = try rename(scan, to: "Bill.pdf", run: run, in: &list)
        let moved = try move(renamed, into: bills, run: run, in: &list)
        try FileManager.default.moveItem(at: moved, to: renamed)

        let moveReceipt = try XCTUnwrap(list.first?.receipt)
        XCTAssertTrue(mover.looksPutBack(moveReceipt))
        undoRun(run, in: &list)
        XCTAssertEqual(text(scan), "bill")
        XCTAssertTrue(list.allSatisfy(\.isUndone))
    }

    func testLooksPutBackOnlyWhenTheFileIsGoneAndTheOldPlaceIsFilled() throws {
        let root = try makeRoot()
        let source = try folder("Source", in: root), target = try folder("Target", in: root)
        let report = try file("Report.pdf", in: source, "r")
        let receipt = try mover.move(report, to: target)
        XCTAssertFalse(mover.looksPutBack(receipt), "still where it was moved")
        try FileManager.default.removeItem(at: receipt.movedURL)
        XCTAssertFalse(mover.looksPutBack(receipt), "deleted, not put back")
        _ = try file("Report.pdf", in: source, "r")
        XCTAssertTrue(mover.looksPutBack(receipt))
    }

    /// The moved file was deleted, and later a new file with its old name arrived where it was
    /// (next month's invoice.pdf): that isn't the file put back by hand, so its Undo doesn't count
    /// as done (an automatic move's Undo would also teach a "no").
    func testANewFileAtTheOldPlaceIsNotAFilePutBack() throws {
        let root = try makeRoot()
        let downloads = try folder("Downloads", in: root), bills = try folder("Bills", in: root)
        let invoice = try file("invoice.pdf", in: downloads, "march")
        var list: [ActivityEntry] = []
        let moved = try move(invoice, into: bills, run: nil, in: &list)
        let entry = try XCTUnwrap(list.first)
        let receipt = try XCTUnwrap(entry.receipt)
        try FileManager.default.removeItem(at: moved)
        let april = try file("invoice.pdf", in: downloads, "april")
        try FileManager.default.setAttributes([.creationDate: entry.date.addingTimeInterval(3600)], ofItemAtPath: april.path)

        XCTAssertFalse(mover.looksPutBack(receipt, changedAt: entry.date), "a new file, made after the move")
        XCTAssertFalse(undo(entry.id, in: &list))
        XCTAssertFalse(list[0].isUndone)
        XCTAssertEqual(text(april), "april")

        // The file moved back in Finder keeps its creation date: it's put back.
        try FileManager.default.setAttributes([.creationDate: entry.date.addingTimeInterval(-3600)], ofItemAtPath: april.path)
        XCTAssertTrue(mover.looksPutBack(receipt, changedAt: entry.date))
        XCTAssertTrue(undo(entry.id, in: &list))
        XCTAssertTrue(list[0].isUndone)
    }

    /// Clean Up renamed IMG_1.jpg to Trip.jpg, Trip.jpg was deleted, and the camera made a new
    /// IMG_1.jpg. The rename's Undo isn't "already back": an older move would then follow the name
    /// to the new photo and its Undo would take that photo away.
    func testANewFileUnderTheOldNameIsNotARenamePutBack() throws {
        let root = try makeRoot()
        let photos = try folder("Photos", in: root)
        let image = try file("IMG_1.jpg", in: photos, "trip")
        var list: [ActivityEntry] = []
        let trip = try rename(image, to: "Trip.jpg", run: nil, in: &list)
        let entry = try XCTUnwrap(list.first)
        try FileManager.default.removeItem(at: trip)
        let fresh = try file("IMG_1.jpg", in: photos, "new")
        try FileManager.default.setAttributes([.creationDate: entry.date.addingTimeInterval(86_400)], ofItemAtPath: fresh.path)

        XCTAssertFalse(mover.looksPutBack(try XCTUnwrap(entry.receipt), changedAt: entry.date))
        XCTAssertFalse(undo(entry.id, in: &list))
        XCTAssertEqual(text(fresh), "new")
    }

    /// Five files dropped on a tile where two can't move: the three that moved are one batch.
    func testDroppedFilesWhereSomeFailAreStillOneBatch() throws {
        let root = try makeRoot()
        let desktop = try folder("Desktop", in: root), tile = try folder("Tile", in: root)
        var files: [URL] = []
        for index in 1...5 { files.append(try file("f\(index).txt", in: desktop, "\(index)")) }
        try FileManager.default.removeItem(at: files[1])
        let inTile = try file("f4.txt", in: tile, "already")
        _ = inTile
        var list: [ActivityEntry] = []
        let run = UUID()
        var receipts: [FileMoveReceipt] = []
        for url in files {
            guard let moved = try? move(url, into: tile, run: run, in: &list) else { continue }
            receipts.append(FileMoveReceipt(originalURL: url, movedURL: moved))
        }
        XCTAssertEqual(receipts.count, 4, "f4 gets a number, f2 is gone")
        try FileManager.default.removeItem(at: tile.appendingPathComponent("f5.txt"))

        // Undo one, then Undo All of the same batch.
        let first = try XCTUnwrap(list.last)
        XCTAssertTrue(undo(first.id, in: &list))
        undoRun(run, in: &list)
        XCTAssertEqual(text(files[0]), "1")
        XCTAssertEqual(text(files[2]), "3")
        XCTAssertEqual(text(files[3]), "4")
        XCTAssertEqual(text(inTile), "already")
        XCTAssertEqual(list.filter { !$0.isUndone }.count, 1, "only the deleted file is left")
    }

    // MARK: Saved Activity

    /// Activity read after a relaunch: Undo All still works from the decoded entries, and one entry
    /// this version can't read doesn't lose the rest.
    func testSavedActivityKeepsWhatUndoNeedsAndSkipsAnUnreadableEntry() throws {
        let root = try makeRoot()
        let source = try folder("Source", in: root), trip = try folder("Trip", in: root)
        let photo = try file("a.jpg", in: source, "a")
        var list: [ActivityEntry] = []
        let run = UUID()
        _ = try move(photo, into: trip, run: run, createdFolder: trip, in: &list)

        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(list)) as? [[String: Any]])
        var future = raw[0]
        future["kind"] = "somethingNew"
        future["id"] = UUID().uuidString
        var old = raw[0]
        old["createdFolder"] = nil
        old["provenance"] = nil
        old["id"] = UUID().uuidString
        raw = [future, raw[0], old]

        let read = try XCTUnwrap(ActivityEntry.decodeList(from: JSONSerialization.data(withJSONObject: raw)))
        XCTAssertFalse(read.complete)
        XCTAssertEqual(read.entries.count, 2)
        XCTAssertEqual(read.entries[0].createdFolder?.standardizedFileURL, trip.standardizedFileURL)
        XCTAssertNil(read.entries[1].createdFolder)
        XCTAssertNil(ActivityEntry.decodeList(from: Data("{\"not\": \"a list\"}".utf8)))
        XCTAssertEqual(ActivityEntry.decodeList(from: try JSONEncoder().encode(list))?.complete, true)

        var reloaded = [read.entries[0]]
        undoRun(run, in: &reloaded)
        XCTAssertEqual(text(photo), "a")
        XCTAssertFalse(FileManager.default.fileExists(atPath: trip.path))
    }
}
