import Foundation

public struct FileMoveReceipt: Codable, Equatable, Sendable {
    public let originalURL: URL
    public let movedURL: URL

    public init(originalURL: URL, movedURL: URL) {
        self.originalURL = originalURL
        self.movedURL = movedURL
    }
}

public struct MoveBatchReceipt: Codable, Equatable, Sendable {
    public let moves: [FileMoveReceipt]
    /// Contains only folders EchoNyla itself created for this approved batch.
    public let createdFolders: [URL]

    public init(moves: [FileMoveReceipt], createdFolders: [URL] = []) {
        self.moves = moves
        self.createdFolders = createdFolders
    }
}

extension MoveBatchReceipt {
    /// The batch after a file it moved was renamed where it is now (`old` to `new`), so Undo finds
    /// the file under its new name. `except` (the rename itself, when its name is being put back)
    /// is left as it is. Nil when nothing in the batch is about that file.
    public func followingName(from old: URL, to new: URL, except: FileMoveReceipt? = nil) -> MoveBatchReceipt? {
        let oldPath = old.standardizedFileURL.path
        var changed = false
        let updated = moves.map { move -> FileMoveReceipt in
            guard move != except, move.movedURL.standardizedFileURL.path == oldPath else { return move }
            changed = true
            return FileMoveReceipt(originalURL: move.originalURL, movedURL: new)
        }
        return changed ? MoveBatchReceipt(moves: updated, createdFolders: createdFolders) : nil
    }

    /// The batch without the moves in `gone` (undone on their own, or no longer pointing at their
    /// file), so Undo Last Move can't take another file that has its old place since. Nil when
    /// nothing is left to undo.
    public func removing(_ gone: [FileMoveReceipt]) -> MoveBatchReceipt? {
        let rest = moves.filter { !gone.contains($0) }
        return rest.isEmpty ? nil : MoveBatchReceipt(moves: rest, createdFolders: createdFolders)
    }
}

public enum FileMoveError: Error, Equatable {
    case sourceDoesNotExist
    case sourceIsDirectory
    case destinationIsNotDirectory
    case sourceAlreadyInDestination
    case movedFileDoesNotExist
    case originalPathOccupied
    case invalidName
    case nameUnchanged
    case destinationInsideSource
}

/// Performs one explicit file move and records enough information to undo it.
/// The UI must call `move` only after the user confirms the destination.
public struct FileMoveService {
    private let fileManager: FileManager

    public init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    /// Moves a file (or, with `allowFolders`, a folder) into a folder; a number is added if the name is taken.
    public func move(_ sourceURL: URL, to destinationFolderURL: URL, allowFolders: Bool = false) throws -> FileMoveReceipt {
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw FileMoveError.sourceDoesNotExist
        }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDirectory) else {
            throw FileMoveError.sourceDoesNotExist
        }
        guard allowFolders || !isDirectory.boolValue else {
            throw FileMoveError.sourceIsDirectory
        }

        var destinationIsDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: destinationFolderURL.path, isDirectory: &destinationIsDirectory),
              destinationIsDirectory.boolValue else {
            throw FileMoveError.destinationIsNotDirectory
        }

        let sourceParent = sourceURL.deletingLastPathComponent().standardizedFileURL
        let destinationParent = destinationFolderURL.standardizedFileURL
        guard sourceParent != destinationParent else {
            throw FileMoveError.sourceAlreadyInDestination
        }
        // A folder can't go inside itself.
        let sourcePath = sourceURL.standardizedFileURL.path
        guard destinationParent.path != sourcePath, !destinationParent.path.hasPrefix(sourcePath + "/") else {
            throw FileMoveError.destinationInsideSource
        }

        let targetURL = uniqueDestination(for: sourceURL, in: destinationFolderURL)
        try fileManager.moveItem(at: sourceURL, to: targetURL)
        return FileMoveReceipt(originalURL: sourceURL, movedURL: targetURL)
    }

    /// Renames a file in its own folder after you approve the new name. If the name is taken, a
    /// number is added ("Lease renewal 2.pdf"). Undo puts the old name back.
    public func rename(_ fileURL: URL, to newName: String, allowFolders: Bool = false) throws -> FileMoveReceipt {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains(":") else {
            throw FileMoveError.invalidName
        }
        guard name != fileURL.lastPathComponent else { throw FileMoveError.nameUnchanged }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: fileURL.path, isDirectory: &isDirectory) else {
            throw FileMoveError.sourceDoesNotExist
        }
        guard allowFolders || !isDirectory.boolValue else { throw FileMoveError.sourceIsDirectory }
        let folder = fileURL.deletingLastPathComponent()
        let target = uniqueDestination(for: folder.appendingPathComponent(name), in: folder)
        try fileManager.moveItem(at: fileURL, to: target)
        return FileMoveReceipt(originalURL: fileURL, movedURL: target)
    }

    /// A copy of a file or folder in `destinationFolderURL` (Finder's behaviour for another disk, and Paste).
    /// A number is added if the name is taken. Returns the copy.
    public func copy(_ sourceURL: URL, to destinationFolderURL: URL) throws -> URL {
        guard fileManager.fileExists(atPath: sourceURL.path) else { throw FileMoveError.sourceDoesNotExist }
        var destinationIsDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: destinationFolderURL.path, isDirectory: &destinationIsDirectory),
              destinationIsDirectory.boolValue else {
            throw FileMoveError.destinationIsNotDirectory
        }
        let sourcePath = sourceURL.standardizedFileURL.path
        let destinationPath = destinationFolderURL.standardizedFileURL.path
        guard destinationPath != sourcePath, !destinationPath.hasPrefix(sourcePath + "/") else {
            throw FileMoveError.destinationInsideSource
        }
        let target = uniqueDestination(for: sourceURL, in: destinationFolderURL)
        try fileManager.copyItem(at: sourceURL, to: target)
        return target
    }

    public func undo(_ receipt: FileMoveReceipt) throws {
        guard fileManager.fileExists(atPath: receipt.movedURL.path) else {
            throw FileMoveError.movedFileDoesNotExist
        }
        guard !fileManager.fileExists(atPath: receipt.originalURL.path) else {
            throw FileMoveError.originalPathOccupied
        }
        try fileManager.moveItem(at: receipt.movedURL, to: receipt.originalURL)
    }

    /// True when the change already looks put back by hand: nothing is left where it put the file,
    /// and something is at the old place again (moved back in Finder, or Put Back from the Trash).
    /// With `changedAt` (when the change was made), a file at the old place that was made after it
    /// is a new one (this month's invoice.pdf after last month's was deleted), not the file put back:
    /// moving and Put Back keep a file's creation date.
    public func looksPutBack(_ receipt: FileMoveReceipt, changedAt: Date? = nil) -> Bool {
        guard receipt.movedURL.standardizedFileURL != receipt.originalURL.standardizedFileURL,
              !fileManager.fileExists(atPath: receipt.movedURL.path),
              fileManager.fileExists(atPath: receipt.originalURL.path) else { return false }
        if let changedAt, let made = (try? fileManager.attributesOfItem(atPath: receipt.originalURL.path))?[.creationDate] as? Date,
           made > changedAt.addingTimeInterval(2) {
            return false
        }
        return true
    }

    /// Puts back a run's changes (`changes` in the order they happened), newest first, for Deep
    /// Reorganize's Undo All. A change already put back by hand counts as undone, and so does a
    /// change made after it to the same file (a later name or place it no longer has). A change
    /// that can't be put back yet (moved or replaced since) is `left`, to try again, and so is
    /// every older change that would take whatever now sits where that one has to put its file
    /// back: that may be another file. `undone` holds the changes moved back now, `putBack` the
    /// ones that were back already. `startedAt` (when the run began): a file made after it at the
    /// old place is a new one, not the run's file put back by hand.
    public func undoRun(_ changes: [FileMoveReceipt], startedAt: Date? = nil) -> (undone: [FileMoveReceipt], putBack: [FileMoveReceipt], left: [FileMoveReceipt]) {
        enum Outcome { case undone, putBack, left }
        var outcomes = [Outcome](repeating: .left, count: changes.count)
        // Places a newer change that is left still has to put its file back into.
        var needed: Set<String> = []
        for index in changes.indices.reversed() {
            let change = changes[index]
            let place = change.movedURL.standardizedFileURL.path
            if looksPutBack(change, changedAt: startedAt) {
                outcomes[index] = .putBack
            } else if needed.contains(place) && fileManager.fileExists(atPath: change.movedURL.path) {
                needed.insert(change.originalURL.standardizedFileURL.path)
            } else if (try? undo(change)) != nil {
                outcomes[index] = .undone
            } else {
                needed.insert(change.originalURL.standardizedFileURL.path)
            }
        }
        // A change left over whose file went back with the older change (moved, renamed, then moved
        // back by hand under its first name) is done too.
        for index in changes.indices where outcomes[index] == .left {
            let from = changes[index].originalURL.standardizedFileURL.path
            if let older = changes[..<index].lastIndex(where: { $0.movedURL.standardizedFileURL.path == from }),
               outcomes[older] != .left, !fileManager.fileExists(atPath: changes[index].movedURL.path) {
                outcomes[index] = .putBack
            }
        }
        var undone: [FileMoveReceipt] = [], putBack: [FileMoveReceipt] = [], left: [FileMoveReceipt] = []
        for (change, outcome) in zip(changes, outcomes) {
            switch outcome {
            case .undone: undone.append(change)
            case .putBack: putBack.append(change)
            case .left: left.append(change)
            }
        }
        return (undone, putBack, left)
    }

    public func undo(_ receipt: MoveBatchReceipt) throws {
        let result = undoAll(receipt)
        if let error = result.firstError { throw error }
    }

    /// Puts back every move in the batch, newest first. A file that can't be put back (moved or
    /// replaced since) doesn't stop the rest. Folders the batch made go once they're empty.
    public func undoAll(_ receipt: MoveBatchReceipt) -> (undone: [FileMoveReceipt], failed: [FileMoveReceipt], firstError: Error?) {
        var undone: [FileMoveReceipt] = []
        var failed: [FileMoveReceipt] = []
        var firstError: Error?
        for moveReceipt in receipt.moves.reversed() {
            do {
                try undo(moveReceipt)
                undone.append(moveReceipt)
            } catch {
                failed.append(moveReceipt)
                if firstError == nil { firstError = error }
            }
        }
        for folderURL in receipt.createdFolders.reversed() { removeFolderIfEmpty(folderURL) }
        return (undone, failed, firstError)
    }

    /// Removes a folder with nothing in it but Finder's hidden .DS_Store (Finder adds one just by
    /// showing the folder, and it shouldn't keep a folder EchoNyla made).
    public func removeFolderIfEmpty(_ folderURL: URL) {
        guard fileManager.fileExists(atPath: folderURL.path),
              let contents = try? fileManager.contentsOfDirectory(atPath: folderURL.path),
              contents.allSatisfy({ $0 == ".DS_Store" }) else { return }
        // Only .DS_Store goes, then the folder only while it's still empty (rmdir refuses otherwise),
        // so a file that arrives in between is never deleted with it.
        if !contents.isEmpty { try? fileManager.removeItem(at: folderURL.appendingPathComponent(".DS_Store")) }
        _ = folderURL.withUnsafeFileSystemRepresentation { path in path.map { rmdir($0) } }
    }

    private func uniqueDestination(for sourceURL: URL, in folderURL: URL) -> URL {
        let name = sourceURL.deletingPathExtension().lastPathComponent
        let ext = sourceURL.pathExtension
        var candidate = folderURL.appendingPathComponent(sourceURL.lastPathComponent)
        var suffix = 2

        while isTaken(candidate) {
            let ending = ext.isEmpty ? " \(suffix)" : " \(suffix).\(ext)"
            candidate = folderURL.appendingPathComponent(Self.fitting(name, before: ending) + ending)
            suffix += 1
        }
        return candidate
    }

    /// True when anything has this name, a broken symlink included (`fileExists` follows links and
    /// misses one, and the move would then fail instead of taking the next number).
    private func isTaken(_ url: URL) -> Bool {
        fileManager.fileExists(atPath: url.path) || (try? fileManager.attributesOfItem(atPath: url.path)) != nil
    }

    /// `stem`, shortened when needed so `stem + ending` stays within the 255 bytes macOS allows in a
    /// name (counted decomposed, as the disk may keep it). Otherwise "Report 2.pdf" can't be made.
    static func fitting(_ stem: String, before ending: String, limit: Int = 255) -> String {
        func bytes(_ text: String) -> Int { text.decomposedStringWithCanonicalMapping.utf8.count }
        var stem = stem
        while !stem.isEmpty, bytes(stem + ending) > limit { stem.removeLast() }
        return stem
    }
}
