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

    /// Polls until `condition` is true or the timeout elapses.
    static func waitUntil(
        timeout: Duration = .seconds(5),
        _ condition: () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }
}
