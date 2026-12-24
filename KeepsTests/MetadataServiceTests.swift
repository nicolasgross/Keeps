import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Keeps

@Suite("Metadata service")
struct MetadataServiceTests {
    @Test func metadataIsEmptyForNonImage() async throws {
        let root = try TestSupport.makeTemporaryDirectory("MetadataNonImage")
        defer { TestSupport.remove(root) }
        let file = try TestSupport.writeFile(at: root.appendingPathComponent("notes.txt"), contents: "not an image")

        let metadata = await MetadataService.metadata(
            for: PhotoFile(url: file, kind: .jpeg, fileSize: nil)
        )
        #expect(metadata.pixelWidth == nil)
        #expect(metadata.cameraMake == nil)
        #expect(metadata.dateTaken == nil)
        #expect(metadata.latitude == nil)
    }

    @Test func captureDateFallsBackToModificationDate() async throws {
        let root = try TestSupport.makeTemporaryDirectory("MetadataFallback")
        defer { TestSupport.remove(root) }
        let file = try TestSupport.writeFile(at: root.appendingPathComponent("plain.jpg"), contents: "not an image")
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)

        let date = await MetadataService.captureDate(for: PhotoFile(url: file, kind: .jpeg, fileSize: nil))
        #expect(date == modified)
    }

    @Test func readsExifAndGpsMetadata() async throws {
        let root = try TestSupport.makeTemporaryDirectory("MetadataExif")
        defer { TestSupport.remove(root) }
        let url = root.appendingPathComponent("photo.jpg")

        try writeTestJPEG(
            to: url,
            exif: [
                kCGImagePropertyExifDateTimeOriginal: "2024:05:06 07:08:09",
                kCGImagePropertyExifLensModel: "Test Lens",
                kCGImagePropertyExifFocalLength: 50.0,
                kCGImagePropertyExifFocalLenIn35mmFilm: 75,
                kCGImagePropertyExifFNumber: 2.8,
                kCGImagePropertyExifExposureTime: 0.005,
                kCGImagePropertyExifISOSpeedRatings: [200],
                kCGImagePropertyExifExposureBiasValue: -0.5,
            ],
            tiff: [
                kCGImagePropertyTIFFMake: "TestMake",
                kCGImagePropertyTIFFModel: "TestModel",
                kCGImagePropertyTIFFSoftware: "TestSoftware",
            ],
            gps: [
                kCGImagePropertyGPSLatitude: 37.7749,
                kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 122.4194,
                kCGImagePropertyGPSLongitudeRef: "W",
                kCGImagePropertyGPSAltitude: 10.5,
                kCGImagePropertyGPSAltitudeRef: 0,
            ]
        )

        let file = PhotoFile(url: url, kind: .jpeg, fileSize: nil)
        let metadata = await MetadataService.metadata(for: file)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let expectedDate = formatter.date(from: "2024:05:06 07:08:09")

        #expect(metadata.pixelWidth == 4)
        #expect(metadata.pixelHeight == 3)
        #expect(metadata.cameraMake == "TestMake")
        #expect(metadata.cameraModel == "TestModel")
        #expect(metadata.software == "TestSoftware")
        #expect(metadata.lensModel == "Test Lens")
        #expect(metadata.focalLength == 50.0)
        #expect(metadata.focalLength35mm == 75)
        #expect(metadata.fNumber == 2.8)
        #expect(metadata.exposureTime == 0.005)
        #expect(metadata.iso == 200)
        #expect(metadata.exposureBias == -0.5)
        #expect(metadata.dateTaken == expectedDate)
        #expect(metadata.latitude == 37.7749)
        #expect(metadata.longitude == -122.4194)
        #expect(metadata.altitude == 10.5)

        let captureDate = await MetadataService.captureDate(for: file)
        #expect(captureDate == expectedDate)
    }

    @Test func appliesHemisphereAndBelowSeaLevelSigns() async throws {
        let root = try TestSupport.makeTemporaryDirectory("MetadataSigns")
        defer { TestSupport.remove(root) }
        let url = root.appendingPathComponent("south.jpg")

        try writeTestJPEG(
            to: url,
            exif: [:],
            tiff: [:],
            gps: [
                kCGImagePropertyGPSLatitude: 33.8688,
                kCGImagePropertyGPSLatitudeRef: "S",
                kCGImagePropertyGPSLongitude: 151.2093,
                kCGImagePropertyGPSLongitudeRef: "E",
                kCGImagePropertyGPSAltitude: 12.0,
                kCGImagePropertyGPSAltitudeRef: 1,
            ]
        )

        let metadata = await MetadataService.metadata(
            for: PhotoFile(url: url, kind: .jpeg, fileSize: nil)
        )
        #expect(metadata.latitude == -33.8688)
        #expect(metadata.longitude == 151.2093)
        #expect(metadata.altitude == -12.0)
    }

    private func videoFile(
        in root: URL,
        rotated: Bool = false,
        metadata: [AVMetadataIdentifier: String] = [:]
    ) async throws -> PhotoFile {
        let url = root.appendingPathComponent("clip.mov")
        try await TestSupport.writeVideo(at: url, rotated: rotated, metadata: metadata)
        return PhotoFile(url: url, kind: .video, fileSize: nil)
    }

    @Test func readsVideoMetadata() async throws {
        let root = try TestSupport.makeTemporaryDirectory("MetadataVideo")
        defer { TestSupport.remove(root) }
        let file = try await videoFile(in: root, rotated: true, metadata: [
            .quickTimeMetadataCreationDate: "2024-05-06T07:08:09+0200",
            .quickTimeMetadataMake: "TestMake",
            .quickTimeMetadataModel: "TestModel",
            .quickTimeMetadataLocationISO6709: "-33.8688+151.2093+012.000/",
        ])

        let metadata = await MetadataService.metadata(for: file)

        #expect(metadata.duration == 1)
        #expect(metadata.pixelWidth == 48)
        #expect(metadata.pixelHeight == 64)
        #expect(metadata.frameRate == 10)
        #expect(metadata.codec == "H.264")
        #expect(metadata.cameraMake == "TestMake")
        #expect(metadata.cameraModel == "TestModel")
        #expect(metadata.latitude == -33.8688)
        #expect(metadata.longitude == 151.2093)
        #expect(metadata.altitude == 12)
        let expected = try Date("2024-05-06T05:08:09Z", strategy: .iso8601)
        #expect(metadata.dateTaken == expected)
        #expect(await MetadataService.captureDate(for: file) == expected)
    }

    @Test func videoWithOnlyAHeaderTimeUsesTheModificationDate() async throws {
        let root = try TestSupport.makeTemporaryDirectory("MetadataVideoDate")
        defer { TestSupport.remove(root) }
        let file = try await videoFile(in: root)
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.url.path)

        #expect(await MetadataService.metadata(for: file).dateTaken == nil)
        #expect(await MetadataService.captureDate(for: file) == modified)
    }

    private func writeTestJPEG(
        to url: URL,
        exif: [CFString: Any],
        tiff: [CFString: Any],
        gps: [CFString: Any]
    ) throws {
        let width = 4
        let height = 3
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(red: 0.5, green: 0.25, blue: 0.75, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = context.makeImage()!

        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            Issue.record("Could not create JPEG destination")
            return
        }
        let properties: [CFString: Any] = [
            kCGImagePropertyExifDictionary: exif,
            kCGImagePropertyTIFFDictionary: tiff,
            kCGImagePropertyGPSDictionary: gps,
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
    }
}
