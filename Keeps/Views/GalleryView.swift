import SwiftUI

/// Grid of all shots on the card (one cell per JPEG+RAW shot) with
/// name, capture date and pick badges.
struct GalleryView: View {
    let model: GalleryModel
    @State private var viewerIndex: Int?

    /// Thumbnail cell width in points, set by the thumbnail-size setting.
    private var thumbnailWidth: CGFloat {
        CGFloat(model.thumbnailSize)
    }

    /// Cell height keeps the 3:2 photo aspect ratio of the original layout.
    private var thumbnailHeight: CGFloat {
        thumbnailWidth * (2.0 / 3.0)
    }

    var body: some View {
        Group {
            if model.sortedShots.isEmpty {
                ContentUnavailableView(
                    "No Pictures Found",
                    systemImage: "photo.on.rectangle.angled",
                    description: Text(emptyDescription)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                gallery
            }
        }
        .overlay {
            if model.isImporting {
                importOverlay
            }
        }
    }

    private var emptyDescription: String {
        let location = model.selectedVolume?.lastPathComponent ?? "this location"
        return "No supported JPEG or RAW photos were found in “\(location)”."
    }

    private var gallery: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: thumbnailWidth))], spacing: 12) {
                ForEach(Array(model.sortedShots.enumerated()), id: \.element.id) { index, shot in
                    ZStack(alignment: .topTrailing) {
                        GalleryCell(
                            shot: shot,
                            isPicked: model.isPicked(shot),
                            isOverridden: model.modeOverrides[shot.id] != nil,
                            date: model.shotDates[shot.id],
                            width: thumbnailWidth
                        )
                        .onTapGesture {
                            viewerIndex = index
                        }

                        Button {
                            model.togglePick(shot)
                        } label: {
                            Image(systemName: model.isPicked(shot) ? "heart.fill" : "heart")
                                .foregroundStyle(
                                    model.isPicked(shot) ? Color.red : Color.secondary
                                )
                                .padding(6)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help(model.isPicked(shot) ? "Remove pick" : "Pick")
                        .accessibilityLabel(model.isPicked(shot) ? "Remove pick" : "Pick")
                        .padding(6)
                    }
                    .contextMenu {
                        Button("Show in Finder") {
                            PhotoFileActions.showInFinder(shot.files)
                        }
                        Button(shot.hasBoth ? "Copy File Paths" : "Copy File Path") {
                            PhotoFileActions.copyPaths(shot.files)
                        }
                    }
                    .help(shot.files.map(\.url.path).joined(separator: "\n"))
                }
            }
            .padding(8)
        }
        .overlay {
            if let index = viewerIndex, index < model.sortedShots.count {
                FullScreenViewer(
                    model: model,
                    shots: model.sortedShots,
                    index: Binding(
                        get: { viewerIndex ?? 0 },
                        set: { viewerIndex = $0 }
                    ),
                    onClose: { viewerIndex = nil }
                )
            }
        }
    }

    private var importOverlay: some View {
        VStack(spacing: 12) {
            ProgressView(value: Double(model.importCompleted), total: Double(max(model.importTotal, 1)))
                .frame(width: 240)
            Text("Importing \(model.importCompleted) of \(model.importTotal)…")
                .font(.callout)
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// One merged cell per shot: JPEG-preferred thumbnail, kind badge,
/// pick heart, name and capture date.
private struct GalleryCell: View {
    let shot: Shot
    let isPicked: Bool
    let isOverridden: Bool
    let date: Date?
    /// Cell width in points; height follows a 3:2 photo aspect ratio.
    let width: CGFloat

    private var height: CGFloat { width * (2.0 / 3.0) }

    private var kindLabel: String {
        if shot.hasBoth { return "RAW+JPEG" }
        return shot.raw != nil ? "RAW" : "JPEG"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topLeading) {
                if let file = shot.thumbnailFile {
                    ThumbnailView(file: file)
                        .frame(width: width, height: height)
                } else {
                    Rectangle()
                        .fill(.quaternary)
                        .frame(width: width, height: height)
                }

                Text(kindLabel)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.6), in: Capsule())
                    .foregroundStyle(.white)
                    .padding(6)
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .bottomTrailing) {
                if isOverridden {
                    Image(systemName: "slider.horizontal.3")
                        .font(.caption2)
                        .padding(4)
                        .background(.black.opacity(0.6), in: Circle())
                        .foregroundStyle(.white)
                        .padding(6)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isPicked ? Color.red : Color.clear, lineWidth: 2)
            }

            // Image name, capture date and file size.
            Text(shot.baseName)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)
            if let date {
                Text(date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if let sizeSummary = shot.fileSizeSummary {
                Text(sizeSummary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .help(shot.fileSizeDetails ?? sizeSummary)
            }
        }
        .frame(width: width)
    }
}

/// Loads a cached thumbnail asynchronously.
struct ThumbnailView: View {
    let file: PhotoFile
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Rectangle()
                    .fill(.quaternary)
                    .overlay { ProgressView().controlSize(.small) }
            }
        }
        .task(id: file) {
            image = await ThumbnailService.thumbnail(for: file)
        }
    }
}
