import SwiftUI

/// Overview of every picked shot across all cards and folders, with
/// per-file sizes and a summary of what will be imported.
struct SelectedPhotosView: View {
    let model: GalleryModel
    @State private var showClearConfirmation = false
    @State private var viewerShots: [Shot] = []
    @State private var viewerIndex: Int?

    /// Card width matches the gallery thumbnail width for the same slider
    /// setting, so thumbnails scale identically in both views.
    private var cardWidth: CGFloat {
        CGFloat(model.thumbnailSize)
    }

    var body: some View {
        let shots = model.pickedShotList
        let filesToImport = model.filesToImport(from: shots)
        VStack(spacing: 0) {
            header(shots: shots)
            Divider()
            content(shots: shots)
            Divider()
            footer(shots: shots, filesToImport: filesToImport)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if model.isImporting {
                ImportProgressOverlay(model: model)
            } else if model.isExporting {
                TransferProgressOverlay(
                    title: "Exporting \(model.exportCompleted) of \(model.exportTotal)…",
                    progress: .determinate(
                        completed: model.exportCompleted,
                        total: model.exportTotal
                    ),
                    cancelHelp: "Stop exporting before the next file",
                    onCancel: { model.cancelExport() }
                )
            }
        }
        .overlay {
            if let index = viewerIndex, viewerShots.indices.contains(index) {
                FullScreenViewer(
                    model: model,
                    shots: viewerShots,
                    index: Binding(
                        get: { viewerIndex ?? 0 },
                        set: { viewerIndex = $0 }
                    ),
                    onClose: { viewerIndex = nil }
                )
            }
        }
        .alert("Clear Selected Photos?", isPresented: $showClearConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Clear All", role: .destructive) {
                model.clearPicks()
            }
        } message: {
            Text("Remove all \(shots.count) selected photos from the selection? Nothing on your cards or folders will be deleted.")
        }
        .alert(exportReport.title, isPresented: Binding(
            get: { model.exportResult != nil },
            set: { isPresented in
                if !isPresented {
                    model.exportResult = nil
                }
            }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportReport.message)
        }
    }

    private func openViewer(shots: [Shot], at index: Int) {
        guard shots.indices.contains(index) else { return }
        viewerShots = shots
        viewerIndex = index
    }

    private var exportReport: TransferReport {
        guard let result = model.exportResult else {
            return TransferReport(title: "", message: "")
        }
        return TransferReportFormatter.exportReport(result)
    }

    // MARK: Header

    private func header(shots: [Shot]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Selected Photos")
                .font(.title2.weight(.semibold))
            Text(summaryText(for: shots))
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    private func summaryText(for shots: [Shot]) -> String {
        guard !shots.isEmpty else {
            return "No photos selected"
        }
        let photoWord = shots.count == 1 ? "photo" : "photos"
        let locationCount = Set(shots.map(\.source)).count
        let locationWord = locationCount == 1 ? "location" : "locations"
        return "\(shots.count) \(photoWord) from \(locationCount) \(locationWord)"
    }

    // MARK: Content

    @ViewBuilder
    private func content(shots: [Shot]) -> some View {
        if shots.isEmpty {
            ContentUnavailableView(
                "No Selected Photos",
                systemImage: "heart",
                description: Text("Pick photos with the heart in any card or folder. Selections are kept when you switch locations and appear here.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: cardWidth), spacing: 14)], spacing: 14) {
                    ForEach(Array(shots.enumerated()), id: \.element.id) { index, shot in
                        SelectedPhotoCell(
                            model: model,
                            shot: shot,
                            date: model.shotDates[shot.id],
                            isFolderSource: model.folderSources.contains(shot.source),
                            width: cardWidth,
                            isRemoveDisabled: model.isTransferring,
                            onOpen: { openViewer(shots: shots, at: index) },
                            onRemove: { model.togglePick(shot) }
                        )
                    }
                }
                .padding(16)
            }
        }
    }

    // MARK: Footer

    private func footer(shots: [Shot], filesToImport: [PhotoFile]) -> some View {
        let totalSize = filesToImport.compactMap(\.fileSize).reduce(Int64(0), +)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if shots.isEmpty {
                    Text("Nothing selected yet")
                        .font(.callout.weight(.medium))
                } else {
                    Text("\(filesToImport.count) files · \(totalSize.formattedFileSize)")
                        .font(.callout.weight(.medium))
                        .monospacedDigit()
                }
                Text("Sizes follow each photo's import mode.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Clear Selection", role: .destructive) {
                showClearConfirmation = true
            }
            .disabled(shots.isEmpty || model.isTransferring)
            Button {
                chooseExportFolder(fileCount: filesToImport.count)
            } label: {
                if model.isExporting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("Export…", systemImage: "square.and.arrow.up")
                }
            }
            .help("Copy the selected files to a folder instead of importing into Photos")
            .disabled(filesToImport.isEmpty || model.isTransferring)
            Button {
                model.importSelected()
            } label: {
                if model.isImporting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("Import (\(filesToImport.count))", systemImage: "photo.badge.plus")
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(filesToImport.isEmpty || model.isTransferring)
        }
        .padding(16)
    }

    private func chooseExportFolder(fileCount: Int) {
        guard let directory = PhotoFileActions.chooseExportFolder(fileCount: fileCount) else {
            return
        }
        model.exportSelected(to: directory)
    }
}

/// One picked shot: thumbnail, source location, capture date and the
/// size of every file in the shot.
private struct SelectedPhotoCell: View {
    let model: GalleryModel
    let shot: Shot
    let date: Date?
    let isFolderSource: Bool
    /// Card width in points, matching the gallery thumbnail width.
    let width: CGFloat
    let isRemoveDisabled: Bool
    let onOpen: () -> Void
    let onRemove: () -> Void

    var body: some View {
        let thumbnailFile = shot.thumbnailFile(preferring: model.thumbnailFormat)
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topTrailing) {
                ShotThumbnailView(
                    shot: shot,
                    thumbnailFormat: model.thumbnailFormat,
                    width: width
                )
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    onOpen()
                }
                .help("Double-click to open in full-screen viewer")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(shot.baseName), double-click to open in full-screen viewer")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction {
                    onOpen()
                }

                PickButton(isPicked: true, title: "Remove from selection", action: onRemove)
                    .disabled(isRemoveDisabled)
            }

            Text(shot.baseName)
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)

            HStack(spacing: 4) {
                Image(systemName: isFolderSource ? "folder" : "sdcard")
                Text(shot.sourceName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let date {
                    Text("·")
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                        .lineLimit(1)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            if let path = thumbnailFile?.url.path {
                Text(path)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(shot.files.map(\.url.path).joined(separator: "\n"))
                    .textSelection(.enabled)
            }

            // Always show RAW and JPEG rows so cards with single-format
            // shots keep the same height and aligned details.
            VStack(alignment: .leading, spacing: 2) {
                ForEach([PhotoFile.Kind.raw, .jpeg], id: \.self) { kind in
                    HStack(spacing: 4) {
                        Text(kind.displayName)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        if let file = shot.file(kind: kind) {
                            Text(file.formattedSize ?? "—")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        } else {
                            Text("—")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .padding(.top, 2)

            ImportModeMenu(model: model, shot: shot, compact: true)
                .padding(.top, 2)
        }
        .frame(width: width)
        .contextMenu {
            Button("Open in Full-Screen Viewer") {
                onOpen()
            }
            Divider()
            shotFileMenuItems(for: shot)
            Divider()
            Button("Remove from selection", role: .destructive, action: onRemove)
                .disabled(isRemoveDisabled)
        }
    }
}
