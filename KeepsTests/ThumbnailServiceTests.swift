import AppKit
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Keeps

@Suite("Embedded RAW previews")
struct EmbeddedPreviewTests {
    private func makeJPEG(width: Int, height: Int, embedThumbnail: Bool) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        for index in 0..<40 {
            context.setFillColor(red: Double(index % 7) / 7, green: Double(index % 5) / 5, blue: 0.5, alpha: 1)
            context.fill(CGRect(x: index * 37 % width, y: index * 91 % height, width: 60, height: 40))
        }
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil
        ))
        let image = try #require(context.makeImage())
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationEmbedThumbnail: embedThumbnail] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// A picture with another one stored in it as its EXIF thumbnail.
    private func embed(_ thumbnail: Data, in picture: Data) -> Data {
        func bytes(_ value: Int, _ count: Int) -> Data {
            Data((0..<count).map { UInt8(value >> ($0 * 8) & 0xFF) })
        }
        // An empty first directory, then one with the thumbnail's compression
        // (JPEG), position and length.
        var exif = Data("Exif\0\0II".utf8) + bytes(42, 2) + bytes(8, 4) + bytes(0, 2) + bytes(14, 4)
        exif += bytes(3, 2)
        for (tag, value) in [(0x103, 6), (0x201, 56), (0x202, thumbnail.count)] {
            exif += bytes(tag, 2) + bytes(4, 2) + bytes(1, 4) + bytes(value, 4)
        }
        exif += bytes(0, 4) + thumbnail
        let length = exif.count + 2
        return picture.prefix(2) + Data([0xFF, 0xE1, UInt8(length >> 8), UInt8(length & 0xFF)])
            + exif + picture.dropFirst(2)
    }

    @Test func usesStoredPreviewOnlyIfLargeEnough() throws {
        let folder = try TestSupport.makeTemporaryDirectory("StoredPreview")
        defer { TestSupport.remove(folder) }
        let picture = try makeJPEG(width: 1200, height: 800, embedThumbnail: false)
        // Recognizable by its shape.
        let large = try makeJPEG(width: 600, height: 600, embedThumbnail: false)
        let small = try makeJPEG(width: 160, height: 160, embedThumbnail: false)
        func preview(storing thumbnail: Data) throws -> CGImage? {
            let url = folder.appendingPathComponent("A.RW2")
            try embed(thumbnail, in: picture).write(to: url)
            return ThumbnailService.storedPreview(in: PhotoFile(url: url, kind: .raw, fileSize: nil), pixelSize: 480)
        }

        let stored = try #require(try preview(storing: large))
        #expect(stored.width == 480 && stored.height == 480)
        #expect(try preview(storing: small) == nil)
    }

    @Test func decodesTheLargestEmbeddedPictureOfAnUnreadableRAW() async throws {
        let folder = try TestSupport.makeTemporaryDirectory("RAWFallback")
        defer { TestSupport.remove(folder) }
        let filler = Data(repeating: 0x11, count: 500)
        // Recognizable by their shapes.
        let small = try makeJPEG(width: 160, height: 160, embedThumbnail: false)
        let large = try makeJPEG(width: 1200, height: 800, embedThumbnail: false)
        let url = folder.appendingPathComponent("A.CR3")
        try (filler + small + filler + large + filler).write(to: url)
        let raw = PhotoFile(url: url, kind: .raw, fileSize: nil)
        func temporaryPreviews() throws -> Set<String> {
            let names = try FileManager.default.contentsOfDirectory(
                atPath: FileManager.default.temporaryDirectory.path
            )
            return Set(names.filter { $0.hasPrefix("raw-preview-") })
        }

        let before = try temporaryPreviews()
        let decoded = try #require(ThumbnailService.decode(file: raw, maxPixelSize: 600))
        #expect(decoded.width == 600 && decoded.height == 400)
        #expect(try temporaryPreviews().subtracting(before).isEmpty)

        let asJPEG = PhotoFile(url: url, kind: .jpeg, fileSize: nil)
        #expect(ThumbnailService.decode(file: asJPEG, maxPixelSize: 600) == nil)
        let surface = try #require(await ThumbnailService.fullSizeSurface(for: raw))
        #expect(surface.width == 1200 && surface.height == 800)
    }

    @Test func unreadableRAWWithoutAPictureHasNoPreview() throws {
        let folder = try TestSupport.makeTemporaryDirectory("RAWWithoutPreview")
        defer { TestSupport.remove(folder) }
        let url = try TestSupport.writeFile(at: folder.appendingPathComponent("A.CR3"))
        #expect(ThumbnailService.decode(file: PhotoFile(url: url, kind: .raw, fileSize: nil), maxPixelSize: 600) == nil)
    }

    @Test func findsWholePreviewDespiteNestedThumbnail() throws {
        let small = try makeJPEG(width: 160, height: 120, embedThumbnail: false)
        let preview = try makeJPEG(width: 1200, height: 800, embedThumbnail: true)
        // A stray start marker must not derail the search.
        let raw = Data(repeating: 0x11, count: 500) + small + Data([0xFF, 0xD8, 0xFF, 0x00])
            + preview + Data(repeating: 0x22, count: 500)
        let range = try #require(ThumbnailService.largestEmbeddedJPEG(in: raw))
        #expect(raw.subdata(in: range) == preview)
    }

    @Test func ignoresLosslessSensorDataAndTruncatedFiles() throws {
        let preview = try makeJPEG(width: 160, height: 120, embedThumbnail: false)
        // SOI, lossless frame header (C3), scan with a large payload, EOI.
        let lossless = Data([0xFF, 0xD8, 0xFF, 0xC3, 0x00, 0x02, 0xFF, 0xDA, 0x00, 0x02])
            + Data(repeating: 0x33, count: preview.count * 2) + Data([0xFF, 0xD9])
        let raw = lossless + preview
        let range = try #require(ThumbnailService.largestEmbeddedJPEG(in: raw))
        #expect(raw.subdata(in: range) == preview)
        #expect(ThumbnailService.largestEmbeddedJPEG(in: preview.dropLast(2) + Data()) == nil)
        #expect(ThumbnailService.largestEmbeddedJPEG(in: Data()) == nil)
    }
}

/// Decodes directly, so nothing is written to the user's thumbnail cache.
@Suite("HEIF and video decoding")
struct MediaDecodingTests {
    @Test func decodesPhotosInFullResolution() async throws {
        let root = try TestSupport.makeTemporaryDirectory("FullSize")
        defer { TestSupport.remove(root) }
        let url = root.appendingPathComponent("a.jpg")
        try TestSupport.writeImage(at: url, type: .jpeg, width: 3000, height: 2000) { context in
            context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 3000, height: 2000))
        }
        let surface = try #require(await ThumbnailService.fullSizeSurface(
            for: PhotoFile(url: url, kind: .jpeg, fileSize: nil)
        ))
        #expect(surface.width == 3000)
        #expect(surface.height == 2000)
        surface.lock(options: .readOnly, seed: nil)
        defer { surface.unlock(options: .readOnly, seed: nil) }
        // Blue, green, red, alpha.
        let pixel = surface.baseAddress.assumingMemoryBound(to: UInt8.self)
        #expect(pixel[0] < 40 && pixel[1] < 40 && pixel[2] > 215 && pixel[3] == 255)
    }

    @Test func decodesHEICAndVideoFrames() async throws {
        let root = try TestSupport.makeTemporaryDirectory("MediaDecoding")
        defer { TestSupport.remove(root) }
        let heic = root.appendingPathComponent("a.heic")
        try TestSupport.writeHEIC(at: heic)
        let video = root.appendingPathComponent("b.mov")
        try await TestSupport.writeVideo(at: video, rotated: true)

        let picture = ThumbnailService.decode(
            file: PhotoFile(url: heic, kind: .jpeg, fileSize: nil), maxPixelSize: 32
        )
        #expect(picture?.width == 32)
        let frame = try #require(await ThumbnailService.videoFrame(at: video, maxPixelSize: 480))
        #expect(frame.width == 48)
        #expect(frame.height == 64)
    }

    @Test func cachesThumbnailsWhereTheyAreNotBackedUp() async throws {
        let folder = try TestSupport.makeTemporaryDirectory("ThumbnailCache")
        defer { TestSupport.remove(folder) }
        let url = folder.appendingPathComponent("A.JPG")
        try TestSupport.writeImage(at: url, type: .jpeg, width: 60, height: 40) { _ in }
        let file = PhotoFile(url: url, kind: .jpeg, fileSize: nil)

        _ = try #require(await ThumbnailService.thumbnail(for: file))
        let caches = URL.cachesDirectory.appendingPathComponent("de.nicolasgross.Keeps/Thumbnails")
        let name = ThumbnailService.cacheKey(for: file, cacheName: "thumb")
        let cached = caches.appendingPathComponent("\(name).jpg")
        defer { try? FileManager.default.removeItem(at: cached) }
        #expect(FileManager.default.fileExists(atPath: cached.path))
    }

    @Test func unreadableVideoHasNoFrame() async throws {
        let root = try TestSupport.makeTemporaryDirectory("MediaUnreadable")
        defer { TestSupport.remove(root) }
        let video = try TestSupport.writeFile(at: root.appendingPathComponent("broken.mp4"))
        #expect(await ThumbnailService.videoFrame(at: video, maxPixelSize: 480) == nil)
    }
}

/// A load that reports when it starts, and runs until the test opens it or it
/// is cancelled.
nonisolated private struct GatedLoad {
    private let started = AsyncStream.makeStream(of: Void.self)
    private let gate = AsyncStream.makeStream(of: Void.self)

    var operation: @Sendable () async -> NSImage? {
        { [started, gate] in
            started.continuation.yield()
            // Also ends when the task is cancelled.
            for await _ in gate.stream {}
            return Task.isCancelled ? nil : NSImage(size: NSSize(width: 1, height: 1))
        }
    }

    func waitUntilStarted() async {
        for await _ in started.stream { return }
    }

    func open() {
        gate.continuation.finish()
    }
}

/// The time limit only turns a load that never ends into a failure.
@Suite("Preview loader", .timeLimit(.minutes(1)))
struct PreviewLoaderTests {
    @Test func loadStopsWhenItsOnlyCallerIsCancelled() async {
        let loader = PreviewLoader()
        let cancelled = GatedLoad()
        let caller = Task { await loader.load(key: "a", priority: .medium, operation: cancelled.operation) }
        await cancelled.waitUntilStarted()
        caller.cancel()
        #expect(await caller.value == nil)
        // A later request must not inherit the cancelled load.
        let later = GatedLoad()
        later.open()
        #expect(await loader.load(key: "a", priority: .medium, operation: later.operation) != nil)
    }

    @Test func loadContinuesWhileAnotherCallerWaits() async {
        let loader = PreviewLoader()
        let shared = GatedLoad()
        let first = Task { await loader.load(key: "a", priority: .medium, operation: shared.operation) }
        let second = Task { await loader.load(key: "a", priority: .medium, operation: shared.operation) }
        #expect(await TestSupport.waitUntil { await waiterCount(of: "a", in: loader) == 2 })
        first.cancel()
        // The loader learns of it in a task of its own.
        #expect(await TestSupport.waitUntil { await waiterCount(of: "a", in: loader) == 1 })
        shared.open()
        #expect(await second.value != nil)
    }

    /// How many callers wait for the load of `key`. Read by reflection, as
    /// the loader doesn't publish it and nothing else shows it.
    private func waiterCount(of key: String, in loader: isolated PreviewLoader) -> Int? {
        func value(_ label: String, of subject: Any) -> Any? {
            Mirror(reflecting: subject).children.first { $0.label == label }?.value
        }
        guard let loads = value("inFlight", of: loader) as? [String: AnyObject],
              let load = loads[key] else { return nil }
        return value("waiters", of: load) as? Int
    }

    @Test func backgroundWorkSeesCancellation() async {
        let task = Task {
            await runInBackground(priority: .medium) { () -> Bool in
                let deadline = Date().addingTimeInterval(5)
                while !Task.isCancelled, Date() < deadline { usleep(1_000) }
                return Task.isCancelled
            }
        }
        task.cancel()
        #expect(await task.value)
    }
}
