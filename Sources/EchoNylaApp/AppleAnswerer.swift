import CoreGraphics
import EchoNylaCore
import Foundation
import ImageIO
import Synchronization
import UniformTypeIdentifiers

/// Apple Intelligence on this Mac, in the shape the router asks every model: the same calls as
/// before, each answer marked as Apple's. Nothing here leaves the Mac.
final class AppleAnswerer: ModelAnswering {
    struct Unavailable: Error {}

    /// A picture handed between tasks. CGImage is immutable.
    private struct Picture: @unchecked Sendable {
        let image: CGImage
    }

    /// Apple looks at the CGImage the inspector made; Claude gets JPEG or PNG bytes of the same
    /// picture. The app registers the CGImage under a fresh id for the length of one question
    /// (`FileAnswerInput.localPictureID`), so the picture is never decoded back and two questions
    /// about identical pictures can't take each other's.
    private let pictures = Mutex<[UUID: Picture]>([:])

    /// Returns the id to put on the question, or nil without a picture.
    func register(_ image: CGImage?) -> UUID? {
        guard let image else { return nil }
        let id = UUID()
        pictures.withLock { $0[id] = Picture(image: image) }
        return id
    }

    func unregister(_ id: UUID?) {
        guard let id else { return }
        pictures.withLock { $0[id] = nil }
    }

    private func image(for id: UUID?) -> CGImage? {
        guard let id else { return nil }
        return pictures.withLock { $0[id]?.image }
    }

    private func checkAvailable() throws {
        if OnDeviceModel.unavailableReason != nil { throw Unavailable() }
    }

    func answer(_ input: FileAnswerInput) async throws -> Routed<ModelAnswer> {
        try checkAvailable()
        // On macOS 26 Apple's model reads words only, so the question says there's no picture.
        let picture = OnDeviceModel.seesPictures ? image(for: input.localPictureID) : nil
        let question = OnDeviceModel.FileQuestion(facts: input.facts, picture: picture, instructions: input.instructions,
                                                  folderNames: input.folderNames, currentFolderName: input.currentFolderName,
                                                  examples: input.examples)
        let answer = try await OnDeviceModel.ask(question)
        return Routed(value: answer, provenance: .apple(date: Date()))
    }

    func groups(_ question: GroupsQuestion) async throws -> Routed<GroupsAnswer> {
        try checkAvailable()
        return Routed(value: try await OnDeviceModel.groups(question), provenance: .apple(date: Date()))
    }

    func folderNote(_ question: NoteQuestion) async throws -> Routed<String> {
        try checkAvailable()
        return Routed(value: try await OnDeviceModel.folderNote(question), provenance: .apple(date: Date()))
    }

    func search(_ question: SearchQuestion) async throws -> Routed<SearchAnswer> {
        try checkAvailable()
        return Routed(value: try await OnDeviceModel.search(question), provenance: .apple(date: Date()))
    }
}

/// The picture of a file as bytes for Claude: JPEG, or PNG when it has see-through parts. At most
/// 1,280 pixels on the long side, like the picture Apple gets.
enum PictureBytes {
    static let maxPixels = 1_280
    static let jpegQuality = 0.8

    static func make(from image: CGImage) -> ClaudePicture? {
        let longSide = max(image.width, image.height)
        guard longSide > 0 else { return nil }
        let scale = min(1, Double(maxPixels) / Double(longSide))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        if hasAlpha(image), seeThrough(context, width: width, height: height),
           let flat = context.makeImage(), let data = encode(flat, type: .png, quality: nil),
           let picture = ClaudePicture(data: data, mediaType: .png) {
            return picture
        }
        // Opaque (or a PNG too big): on white, as JPEG.
        guard let flatContext = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        flatContext.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        flatContext.fill(CGRect(x: 0, y: 0, width: width, height: height))
        flatContext.interpolationQuality = .high
        flatContext.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let flat = flatContext.makeImage(), let data = encode(flat, type: .jpeg, quality: jpegQuality) else { return nil }
        return ClaudePicture(data: data, mediaType: .jpeg)
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }

    /// True when a noticeable part of the picture is see-through (not just a stray edge pixel).
    private static func seeThrough(_ context: CGContext, width: Int, height: Int) -> Bool {
        guard let data = context.data else { return false }
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var clear = 0
        let enough = max(1, width * height / 100)
        for index in stride(from: 3, to: width * height * 4, by: 4) where bytes[index] < 250 {
            clear += 1
            if clear >= enough { return true }
        }
        return false
    }

    private static func encode(_ image: CGImage, type: UTType, quality: Double?) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil) else { return nil }
        var options: [CFString: Any] = [:]
        if let quality { options[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
