import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Generates and caches thumbnails and large previews for card photos.
/// Decoding happens off the main actor; results are cached in memory and
/// on disk so re-opening or browsing a card is fast.
nonisolated enum ThumbnailService {
    private enum CacheKind {
        case thumbnail
        case largePreview

        var cacheName: String {
            switch self {
            case .thumbnail: "thumb"
            case .largePreview: "large"
            }
        }

        var maxPixelSize: Int {
            switch self {
            case .thumbnail: 480
            case .largePreview: 2560
            }
        }
    }

    private static let cacheRoot: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("LumixCardImporter/Thumbnails", isDirectory: true)
    }()

    /// Keeps gallery thumbnails in their own cache so full-screen previews
    /// don't evict the grid's images.
    private static let thumbnailCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 400
        cache.totalCostLimit = 128 * 1024 * 1024
        return cache
    }()

    /// Keeps recently viewed full-screen previews in memory so navigation
    /// is instant and doesn't need to re-read or re-decode from disk.
    private static let largePreviewCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 12
        cache.totalCostLimit = 256 * 1024 * 1024
        return cache
    }()

    private static let loader = PreviewLoader()

    /// Cached thumbnail suitable for the gallery grid.
    static func thumbnail(for file: PhotoFile) async -> NSImage? {
        await image(for: file, kind: .thumbnail)
    }

    /// Larger preview for the full-screen viewer.
    static func largePreview(for file: PhotoFile) async -> NSImage? {
        await image(for: file, kind: .largePreview)
    }

    /// Returns an already-decoded full-screen preview synchronously, if cached.
    static func cachedLargePreview(for file: PhotoFile) -> NSImage? {
        let key = cacheKey(for: file, cacheName: CacheKind.largePreview.cacheName)
        return largePreviewCache.object(forKey: key as NSString)
    }

    /// Warms the preview cache for an adjacent shot without blocking the UI.
    static func prefetchLargePreview(for file: PhotoFile) {
        let key = cacheKey(for: file, cacheName: CacheKind.largePreview.cacheName)
        if largePreviewCache.object(forKey: key as NSString) != nil { return }
        Task(priority: .utility) {
            _ = await largePreview(for: file)
        }
    }

    private static func cache(for kind: CacheKind) -> NSCache<NSString, NSImage> {
        switch kind {
        case .thumbnail: thumbnailCache
        case .largePreview: largePreviewCache
        }
    }

    private static func cacheKey(for file: PhotoFile, cacheName: String) -> String {
        // Cache key includes file size so a reformatted card can't serve stale images.
        // NOTE: not using hashValue — Swift's hasher is seeded per process,
        // so it would miss the cache on every launch.
        let size: Int64
        if let knownSize = file.fileSize {
            size = knownSize
        } else {
            size = Int64((try? file.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        let stableName = file.url.path.replacingOccurrences(of: "/", with: "_")
        return "\(cacheName)-\(stableName)-\(size)"
    }

    private static func image(for file: PhotoFile, kind: CacheKind) async -> NSImage? {
        let key = cacheKey(for: file, cacheName: kind.cacheName)
        let memory = cache(for: kind)

        if let cached = memory.object(forKey: key as NSString) {
            return cached
        }

        let cacheURL = cacheRoot.appendingPathComponent("\(key).jpg")
        return await loader.load(key: "\(kind.cacheName)-\(key)", priority: Task.currentPriority) {
            // Another caller may have finished loading while we were waiting.
            let cache = cache(for: kind)
            if let cached = cache.object(forKey: key as NSString) {
                return cached
            }

            let loaded: NSImage? = await Task.detached(priority: Task.currentPriority) {
                loadImage(file: file, kind: kind, cacheURL: cacheURL)
            }.value

            if let loaded {
                cache.setObject(loaded, forKey: key as NSString, cost: memoryCost(for: loaded))
            }
            return loaded
        }
    }

    /// Loads the disk cache if present; otherwise decodes the original and
    /// writes the downsampled preview to disk. Runs off the main actor.
    private static func loadImage(file: PhotoFile, kind: CacheKind, cacheURL: URL) -> NSImage? {
        if let cached = decodeImage(at: cacheURL) {
            return NSImage(
                cgImage: cached,
                size: NSSize(width: cached.width, height: cached.height)
            )
        }

        guard let decoded = decode(file: file, maxPixelSize: kind.maxPixelSize) else {
            return nil
        }
        writeJPEG(decoded, to: cacheURL)
        return NSImage(
            cgImage: decoded,
            size: NSSize(width: decoded.width, height: decoded.height)
        )
    }

    private static func decodeImage(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }

    private static func memoryCost(for image: NSImage) -> Int {
        if let rep = image.representations.first {
            return max(rep.pixelsWide * rep.pixelsHigh * 4, 1)
        }
        return max(Int(image.size.width * image.size.height) * 4, 1)
    }

    /// Writes the decoded image directly as JPEG via ImageIO, avoiding the
    /// expensive NSImage → TIFF → bitmap round-trip.
    private static func writeJPEG(_ image: CGImage, to url: URL) {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else { return }

        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.85,
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return }

        do {
            try FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
            try (data as Data).write(to: url, options: .atomic)
        } catch {
            // Cache write failures are non-fatal; the decoded image is still returned.
        }
    }

    private static func decode(file: PhotoFile, maxPixelSize: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]

        // Try native decoding first — macOS ImageIO supports JPEG and,
        // via CoreRAW, many camera RAW formats.
        if let source = CGImageSourceCreateWithURL(file.url as CFURL, nil),
           let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return cgImage
        }

        // Fallback for RAW: extract the embedded JPEG preview from the file.
        guard file.kind == .raw, let embedded = extractEmbeddedJPEG(from: file.url) else {
            return nil
        }
        defer { try? FileManager.default.removeItem(at: embedded) }
        guard let source = CGImageSourceCreateWithURL(embedded as CFURL, nil) else {
            return nil
        }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Scans a RAW file for embedded JPEGs (SOI FFD8 … EOI FFD9) and writes
    /// the largest preview to a temporary file. RAW containers such as CR3,
    /// NEF, ARW and RAF often carry several JPEGs (a tiny EXIF thumbnail plus
    /// a full-size preview), so picking the largest gives the best fallback.
    private static func extractEmbeddedJPEG(from url: URL) -> URL? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        let bytes = [UInt8](data)

        var bestRange: Range<Int>?
        var searchFrom = 0
        while let start = findMarker(bytes, searchFrom, 0xFF, 0xD8) {
            // A real JPEG starts with SOI followed by another marker (0xFF).
            guard start + 2 < bytes.count, bytes[start + 2] == 0xFF else {
                searchFrom = start + 1
                continue
            }
            guard let end = findMarker(bytes, start + 2, 0xFF, 0xD9) else { break }
            let range = start..<(end + 2)
            if bestRange == nil || range.count > bestRange!.count {
                bestRange = range
            }
            searchFrom = end + 2
        }

        guard let bestRange else { return nil }
        let jpegData = data.subdata(in: bestRange)
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("raw-preview-\(UUID().uuidString).jpg")
        do {
            try jpegData.write(to: tempURL)
            return tempURL
        } catch {
            return nil
        }
    }

    private static func findMarker(_ bytes: [UInt8], _ from: Int, _ marker1: UInt8, _ marker2: UInt8 = 0) -> Int? {
        var i = max(from, 0)
        while i + 1 < bytes.count {
            if bytes[i] == marker1 && (marker2 == 0 || bytes[i + 1] == marker2) { return i }
            i += 1
        }
        return nil
    }
}

/// Coalesces concurrent requests for the same image so a prefetch and the
/// viewer never decode the same file twice.
private actor PreviewLoader {
    private var inFlight: [String: Task<NSImage?, Never>] = [:]

    func load(
        key: String,
        priority: TaskPriority,
        operation: @escaping @Sendable () async -> NSImage?
    ) async -> NSImage? {
        if let existing = inFlight[key] {
            return await existing.value
        }

        let task = Task<NSImage?, Never>(priority: priority) {
            await operation()
        }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        return image
    }
}
