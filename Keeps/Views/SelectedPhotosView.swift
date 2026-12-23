import SwiftUI
import AppKit

/// Overview of every kept shot across all cards and folders, with
/// per-file sizes and a summary of what will be imported.
struct SelectedPhotosView: View {
    let model: GalleryModel
    /// Kept shots taken when the viewer opens. Unkeeping inside the viewer must
    /// not remove the photo being viewed, so the viewer works from this copy.
    @State private var viewerShots: [Shot] = []
    @State private var gridWidth: CGFloat = 0
    @FocusState private var isGridFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Space between cards, in points, both between rows and columns.
    private let gridSpacing: CGFloat = 14

    /// Card width matches the gallery thumbnail width for the same slider
    /// setting, so thumbnails scale identically in both views.
    private var cardWidth: CGFloat {
        CGFloat(model.thumbnailSize)
    }

    /// Number of columns in the adaptive grid, used for up/down navigation.
    private var columnCount: Int {
        GridInput.columnCount(
            gridWidth: gridWidth,
            thumbnailWidth: cardWidth,
            spacing: gridSpacing,
            horizontalPadding: 32
        )
    }

    /// Position of the open shot in the viewer snapshot, or nil when closed.
    private var viewerIndex: Int? {
        guard let id = model.openShotID else { return nil }
        return viewerShots.firstIndex { $0.id == id }
    }

    var body: some View {
        let shots = model.pickedShotList
        let filesToImport = model.filesToImport(from: shots)
        VStack(spacing: 0) {
            content(shots: shots)
            Divider()
            footer(shots: shots, filesToImport: filesToImport)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if let index = viewerIndex {
                FullScreenViewer(
                    model: model,
                    shots: viewerShots,
                    index: Binding(
                        get: { viewerIndex ?? index },
                        set: { model.openShotID = viewerShots[$0].id }
                    ),
                    onClose: closeViewer
                )
            }
        }
        .onChange(of: model.openShotID) { oldID, newID in
            // Menu commands can open the viewer too, so the snapshot is taken
            // whenever the viewer opens rather than in a click handler.
            guard oldID == nil, let newID else { return }
            viewerShots = model.pickedShotList
            if !viewerShots.contains(where: { $0.id == newID }) {
                model.openShotID = nil
            }
        }
    }

    private func openViewer(shots: [Shot], at index: Int) {
        guard shots.indices.contains(index) else { return }
        model.openShotID = shots[index].id
    }

    private func closeViewer() {
        model.closeViewer(browsedShots: viewerShots)
        Task { @MainActor in
            isGridFocused = true
        }
    }

    /// Removes the selected keeps, unless an import or export is running.
    private func removeSelectedKeeps() {
        guard !model.isTransferring else { return }
        model.togglePickForGallerySelection()
    }

    // MARK: Content

    @ViewBuilder
    private func content(shots: [Shot]) -> some View {
        if shots.isEmpty {
            ContentUnavailableView(
                "No Keeps",
                systemImage: "heart",
                description: Text("Keep photos with the heart in any card or folder. They stay here when you switch locations.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: cardWidth), spacing: gridSpacing)], spacing: gridSpacing) {
                        ForEach(Array(shots.enumerated()), id: \.element.id) { index, shot in
                            SelectedPhotoCell(
                                model: model,
                                shot: shot,
                                date: model.shotDates[shot.id],
                                isFolderSource: model.folderSources.contains(shot.source),
                                isSelected: model.gallerySelectedShotIDs.contains(shot.id),
                                width: cardWidth,
                                isRemoveDisabled: model.isTransferring,
                                onClick: { handleClick(on: shot) },
                                onOpen: { openViewer(shots: shots, at: index) },
                                onRemove: { model.togglePick(shot) }
                            )
                            .id(shot.id)
                        }
                    }
                    .padding(16)
                }
                .onChange(of: model.galleryCurrentShotID) { _, newID in
                    guard let newID else { return }
                    if reduceMotion {
                        proxy.scrollTo(newID, anchor: nil)
                    } else {
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(newID, anchor: nil)
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.width
                } action: { newWidth in
                    gridWidth = newWidth
                }
                .focusable()
                // Focus stays in the sidebar until a photo is clicked, so the
                // grid must not take it when it appears.
                .focused($isGridFocused)
                .focusEffectDisabled()
                .onKeyPress(phases: [.down, .repeat]) { press in
                    GridInput.handleKeyPress(
                        press,
                        model: model,
                        columnCount: columnCount,
                        onOpen: { model.openShotID = model.galleryCurrentShotID },
                        onSpace: { removeSelectedKeeps() }
                    )
                }
                .onDeleteCommand {
                    removeSelectedKeeps()
                }
                .onCommand(#selector(NSResponder.selectAll(_:))) {
                    model.selectAllGalleryShots()
                }
            }
        }
    }

    private func handleClick(on shot: Shot) {
        GridInput.handleClick(on: shot, model: model)
        isGridFocused = true
    }

    // MARK: Footer

    private func footer(shots: [Shot], filesToImport: [PhotoFile]) -> some View {
        let totalSize = filesToImport.compactMap(\.fileSize).reduce(Int64(0), +)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if shots.isEmpty {
                    Text("No Keeps yet")
                        .font(.callout.weight(.medium))
                } else {
                    Text("\(filesToImport.count) \(filesToImport.count == 1 ? "file" : "files") · \(totalSize.formattedFileSize)")
                        .font(.callout.weight(.medium))
                        .monospacedDigit()
                }
                if let formats = filesToImport.formatSummary {
                    Text(formats)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Clear Keeps", role: .destructive) {
                model.clearPicks()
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
            .help("Copy the kept files to a folder instead of importing into Photos (⇧⌘E)")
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
            .help("Import the kept files into Photos (⇧⌘I)")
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

/// One kept shot: thumbnail, source location, capture date and the
/// size of every file in the shot.
private struct SelectedPhotoCell: View {
    let model: GalleryModel
    let shot: Shot
    let date: Date?
    let isFolderSource: Bool
    let isSelected: Bool
    /// Card width in points, matching the gallery thumbnail width.
    let width: CGFloat
    let isRemoveDisabled: Bool
    let onClick: () -> Void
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
                .overlay {
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
                        .padding(-4)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    onClick()
                }
                .simultaneousGesture(
                    TapGesture(count: 2).onEnded {
                        onOpen()
                    }
                )
                .onDrag {
                    GridInput.dragProvider(for: shot, model: model)
                }
                .help("Double-click to open in viewer")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(shot.baseName), Kept, double-click to open in viewer")
                .accessibilityAddTraits(.isButton)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityAction {
                    onOpen()
                }
                .accessibilityAction(named: "Select") {
                    model.selectGalleryShot(shot)
                }

                PickButton(isPicked: true, title: "Remove from Keeps", action: onRemove)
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

            ImportFormatRows(model: model, shot: shot)
                .padding(.top, 2)
        }
        .frame(width: width)
        .contextMenu {
            Button("Open in Viewer") {
                onOpen()
            }
            Divider()
            shotFileMenuItems(for: shot)
            Divider()
            Button("Remove from Keeps", role: .destructive, action: onRemove)
                .disabled(isRemoveDisabled)
        }
    }
}
