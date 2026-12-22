import Foundation

/// What to import for a shot (a RAW+JPEG pair, or a single file).
enum ImportMode: String, CaseIterable, Identifiable, Codable {
    case both
    case rawOnly
    case jpegOnly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .both: "Both (RAW + JPEG)"
        case .rawOnly: "RAW only"
        case .jpegOnly: "JPEG only"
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
struct PhotoFile: Identifiable, Hashable {
    enum Kind: String {
        case raw, jpeg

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
}

extension Int64 {
    /// Human-readable byte count for file sizes, e.g. “24.3 MB”.
    var formattedFileSize: String {
        formatted(.byteCount(style: .file))
    }
}

/// Gallery ordering.
enum SortOrder: String, CaseIterable, Identifiable {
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

/// One captured shot: the JPEG and/or RAW file(s) that share a base name.
/// The gallery shows one cell per shot; the viewer can switch variants.
struct Shot: Identifiable, Hashable {
    /// Stable identity across locations: the same base name in two
    /// cards/folders is two different shots.
    struct ID: Hashable {
        let source: URL
        let baseName: String
    }

    /// Card or folder this shot was found in.
    let source: URL
    let baseName: String
    let jpeg: PhotoFile?
    let raw: PhotoFile?

    var id: ID { ID(source: source, baseName: baseName) }

    var sourceName: String { source.lastPathComponent }

    var hasBoth: Bool { jpeg != nil && raw != nil }

    /// File used for the thumbnail: JPEG when available, otherwise RAW.
    var thumbnailFile: PhotoFile? { jpeg ?? raw }

    func file(kind: PhotoFile.Kind) -> PhotoFile? {
        kind == .jpeg ? jpeg : raw
    }

    /// Files present for this shot, JPEG first.
    var files: [PhotoFile] {
        [jpeg, raw].compactMap { $0 }
    }

    /// Combined size of all files present, when known.
    var totalFileSize: Int64? {
        let sizes = files.compactMap(\.fileSize)
        guard !sizes.isEmpty else { return nil }
        return sizes.reduce(0, +)
    }

    /// Compact file size line for the gallery cell, e.g. “8.2 MB + 24.1 MB”.
    var fileSizeSummary: String? {
        let parts = files.compactMap(\.formattedSize)
        return parts.isEmpty ? nil : parts.joined(separator: " + ")
    }

    /// Detailed per-file sizes, e.g. “JPEG 8.2 MB · RAW 24.1 MB”.
    var fileSizeDetails: String? {
        let parts = files.compactMap { file in
            file.formattedSize.map { "\(file.kind.displayName) \($0)" }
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
