import AVFoundation
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Keeps

/// Shared fixtures for unit tests.
enum TestSupport {
    /// Creates a unique temporary directory for a test.
    static func makeTemporaryDirectory(_ name: String = "KeepsTests") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath()
    }

    /// Compares file URLs after normalizing `/private` symlink prefixes.
    static func pathsMatch(_ lhs: URL, _ rhs: URL) -> Bool {
        func normalizedPath(_ url: URL) -> String {
            let path = url.standardizedFileURL.path
            if path.hasPrefix("/private/var/") || path.hasPrefix("/private/tmp/") {
                return String(path.dropFirst("/private".count))
            }
            return path
        }
        return normalizedPath(lhs) == normalizedPath(rhs)
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Writes a small file, creating parent directories as needed.
    @discardableResult
    static func writeFile(at url: URL, contents: String = "data") throws -> URL {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(contents.utf8).write(to: url)
        return url
    }

    /// Writes a small real HEIC picture.
    static func writeHEIC(at url: URL) throws {
        try writeImage(at: url, type: .heic, width: 64, height: 48) { context in
            context.setFillColor(red: 0.5, green: 0.25, blue: 0.75, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        }
    }

    /// Writes a real picture with the content drawn by `draw`.
    static func writeImage(
        at url: URL,
        type: UTType,
        width: Int,
        height: Int,
        draw: (CGContext) -> Void
    ) throws {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        draw(context)
        let destination = try #require(CGImageDestinationCreateWithURL(
            url as CFURL, type.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    /// Writes a real one-second H.264 movie of 64 × 48 pixels at 10 fps.
    static func writeVideo(
        at url: URL,
        rotated: Bool = false,
        metadata: [AVMetadataIdentifier: String] = [:]
    ) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.metadata = metadata.map { identifier, value in
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as NSString
            return item
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 64,
            AVVideoHeightKey: 48,
        ])
        if rotated {
            input.transform = CGAffineTransform(rotationAngle: .pi / 2)
        }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64,
            kCVPixelBufferHeightKey as String: 48,
        ])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let pool = try #require(adaptor.pixelBufferPool)
        for frame in 0..<10 {
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            #expect(adaptor.append(try #require(buffer), withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 10, timescale: 10))
        await writer.finishWriting()
        #expect(writer.status == .completed)
    }

    /// A shot holding one video.
    static func makeVideoShot(
        baseName: String,
        source: URL = URL(fileURLWithPath: "/Volumes/CARD"),
        size: Int64? = 3_000
    ) -> Shot {
        let video = PhotoFile(url: source.appendingPathComponent("\(baseName).MOV"), kind: .video, fileSize: size)
        return Shot(source: source, baseName: baseName, jpeg: nil, raw: nil, video: video)
    }

    /// Creates an isolated `UserDefaults` suite for tests that touch settings.
    static func makeDefaults() -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "KeepsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    static func makeShot(
        baseName: String,
        source: URL = URL(fileURLWithPath: "/Volumes/CARD"),
        jpegSize: Int64? = 1_000,
        rawSize: Int64? = 2_000,
        hasJPEG: Bool = true,
        hasRAW: Bool = true
    ) -> Shot {
        Shot(
            source: source,
            baseName: baseName,
            jpeg: hasJPEG
                ? PhotoFile(
                    url: source.appendingPathComponent("\(baseName).JPG"),
                    kind: .jpeg,
                    fileSize: jpegSize
                )
                : nil,
            raw: hasRAW
                ? PhotoFile(
                    url: source.appendingPathComponent("\(baseName).CR3"),
                    kind: .raw,
                    fileSize: rawSize
                )
                : nil
        )
    }

    /// An undo manager that makes each action its own step, as the window does.
    static func makeUndoManager() -> UndoManager {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }

    /// Runs `action` as one undo step.
    static func undoStep(_ manager: UndoManager, _ action: () -> Void) {
        manager.beginUndoGrouping()
        action()
        manager.endUndoGrouping()
    }

    /// A model showing `folder` with a stand-in file for each name, once it
    /// is scanned.
    static func makeModel(
        showing fileNames: [String],
        in folder: URL,
        defaults: UserDefaults,
        photoLibrary: any PhotoImportLibrary
    ) async throws -> GalleryModel {
        for name in fileNames {
            try writeFile(at: folder.appendingPathComponent(name))
        }
        // Files that differ only in their extension are one shot.
        let shotCount = Set(fileNames.map { ($0 as NSString).deletingPathExtension }).count
        let model = GalleryModel(defaults: defaults, photoLibrary: photoLibrary)
        model.addFolderSources([folder])
        try #require(await waitUntil { !model.isScanning && model.shots.count == shotCount })
        return model
    }

    /// Polls until `condition` is true or the timeout elapses.
    static func waitUntil(
        timeout: Duration = .seconds(5),
        _ condition: () async -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await condition()
    }
}

/// In-memory stand-in for Photos. Transactions containing a "bad" file fail
/// as a whole, like the real library. An item with an "unsupported" file, or a
/// pair with a "refused" one, gets no identifier.
nonisolated final class FakeLibrary: PhotoImportLibrary, @unchecked Sendable {
    var transactions: [[String]] = []
    var library: [String] = []
    var album: [String] = []
    /// Title of the album that was last added to.
    var albumTitle: String?
    /// What `albumTitles()` returns.
    var albums: [String] = []
    /// Calls before an import, in order.
    var requests: [String] = []
    /// Holds transactions back until it is false or the import is cancelled.
    var isHeld = false
    var accessError: Error?
    var albumCheckError: Error?
    var albumAddError: Error?
    var onAccessRequest: (() -> Void)?
    var onTransaction: (() -> Void)?

    func requestAccess() async throws {
        requests.append("access")
        onAccessRequest?()
        if let accessError { throw accessError }
    }

    func albumTitles() -> [String] {
        requests.append("albums")
        return albums
    }

    func checkAlbum(titled title: String) throws {
        if let albumCheckError { throw albumCheckError }
    }

    func addAssets(at items: [PhotoImportItem]) async throws -> [String?] {
        let photos = items.map { $0.files.map(\.url.lastPathComponent) }
        // One entry per photo; a pair reads "a.jpg+a.cr3".
        transactions.append(photos.map { $0.joined(separator: "+") })
        while isHeld, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(10))
        }
        onTransaction?()
        if photos.joined().contains(where: { $0.hasPrefix("bad") }) { throw CocoaError(.fileReadCorruptFile) }
        let ids: [String?] = photos.map { names in
            let isRefused = names.contains { $0.hasPrefix("unsupported") }
                || names.count > 1 && names.contains { $0.hasPrefix("refused") }
            return isRefused ? nil : names.joined(separator: "+")
        }
        library += ids.compactMap { $0 }
        return ids
    }

    func addAssets(_ identifiers: [String], toAlbumTitled title: String) async throws {
        if let albumAddError { throw albumAddError }
        albumTitle = title
        album += identifiers
    }
}
