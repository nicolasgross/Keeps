import SwiftUI
import AppKit

/// Loads a cached thumbnail asynchronously.
struct ThumbnailView: View {
    let file: PhotoFile
    @State private var image: NSImage?
    @State private var didFail = false

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .overlay {
                        if file.kind == .video {
                            Image(systemName: "play.circle.fill")
                                .font(.title)
                                .foregroundStyle(.white, .black.opacity(0.6))
                                .accessibilityHidden(true)
                        }
                    }
            } else {
                Rectangle()
                    .fill(.quaternary)
                    .overlay {
                        if didFail {
                            Image(systemName: file.kind == .video ? "video.slash" : "photo.badge.exclamationmark")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                                .help("No preview available for this \(file.kind == .video ? "video" : "photo")")
                                .accessibilityLabel("No preview available")
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
            }
        }
        .task(id: file) {
            didFail = false
            let loaded = await ThumbnailService.thumbnail(for: file)
            guard !Task.isCancelled else { return }
            image = loaded
            didFail = loaded == nil
        }
    }
}

/// Rounded 3:2 thumbnail with a format badge and a placeholder fallback.
struct ShotThumbnailView: View {
    let shot: Shot
    let thumbnailFormat: ThumbnailFormat
    /// Width in points; height follows the 3:2 photo aspect ratio.
    let width: CGFloat

    private var height: CGFloat { width * (2.0 / 3.0) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let file = shot.thumbnailFile(preferring: thumbnailFormat) {
                ThumbnailView(file: file)
                    .frame(width: width, height: height)
            } else {
                Rectangle()
                    .fill(.quaternary)
                    .frame(width: width, height: height)
            }

            FormatBadge(label: shot.formatLabel)
                .padding(6)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

/// Small capsule showing which formats exist for a shot.
struct FormatBadge: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(.black.opacity(0.6), in: Capsule())
            .foregroundStyle(.white)
    }
}

/// Heart button overlaid on a thumbnail; picked state controls its symbol.
struct PickButton: View {
    let isPicked: Bool
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isPicked ? "heart.fill" : "heart")
                .foregroundStyle(isPicked ? Color.red : Color.secondary)
                .padding(6)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .padding(6)
    }
}

/// Shared context-menu actions for a shot's files. Kept as a ViewBuilder
/// function so the buttons are inlined into SwiftUI menu containers.
@ViewBuilder
func shotFileMenuItems(for shot: Shot) -> some View {
    Button("Show in Finder") {
        PhotoFileActions.showInFinder(shot.files)
    }
    Button(shot.hasBoth ? "Copy File Paths" : "Copy File Path") {
        PhotoFileActions.copyPaths(shot.files)
    }
}
