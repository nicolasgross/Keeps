import Foundation
import ImageIO

/// EXIF and image properties read from a photo file.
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
}

/// Reads EXIF/image metadata and capture dates from photo files.
nonisolated enum MetadataService {
    static func captureDate(for file: PhotoFile) async -> Date? {
        await runInBackground(priority: .utility) {
            guard !Task.isCancelled else { return nil }
            let metadata = metadataSync(for: file)
            return metadata.dateTaken ?? fallbackDate(for: file)
        }
    }

    static func metadata(for file: PhotoFile) async -> PhotoMetadata {
        await runInBackground(priority: .utility) {
            guard !Task.isCancelled else { return PhotoMetadata() }
            return metadataSync(for: file)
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
