import Foundation

/// What to import for a shot (a RAW+JPEG pair, or a single file). “JPEG” in
/// the case names stands for the camera’s finished picture, JPEG or HEIF.
/// Videos are always imported, whatever the mode.
nonisolated enum ImportMode: String, CaseIterable, Identifiable, Codable {
    // Declaration order is the display order: JPEG, RAW, RAW+JPEG.
    case jpegOnly
    case rawOnly
    case both

    var id: String { rawValue }

    /// Name of the mode when it is not about particular shots.
    var displayName: String {
        switch self {
        case .both: "RAW+JPEG/HEIF"
        case .rawOnly: "RAW"
        case .jpegOnly: PhotoFile.finishedFormatsName
        }
    }

    /// Name of the mode for `shots`, saying JPEG or HEIF when all their
    /// finished pictures have the same format.
    func displayName(for shots: [Shot]) -> String {
        let names = Set(shots.compactMap { $0.jpeg?.formatName })
        guard names.count == 1, let name = names.first else { return displayName }
        return switch self {
        case .both: "RAW+\(name)"
        case .rawOnly: displayName
        case .jpegOnly: name
        }
    }

    /// Whether files of this kind should be imported under this mode.
    func wants(_ kind: PhotoFile.Kind) -> Bool {
        switch (self, kind) {
        case (_, .video), (.both, _), (.rawOnly, .raw), (.jpegOnly, .jpeg):
            true
        case (.rawOnly, .jpeg), (.jpegOnly, .raw):
            false
        }
    }
}

/// A single photo or video file found on the SD card.
nonisolated struct PhotoFile: Identifiable, Hashable {
    enum Kind: String, CaseIterable {
        // Declaration order is the display order: JPEG, RAW, video.
        /// The camera’s finished picture: JPEG or HEIF.
        case jpeg
        case raw
        case video

        var displayName: String {
            switch self {
            case .raw: "RAW"
            case .jpeg: "JPEG"
            case .video: "Video"
            }
        }
    }

    let url: URL
    let kind: Kind
    /// Size on disk in bytes, when available.
    let fileSize: Int64?
    /// Last modification date, when available. Tells apart different photos
    /// that reuse the same path and size, e.g. after reformatting a card.
    var modificationDate: Date? = nil

    var id: URL { url }

    /// File name without extension. RAW and JPEG of the same shot share it,
    /// e.g. P1000123.RW2 and P1000123.JPG.
    var baseName: String {
        url.deletingPathExtension().lastPathComponent
    }

    /// Human-readable file size, e.g. “24.3 MB”.
    var formattedSize: String? {
        fileSize?.formattedFileSize
    }

    /// Recognised camera RAW extensions mapped to a descriptive format name.
    static let rawFormats: [String: String] = [
        "3fr": "Hasselblad 3FR",
        "arw": "Sony ARW",
        "cr2": "Canon CR2",
        "cr3": "Canon CR3",
        "crw": "Canon CRW",
        "dcr": "Kodak DCR",
        "dng": "DNG",
        "erf": "Epson ERF",
        "fff": "Hasselblad FFF",
        "iiq": "Phase One IIQ",
        "kdc": "Kodak KDC",
        "mef": "Mamiya MEF",
        "mos": "Leaf MOS",
        "mrw": "Minolta MRW",
        "nef": "Nikon NEF",
        "nrw": "Nikon NRW",
        "orf": "Olympus ORF",
        "pef": "Pentax PEF",
        "raf": "Fujifilm RAF",
        "raw": "RAW",
        "rw2": "Panasonic RW2",
        "rwl": "Leica RWL",
        "sr2": "Sony SR2",
        "srf": "Sony SRF",
        "srw": "Samsung SRW",
        "x3f": "Sigma X3F",
    ]
    static let rawExtensions = Set(rawFormats.keys)
    static let jpegExtensions: Set<String> = ["jpg", "jpeg"]
    static let heifExtensions: Set<String> = ["heic", "heif", "hif"]
    static let photoExtensions = rawExtensions.union(jpegExtensions).union(heifExtensions)
    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]

    /// How texts that are not about one file name the finished pictures.
    static let finishedFormatsName = "JPEG or HEIF"

    /// Kind of a file with this extension, or nil when Keeps doesn't handle it.
    static func kind(forExtension pathExtension: String) -> Kind? {
        let ext = pathExtension.lowercased()
        if videoExtensions.contains(ext) { return .video }
        guard photoExtensions.contains(ext) else { return nil }
        return rawExtensions.contains(ext) ? .raw : .jpeg
    }

    /// Short format name of this file: “JPEG”, “HEIF”, “RAW” or “Video”.
    var formatName: String {
        kind == .jpeg && Self.heifExtensions.contains(url.pathExtension.lowercased())
            ? "HEIF"
            : kind.displayName
    }

    /// Human-readable name of the RAW format, e.g. “Canon CR3”.
    var rawFormatName: String? {
        guard kind == .raw else { return nil }
        return Self.rawFormats[url.pathExtension.lowercased()] ?? "RAW"
    }

    /// Exact format including extension, e.g. “Canon CR3 (.CR3)” or “JPEG (.JPG)”.
    var formatDisplayName: String {
        let ext = url.pathExtension.uppercased()
        let name = rawFormatName ?? formatName
        return ext.isEmpty ? name : "\(name) (.\(ext))"
    }
}

extension Int64 {
    /// Human-readable byte count for file sizes, e.g. “24.3 MB”.
    nonisolated var formattedFileSize: String {
        formatted(.byteCount(style: .file))
    }
}

/// Brief, non-modal feedback shown as a toast instead of an alert.
struct StatusNotice: Identifiable, Equatable, Sendable {
    enum Kind: Sendable {
        case success
        case cancellation
        case warning

        var systemImage: String {
            switch self {
            case .success: "checkmark.circle.fill"
            case .cancellation: "xmark.circle.fill"
            case .warning: "exclamationmark.triangle.fill"
            }
        }
    }

    let id = UUID()
    let message: String
    let kind: Kind
}

/// Gallery ordering.
nonisolated enum SortOrder: String, CaseIterable, Identifiable {
    case name
    case date

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .name: "Name"
        case .date: "Date"
        }
    }
}

/// Which shots the gallery shows.
nonisolated enum MediaFilter: String, CaseIterable, Identifiable {
    case all
    case photos
    case videos

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all: "Photos and Videos"
        case .photos: "Photos Only"
        case .videos: "Videos Only"
        }
    }

    func includes(_ shot: Shot) -> Bool {
        switch self {
        case .all: true
        case .photos: shot.video == nil
        case .videos: shot.video != nil
        }
    }
}

/// Which shots the gallery shows by their pick state.
nonisolated enum KeepFilter: String, CaseIterable, Identifiable {
    case all
    case kept
    case notKept

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all: "All"
        case .kept: "Kept"
        case .notKept: "Not Kept"
        }
    }

    func includes(_ shot: Shot, picks: Set<Shot.ID>) -> Bool {
        switch self {
        case .all: true
        case .kept: picks.contains(shot.id)
        case .notKept: !picks.contains(shot.id)
        }
    }
}

/// Which file to use for thumbnails when a shot has both JPEG (or HEIF) and RAW.
nonisolated enum ThumbnailFormat: String, CaseIterable, Identifiable {
    case jpeg
    case raw

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .jpeg: PhotoFile.finishedFormatsName
        case .raw: "RAW"
        }
    }
}

/// One captured shot: the JPEG (or HEIF) and/or RAW file(s) that share a base
/// name, or a single video.
/// The gallery shows one cell per shot; the viewer can switch variants.
nonisolated struct Shot: Identifiable, Hashable {
    /// Stable identity across locations: the same base name in two cards,
    /// or in two folders of one card, is two different shots.
    struct ID: Hashable {
        let source: URL
        /// Path of the folder that directly contains the files.
        let folder: String
        let baseName: String
        /// Empty for a normal shot; see `Shot.init`.
        let variant: String
    }

    /// Card or folder this shot was found in.
    let source: URL
    let baseName: String
    /// The camera’s finished picture: JPEG or HEIF.
    let jpeg: PhotoFile?
    let raw: PhotoFile?
    /// A video is a shot of its own, never paired with a photo.
    let video: PhotoFile?
    let id: ID

    /// - Parameter variant: Distinguishes additional shots when one folder
    ///   has several files of the same kind and base name (e.g. A.DNG and A.RW2).
    ///   A video always uses its file name, so it never shares a photo's id.
    init(
        source: URL,
        baseName: String,
        jpeg: PhotoFile?,
        raw: PhotoFile?,
        video: PhotoFile? = nil,
        variant: String = ""
    ) {
        self.source = source
        self.baseName = baseName
        self.jpeg = jpeg
        self.raw = raw
        self.video = video
        let folder = (jpeg ?? raw ?? video)?.url.deletingLastPathComponent() ?? source
        id = ID(
            source: source,
            folder: folder.path,
            baseName: baseName,
            variant: video?.url.lastPathComponent ?? variant
        )
    }

    var sourceName: String { source.lastPathComponent }

    var hasBoth: Bool { jpeg != nil && raw != nil }

    /// Short label for the formats present, e.g. “RAW+HEIF”, “RAW”, “JPEG” or “MP4”.
    var formatLabel: String {
        if let video { return video.url.pathExtension.uppercased() }
        if hasBoth { return ImportMode.both.displayName(for: [self]) }
        return thumbnailFile?.formatName ?? ""
    }

    /// Default file used for the thumbnail: JPEG or HEIF when available,
    /// otherwise RAW, or the video.
    var thumbnailFile: PhotoFile? { jpeg ?? raw ?? video }

    /// File used for the thumbnail under the chosen format preference,
    /// falling back to the other format when only one is present.
    func thumbnailFile(preferring format: ThumbnailFormat) -> PhotoFile? {
        switch format {
        case .jpeg: thumbnailFile
        case .raw: raw ?? thumbnailFile
        }
    }

    func file(kind: PhotoFile.Kind) -> PhotoFile? {
        switch kind {
        case .jpeg: jpeg
        case .raw: raw
        case .video: video
        }
    }

    /// Files present for this shot, JPEG first.
    var files: [PhotoFile] {
        [jpeg, raw, video].compactMap { $0 }
    }

    /// Compact file size line for the gallery cell, e.g. “24.1 MB + 8.2 MB”.
    /// Lists RAW before JPEG to match `formatLabel`.
    var fileSizeSummary: String? {
        let parts = [raw, jpeg, video].compactMap { $0?.formattedSize }
        return parts.isEmpty ? nil : parts.joined(separator: " + ")
    }

    /// Detailed per-file sizes, e.g. “RAW 24.1 MB · JPEG 8.2 MB”.
    var fileSizeDetails: String? {
        let parts = [raw, jpeg, video].compactMap { file -> String? in
            guard let file, let size = file.formattedSize else { return nil }
            return "\(file.formatName) \(size)"
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Import modes this shot can actually use, given the files present:
    /// a shot with only one format can only import that format. None for a video.
    var availableModes: [ImportMode] {
        if video != nil { return [] }
        if hasBoth { return ImportMode.allCases }
        return jpeg != nil ? [.jpegOnly] : [.rawOnly]
    }
}

extension Collection where Element == PhotoFile {
    /// Number of files and their total size, e.g. “3 files · 48 MB”.
    nonisolated var totalSummary: String {
        let size = compactMap(\.fileSize).reduce(Int64(0), +)
        return "\(count.counted("file")) · \(size.formattedFileSize)"
    }

    /// Number and total size per format, e.g. “2 RAWs (48 MB) · 1 video (1 GB)”.
    /// Formats without files are left out; nil when there are no files.
    nonisolated var formatSummary: String? {
        let formats = [("RAW", "RAW"), ("JPEG", "JPEG"), ("HEIF", "HEIF"), ("Video", "video")]
        let parts = formats.compactMap { format, noun -> String? in
            let files = filter { $0.formatName == format }
            guard !files.isEmpty else { return nil }
            let size = files.compactMap(\.fileSize).reduce(Int64(0), +)
            return "\(files.count.counted(noun)) (\(size.formattedFileSize))"
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

extension Collection where Element == Shot {
    /// E.g. “12 photos, 3 videos”, leaving out what there is none of.
    nonisolated var countSummary: String {
        let videos = count { $0.video != nil }
        let photos = self.count - videos
        var parts: [String] = []
        if photos > 0 || videos == 0 { parts.append(photos.counted("photo")) }
        if videos > 0 { parts.append(videos.counted("video")) }
        return parts.joined(separator: ", ")
    }
}

extension Int {
    /// The number with its noun, e.g. “1 photo” or “3 videos”.
    nonisolated func counted(_ noun: String) -> String {
        "\(self) \(noun)\(self == 1 ? "" : "s")"
    }
}
