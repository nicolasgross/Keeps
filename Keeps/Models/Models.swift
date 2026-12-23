import Foundation

/// What to import for a shot (a RAW+JPEG pair, or a single file).
nonisolated enum ImportMode: String, CaseIterable, Identifiable, Codable {
    // Declaration order is the display order: JPEG, RAW, RAW+JPEG.
    case jpegOnly
    case rawOnly
    case both

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .both: "RAW+JPEG"
        case .rawOnly: "RAW"
        case .jpegOnly: "JPEG"
        }
    }

    /// Whether files of this kind should be imported under this mode.
    func wants(_ kind: PhotoFile.Kind) -> Bool {
        switch (self, kind) {
        case (.both, _), (.rawOnly, .raw), (.jpegOnly, .jpeg):
            true
        case (.rawOnly, .jpeg), (.jpegOnly, .raw):
            false
        }
    }
}

/// A single image file found on the SD card.
nonisolated struct PhotoFile: Identifiable, Hashable {
    enum Kind: String, CaseIterable {
        // Declaration order is the display order: JPEG, RAW.
        case jpeg, raw

        var displayName: String {
            switch self {
            case .raw: "RAW"
            case .jpeg: "JPEG"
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
    static let photoExtensions = rawExtensions.union(jpegExtensions)

    /// Human-readable name of the RAW format, e.g. “Canon CR3”.
    var rawFormatName: String? {
        guard kind == .raw else { return nil }
        return Self.rawFormats[url.pathExtension.lowercased()] ?? "RAW"
    }

    /// Exact format including extension, e.g. “Canon CR3 (.CR3)” or “JPEG (.JPG)”.
    var formatDisplayName: String {
        let ext = url.pathExtension.uppercased()
        if let rawFormatName {
            return ext.isEmpty ? rawFormatName : "\(rawFormatName) (.\(ext))"
        }
        return ext.isEmpty ? "JPEG" : "JPEG (.\(ext))"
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

/// Which file to use for thumbnails when a shot has both JPEG and RAW.
nonisolated enum ThumbnailFormat: String, CaseIterable, Identifiable {
    case jpeg
    case raw

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .jpeg: "JPEG"
        case .raw: "RAW"
        }
    }
}

/// One captured shot: the JPEG and/or RAW file(s) that share a base name.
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
    let jpeg: PhotoFile?
    let raw: PhotoFile?
    let id: ID

    /// - Parameter variant: Distinguishes additional shots when one folder
    ///   has several files of the same kind and base name (e.g. A.DNG and A.RW2).
    init(source: URL, baseName: String, jpeg: PhotoFile?, raw: PhotoFile?, variant: String = "") {
        self.source = source
        self.baseName = baseName
        self.jpeg = jpeg
        self.raw = raw
        let folder = (jpeg ?? raw)?.url.deletingLastPathComponent() ?? source
        id = ID(source: source, folder: folder.path, baseName: baseName, variant: variant)
    }

    var sourceName: String { source.lastPathComponent }

    var hasBoth: Bool { jpeg != nil && raw != nil }

    /// Short label for the formats present, e.g. “RAW+JPEG”, “RAW” or “JPEG”.
    var formatLabel: String {
        if hasBoth { return "RAW+JPEG" }
        return raw != nil ? "RAW" : "JPEG"
    }

    /// Default file used for the thumbnail: JPEG when available, otherwise RAW.
    var thumbnailFile: PhotoFile? { jpeg ?? raw }

    /// File used for the thumbnail under the chosen format preference,
    /// falling back to the other format when only one is present.
    func thumbnailFile(preferring format: ThumbnailFormat) -> PhotoFile? {
        switch format {
        case .jpeg: jpeg ?? raw
        case .raw: raw ?? jpeg
        }
    }

    func file(kind: PhotoFile.Kind) -> PhotoFile? {
        kind == .jpeg ? jpeg : raw
    }

    /// Files present for this shot, JPEG first.
    var files: [PhotoFile] {
        [jpeg, raw].compactMap { $0 }
    }

    /// Compact file size line for the gallery cell, e.g. “24.1 MB + 8.2 MB”.
    /// Lists RAW before JPEG to match `formatLabel`.
    var fileSizeSummary: String? {
        let parts = [raw, jpeg].compactMap { $0?.formattedSize }
        return parts.isEmpty ? nil : parts.joined(separator: " + ")
    }

    /// Detailed per-file sizes, e.g. “RAW 24.1 MB · JPEG 8.2 MB”.
    var fileSizeDetails: String? {
        let parts = [raw, jpeg].compactMap { file -> String? in
            guard let file, let size = file.formattedSize else { return nil }
            return "\(file.kind.displayName) \(size)"
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Import modes this shot can actually use, given the files present:
    /// a shot with only one format can only import that format.
    var availableModes: [ImportMode] {
        if hasBoth { return ImportMode.allCases }
        return jpeg != nil ? [.jpegOnly] : [.rawOnly]
    }
}

extension Collection where Element == PhotoFile {
    /// Number and total size per format, e.g. “2 RAWs (48 MB) · 1 JPEG (8 MB)”.
    /// Formats without files are left out; nil when there are no files.
    nonisolated var formatSummary: String? {
        let parts = [PhotoFile.Kind.raw, .jpeg].compactMap { kind -> String? in
            let files = filter { $0.kind == kind }
            guard !files.isEmpty else { return nil }
            let size = files.compactMap(\.fileSize).reduce(Int64(0), +)
            return "\(files.count) \(kind.displayName)\(files.count == 1 ? "" : "s") (\(size.formattedFileSize))"
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
