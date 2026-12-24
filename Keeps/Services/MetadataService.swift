import AVFoundation
import Foundation
import ImageIO

/// EXIF and image properties read from a photo file, or those of a video.
nonisolated struct PhotoMetadata: Sendable {
    var pixelWidth: Int?
    var pixelHeight: Int?
    var cameraMake: String?
    var cameraModel: String?
    var lensModel: String?
    var focalLength: Double?
    var focalLength35mm: Int?
    var fNumber: Double?
    var exposureTime: Double?
    var iso: Int?
    var exposureBias: Double?
    var dateTaken: Date?
    var software: String?
    var latitude: Double?
    var longitude: Double?
    var altitude: Double?
    /// Length of a video in seconds.
    var duration: Double?
    var frameRate: Double?
    var codec: String?
}

/// Reads metadata and capture dates from photo and video files.
nonisolated enum MetadataService {
    static func captureDate(for file: PhotoFile) async -> Date? {
        if file.kind == .video {
            let date = await videoCreationDate(of: AVURLAsset(url: file.url))
            return date ?? fallbackDate(for: file)
        }
        return await runInBackground(priority: .utility) {
            guard !Task.isCancelled else { return nil }
            let metadata = metadataSync(for: file)
            return metadata.dateTaken ?? fallbackDate(for: file)
        }
    }

    static func metadata(for file: PhotoFile) async -> PhotoMetadata {
        if file.kind == .video {
            return await videoMetadata(for: file.url)
        }
        return await runInBackground(priority: .utility) {
            guard !Task.isCancelled else { return PhotoMetadata() }
            return metadataSync(for: file)
        }
    }

    // MARK: Video

    private static func videoMetadata(for url: URL) async -> PhotoMetadata {
        let asset = AVURLAsset(url: url)
        var metadata = PhotoMetadata()
        if let duration = try? await asset.load(.duration), duration.isNumeric {
            metadata.duration = duration.seconds
        }
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let (size, transform, frameRate, formats) = try? await track.load(
               .naturalSize, .preferredTransform, .nominalFrameRate, .formatDescriptions
           ) {
            // A video held upright is stored sideways with a rotation.
            let rotated = size.applying(transform)
            metadata.pixelWidth = Int(abs(rotated.width).rounded())
            metadata.pixelHeight = Int(abs(rotated.height).rounded())
            metadata.frameRate = frameRate > 0 ? Double(frameRate) : nil
            metadata.codec = formats.first.map { codecName(CMFormatDescriptionGetMediaSubType($0)) }
        }

        let items = (try? await asset.load(.metadata)) ?? []
        func text(_ identifiers: AVMetadataIdentifier...) async -> String? {
            for identifier in identifiers {
                for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier) {
                    if let value = stringValue(try? await item.load(.stringValue)) { return value }
                }
            }
            return nil
        }
        metadata.cameraMake = await text(.quickTimeMetadataMake, .quickTimeUserDataMake)
        metadata.cameraModel = await text(.quickTimeMetadataModel, .quickTimeUserDataModel)
        if let location = await text(.quickTimeMetadataLocationISO6709, .quickTimeUserDataLocationISO6709) {
            apply(iso6709: location, to: &metadata)
        }
        metadata.dateTaken = await videoCreationDate(of: asset)
        return metadata
    }

    /// Only Apple's creation date item, which includes the time zone. The time
    /// in the MP4/QuickTime header is deliberately not used: cameras often write
    /// local time there labelled as UTC, which would sort videos hours off.
    private static func videoCreationDate(of asset: AVURLAsset) async -> Date? {
        let items = (try? await asset.load(.metadata)) ?? []
        guard let item = AVMetadataItem.metadataItems(
            from: items, filteredByIdentifier: .quickTimeMetadataCreationDate
        ).first else { return nil }
        return try? await item.load(.dateValue)
    }

    /// Reads a location like “+37.7749-122.4194+010.500/”.
    private static func apply(iso6709 location: String, to metadata: inout PhotoMetadata) {
        let values = location.matches(of: /[+-][0-9]+(\.[0-9]+)?/).compactMap { Double($0.output.0) }
        guard values.count >= 2 else { return }
        metadata.latitude = values[0]
        metadata.longitude = values[1]
        metadata.altitude = values.count > 2 ? values[2] : nil
    }

    /// Common name of a video codec, else its four-character code.
    private static func codecName(_ code: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }
        let fourCC = (String(bytes: bytes, encoding: .macOSRoman) ?? "")
            .trimmingCharacters(in: .whitespaces)
        return switch fourCC {
        case "avc1", "avc3": "H.264"
        case "hvc1", "hev1": "HEVC"
        case "apco", "apcs", "apcn", "apch", "ap4h", "ap4x": "Apple ProRes"
        case "jpeg", "mjpa", "mjpb": "Motion JPEG"
        default: fourCC
        }
    }

    private static func metadataSync(for file: PhotoFile) -> PhotoMetadata {
        guard let source = CGImageSourceCreateWithURL(
            file.url as CFURL,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ),
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return PhotoMetadata()
        }

        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let aux = properties[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] ?? [:]
        let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]

        var metadata = PhotoMetadata()
        metadata.pixelWidth = intValue(properties[kCGImagePropertyPixelWidth])
        metadata.pixelHeight = intValue(properties[kCGImagePropertyPixelHeight])
        metadata.cameraMake = stringValue(tiff[kCGImagePropertyTIFFMake])
        metadata.cameraModel = stringValue(tiff[kCGImagePropertyTIFFModel])
        metadata.lensModel = stringValue(exif[kCGImagePropertyExifLensModel])
            ?? stringValue(aux[kCGImagePropertyExifAuxLensModel])
        metadata.focalLength = doubleValue(exif[kCGImagePropertyExifFocalLength])
        metadata.focalLength35mm = intValue(exif[kCGImagePropertyExifFocalLenIn35mmFilm])
        metadata.fNumber = doubleValue(exif[kCGImagePropertyExifFNumber])
        metadata.exposureTime = doubleValue(exif[kCGImagePropertyExifExposureTime])
        metadata.iso = intValue(exif[kCGImagePropertyExifISOSpeedRatings])
        metadata.exposureBias = doubleValue(exif[kCGImagePropertyExifExposureBiasValue])
        metadata.software = stringValue(tiff[kCGImagePropertyTIFFSoftware])
        metadata.dateTaken = dateSync(from: exif[kCGImagePropertyExifDateTimeOriginal] as? String)
            ?? dateSync(from: exif[kCGImagePropertyExifDateTimeDigitized] as? String)
            ?? dateSync(from: tiff[kCGImagePropertyTIFFDateTime] as? String)

        if let latitude = doubleValue(gps[kCGImagePropertyGPSLatitude]) {
            let ref = (gps[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased()
            metadata.latitude = ref == "S" ? -abs(latitude) : abs(latitude)
        }
        if let longitude = doubleValue(gps[kCGImagePropertyGPSLongitude]) {
            let ref = (gps[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased()
            metadata.longitude = ref == "W" ? -abs(longitude) : abs(longitude)
        }
        if let altitude = doubleValue(gps[kCGImagePropertyGPSAltitude]) {
            let belowSeaLevel = intValue(gps[kCGImagePropertyGPSAltitudeRef]) == 1
            metadata.altitude = belowSeaLevel ? -abs(altitude) : altitude
        }
        return metadata
    }

    /// EXIF timestamps use a fixed POSIX format; reuse one formatter instead
    /// of creating one for every file when loading a card.
    private static let exifDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter
    }()

    private static func dateSync(from stamp: String?) -> Date? {
        guard let stamp else { return nil }
        return exifDateFormatter.date(from: stamp)
    }

    private static func fallbackDate(for file: PhotoFile) -> Date? {
        try? file.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let double = value as? Double { return double }
        if let int = value as? Int { return Double(int) }
        return nil
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let int = value as? Int { return int }
        if let array = value as? [NSNumber] { return array.first?.intValue }
        if let array = value as? [Any], let first = array.first { return intValue(first) }
        return nil
    }

    private static func stringValue(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
