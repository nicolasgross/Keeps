import AppKit
import AVFoundation
import CryptoKit
import ImageIO
import IOSurface
import UniformTypeIdentifiers

/// Generates and caches thumbnails and large previews for card photos and videos.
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

    private static let cacheRoot = KeepsStore.supportDirectory
        .appendingPathComponent("Thumbnails", isDirectory: true)

    /// Previous app name's cache location, removed when clearing the cache.
    private static let legacyCacheRoot: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("LumixCardImporter/Thumbnails", isDirectory: true)
    }()

    /// Caps for the on-disk thumbnail/preview cache.
    private static let maxDiskCacheBytes: Int64 = 512 * 1024 * 1024
    private static let maxCacheAge: TimeInterval = 30 * 24 * 60 * 60
    private static let maintenanceInterval: TimeInterval = 300
    private static let maintenanceLock = NSLock()
    private static var lastMaintenance = Date.distantPast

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

    /// The photo in its full resolution. Not cached, as it can take hundreds
    /// of megabytes: the viewer keeps it only as long as it needs it.
    static func fullSizeSurface(for file: PhotoFile) async -> IOSurface? {
        await runInBackground(priority: Task.currentPriority) {
            guard !Task.isCancelled,
                  let image = decode(file: file, maxPixelSize: maxSurfaceSize),
                  !Task.isCancelled else { return nil }
            return surface(from: image)
        }
    }

    /// The largest texture Macs can draw. Only panoramas are larger.
    private static let maxSurfaceSize = 16384

    private static func surface(from image: CGImage) -> IOSurface? {
        // Grayscale pictures, for example, need another color space.
        guard let colorSpace = image.colorSpace?.model == .rgb
                ? image.colorSpace : CGColorSpace(name: CGColorSpace.sRGB),
              let surface = IOSurface(properties: [
                  .width: image.width,
                  .height: image.height,
                  .bytesPerElement: 4,
                  .pixelFormat: kCVPixelFormatType_32BGRA,
              ]) else { return nil }
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        guard let context = CGContext(
            data: surface.baseAddress,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: surface.bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        if let properties = colorSpace.copyPropertyList() {
            IOSurfaceSetValue(surface, kIOSurfaceColorSpace, properties)
        }
        return surface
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

    /// Current size of the on-disk preview cache in bytes.
    static func diskCacheSize() async -> Int64 {
        await Task.detached(priority: .utility) {
            computeDiskCacheSize()
        }.value
    }

    /// Removes all in-memory and on-disk cached thumbnails/previews.
    static func clearCache() async {
        thumbnailCache.removeAllObjects()
        largePreviewCache.removeAllObjects()
        await Task.detached(priority: .userInitiated) {
            let fileManager = FileManager.default
            try? fileManager.removeItem(at: cacheRoot)
            try? fileManager.removeItem(at: legacyCacheRoot)
        }.value
    }

    /// Runs cache eviction at most once every few minutes. Safe to call often.
    static func maintainCacheIfNeeded() {
        maintenanceLock.lock()
        let now = Date()
        let shouldRun = now.timeIntervalSince(lastMaintenance) >= maintenanceInterval
        if shouldRun {
            lastMaintenance = now
        }
        maintenanceLock.unlock()
        guard shouldRun else { return }
        Task.detached(priority: .utility) {
            enforceCacheLimits()
        }
    }

    private static func computeDiskCacheSize() -> Int64 {
        let keys: Set<URLResourceKey> = [.fileSizeKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: cacheRoot,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        return urls.reduce(Int64(0)) { total, url in
            let size = (try? url.resourceValues(forKeys: keys))?.fileSize ?? 0
            return total + Int64(size)
        }
    }

    /// Deletes cache files older than `maxCacheAge`, then trims the oldest
    /// files until the cache fits under `maxDiskCacheBytes`.
    private static func enforceCacheLimits() {
        let fileManager = FileManager.default
        // Drop the legacy app-name cache once the new location is in use.
        try? fileManager.removeItem(at: legacyCacheRoot)
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        guard let urls = try? fileManager.contentsOfDirectory(
            at: cacheRoot,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else { return }

        let now = Date()
        var entries: [(url: URL, size: Int64, modified: Date)] = []
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: keys) else { continue }
            let modified = values.contentModificationDate ?? .distantPast
            if now.timeIntervalSince(modified) > maxCacheAge {
                try? fileManager.removeItem(at: url)
                continue
            }
            entries.append((url, Int64(values.fileSize ?? 0), modified))
        }

        var total = entries.reduce(Int64(0)) { $0 + $1.size }
        guard total > maxDiskCacheBytes else { return }

        entries.sort { $0.modified < $1.modified }
        let target = maxDiskCacheBytes * 4 / 5
        for entry in entries where total > target {
            try? fileManager.removeItem(at: entry.url)
            total -= entry.size
        }
    }

    private static func cache(for kind: CacheKind) -> NSCache<NSString, NSImage> {
        switch kind {
        case .thumbnail: thumbnailCache
        case .largePreview: largePreviewCache
        }
    }

    static func cacheKey(for file: PhotoFile, cacheName: String) -> String {
        // Cache key includes file size and modification date so a reformatted
        // card can't serve stale images. Size alone is not enough: uncompressed
        // RAW files from one camera are often all exactly the same size.
        // The path is digested because the whole key is a file name, which is
        // limited to 255 bytes.
        // NOTE: not using hashValue — Swift's hasher is seeded per process,
        // so it would miss the cache on every launch.
        let size: Int64
        if let knownSize = file.fileSize {
            size = knownSize
        } else {
            size = Int64((try? file.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        let pathDigest = SHA256.hash(data: Data(file.url.path.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        let modified = file.modificationDate
            ?? (try? file.url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let stamp = Int64((modified?.timeIntervalSince1970 ?? 0) * 1000)
        return "\(cacheName)-\(pathDigest)-\(size)-\(stamp)"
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

            let loaded: NSImage? = if file.kind == .video {
                await loadVideoImage(file: file, kind: kind, cacheURL: cacheURL)
            } else {
                await runInBackground(priority: Task.currentPriority) {
                    // Scrolled out of view while queued: don't decode at all.
                    guard !Task.isCancelled else { return nil }
                    return loadImage(file: file, kind: kind, cacheURL: cacheURL)
                }
            }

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
            return image(from: cached)
        }

        // Developing a whole RAW file for each thumbnail is slow and takes
        // gigabytes of memory.
        let stored = kind == .thumbnail && file.kind == .raw
            ? storedPreview(in: file, pixelSize: kind.maxPixelSize) : nil
        guard let decoded = stored ?? decode(file: file, maxPixelSize: kind.maxPixelSize) else {
            return nil
        }
        writeJPEG(decoded, to: cacheURL)
        return image(from: decoded)
    }

    /// Like `loadImage`, with a frame from the start of a video as its picture.
    /// Frames are decoded asynchronously, so no thread waits for them.
    private static func loadVideoImage(file: PhotoFile, kind: CacheKind, cacheURL: URL) async -> NSImage? {
        let cached = await runInBackground(priority: Task.currentPriority) {
            decodeImage(at: cacheURL)
        }
        if let cached {
            return image(from: cached)
        }

        guard !Task.isCancelled,
              let frame = await videoFrame(at: file.url, maxPixelSize: kind.maxPixelSize) else {
            return nil
        }
        await runInBackground(priority: Task.currentPriority) {
            writeJPEG(frame, to: cacheURL)
        }
        return image(from: frame)
    }

    static func videoFrame(at url: URL, maxPixelSize: Int) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
        return await withTaskCancellationHandler {
            try? await generator.image(at: .zero).image
        } onCancel: {
            generator.cancelAllCGImageGeneration()
        }
    }

    private static func image(from cgImage: CGImage) -> NSImage {
        NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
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
            maintainCacheIfNeeded()
        } catch {
            // Cache write failures are non-fatal; the decoded image is still returned.
        }
    }

    static func decode(file: PhotoFile, maxPixelSize: Int) -> CGImage? {
        // Try native decoding first — macOS ImageIO supports JPEG and,
        // via CoreRAW, many camera RAW formats.
        if let source = CGImageSourceCreateWithURL(file.url as CFURL, nil),
           let cgImage = downsample(source, maxPixelSize: maxPixelSize, fromFullImage: true) {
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
        return downsample(source, maxPixelSize: maxPixelSize, fromFullImage: true)
    }

    /// The preview the camera stored in a file, scaled down to `pixelSize`, or
    /// nil if there is none of at least that size.
    static func storedPreview(in file: PhotoFile, pixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file.url as CFURL, nil),
              let preview = downsample(source, maxPixelSize: pixelSize, fromFullImage: false),
              max(preview.width, preview.height) >= pixelSize else { return nil }
        return preview
    }

    private static func downsample(_ source: CGImageSource, maxPixelSize: Int, fromFullImage: Bool) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: fromFullImage,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }

    /// Writes the largest JPEG embedded in a RAW file to a temporary file.
    /// RAW containers such as CR3, NEF, ARW and RAF often carry several (a tiny
    /// EXIF thumbnail plus a full-size preview), so the largest is best.
    private static func extractEmbeddedJPEG(from url: URL) -> URL? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let range = largestEmbeddedJPEG(in: data) else { return nil }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("raw-preview-\(UUID().uuidString).jpg")
        do {
            try data.subdata(in: range).write(to: tempURL)
            return tempURL
        } catch {
            return nil
        }
    }

    /// Byte range of the largest displayable JPEG inside `data`.
    static func largestEmbeddedJPEG(in data: Data) -> Range<Int>? {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var best: Range<Int>?
            var index = 0
            while index + 2 < bytes.count {
                // A JPEG starts with SOI (FFD8) followed by another marker.
                guard bytes[index] == 0xFF, bytes[index + 1] == 0xD8, bytes[index + 2] == 0xFF,
                      let jpeg = parseJPEG(bytes, from: index) else {
                    index += 1
                    continue
                }
                let range = index..<jpeg.end
                if jpeg.isDisplayable, range.count > (best?.count ?? 0) {
                    best = range
                }
                index = jpeg.end
            }
            return best
        }
    }

    /// Walks the segments of the JPEG at `start` to find its real end. Skipping
    /// segments by length matters: a preview's EXIF segment can contain a whole
    /// thumbnail JPEG, whose end marker is not the end of the preview.
    private static func parseJPEG(
        _ bytes: UnsafeRawBufferPointer,
        from start: Int
    ) -> (end: Int, isDisplayable: Bool)? {
        var index = start + 2
        var isDisplayable = false
        while index + 1 < bytes.count {
            guard bytes[index] == 0xFF else { return nil }
            let marker = bytes[index + 1]
            switch marker {
            case 0xFF: // Fill byte before a marker.
                index += 1
                continue
            case 0xD9: // End of image.
                return (index + 2, isDisplayable)
            case 0xC0...0xFE where !(0xD0...0xD8).contains(marker):
                break
            default:
                return nil
            }
            // Baseline and progressive only. RAW sensor data is often stored
            // as lossless JPEG (C3), which is large but not a viewable preview.
            if (0xC0...0xC2).contains(marker) {
                isDisplayable = true
            }
            guard index + 3 < bytes.count else { return nil }
            let length = Int(bytes[index + 2]) << 8 | Int(bytes[index + 3])
            guard length >= 2 else { return nil }
            index += 2 + length

            if marker == 0xDA {
                // Compressed data follows a scan header. It ends at the next
                // marker other than an escaped FF (00) or a restart (D0–D7).
                while index + 1 < bytes.count,
                      bytes[index] != 0xFF
                        || bytes[index + 1] == 0x00
                        || (0xD0...0xD7).contains(bytes[index + 1]) {
                    index += 1
                }
            }
        }
        return nil
    }
}

/// Coalesces concurrent requests for the same image so a prefetch and the
/// viewer never decode the same file twice. A load is cancelled once every
/// caller waiting for it has been cancelled.
actor PreviewLoader {
    private final class Load {
        let task: Task<NSImage?, Never>
        var waiters = 0

        init(task: Task<NSImage?, Never>) {
            self.task = task
        }
    }

    private var inFlight: [String: Load] = [:]

    func load(
        key: String,
        priority: TaskPriority,
        operation: @escaping @Sendable () async -> NSImage?
    ) async -> NSImage? {
        let load = inFlight[key] ?? Load(task: Task(priority: priority) { await operation() })
        inFlight[key] = load
        load.waiters += 1

        let task = load.task
        let id = ObjectIdentifier(load)
        let image = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { await self.abandon(key: key, id: id) }
        }
        if inFlight[key] === load {
            inFlight[key] = nil
        }
        return image
    }

    private func abandon(key: String, id: ObjectIdentifier) {
        guard let load = inFlight[key], ObjectIdentifier(load) == id else { return }
        load.waiters -= 1
        guard load.waiters == 0 else { return }
        // Forget it right away, so a new request starts a fresh load instead
        // of joining this cancelled one.
        inFlight[key] = nil
        load.task.cancel()
    }
}
