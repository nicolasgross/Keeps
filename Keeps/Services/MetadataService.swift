import Foundation
import ImageIO

/// Reads capture dates from photo files (EXIF DateTimeOriginal),
/// falling back to the file modification date.
nonisolated enum MetadataService {
    static func captureDate(for file: PhotoFile) async -> Date? {
        await Task.detached(priority: .utility) {
            dateSync(for: file)
        }.value
    }

    private static func dateSync(for file: PhotoFile) -> Date? {
        guard let source = CGImageSourceCreateWithURL(
            file.url as CFURL,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ) else {
            return fallbackDate(for: file)
        }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return fallbackDate(for: file)
        }
        if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
           let stamp = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
            if let date = formatter.date(from: stamp) {
                return date
            }
        }
        return fallbackDate(for: file)
    }

    private static func fallbackDate(for file: PhotoFile) -> Date? {
        try? file.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}
