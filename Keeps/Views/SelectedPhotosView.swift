import SwiftUI
import AppKit

/// Overview of every picked shot across all cards and folders, with
/// per-file sizes and a summary of what will be imported.
struct SelectedPhotosView: View {
    let model: GalleryModel
    @State private var showClearConfirmation = false
    @State private var viewerShots: [Shot] = []
    @State private var viewerIndex: Int?
    @State private var isExporting = false
    @State private var exportCompleted = 0
    @State private var exportTotal = 0
    @State private var exportResult: PhotoExportResult?

    private var selectedShots: [Shot] { model.pickedShotList }
    private var selectedSources: [URL] {
        Array(Set(selectedShots.map(\.source)))
    }

    /// Card width follows the toolbar thumbnail-size setting, with a floor
    /// that keeps the per-photo metadata and import menu readable.
    private var cardWidth: CGFloat {
        max(CGFloat(model.thumbnailSize), 160)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert("Clear Selected Photos?", isPresented: $showClearConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Clear All", role: .destructive) {
                model.clearPicks()
            }
        } message: {
            Text("Remove all \(selectedShots.count) selected photos from the selection? Nothing on your cards or folders will be deleted.")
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
    }

    private func openViewer(at index: Int) {
        let shots = selectedShots
        guard shots.indices.contains(index) else { return }
        viewerShots = shots
        viewerIndex = index
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Selected Photos")
                .font(.title2.weight(.semibold))
            Text(summaryText)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    private var summaryText: String {
        guard !selectedShots.isEmpty else {
            return "No photos selected"
        }
        let photoWord = selectedShots.count == 1 ? "photo" : "photos"
        let locationWord = selectedSources.count == 1 ? "location" : "locations"
        return "\(selectedShots.count) \(photoWord) from \(selectedSources.count) \(locationWord)"
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if selectedShots.isEmpty {
            ContentUnavailableView(
                "No Selected Photos",
                systemImage: "heart",
                description: Text("Pick photos with the heart in any card or folder. Selections are kept when you switch locations and appear here.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: cardWidth), spacing: 14)], spacing: 14) {
                    ForEach(Array(selectedShots.enumerated()), id: \.element.id) { index, shot in
                        SelectedPhotoCell(
                            model: model,
                            shot: shot,
                            date: model.shotDates[shot.id],
                            isFolderSource: model.folderSources.contains(shot.source),
                            onOpen: { openViewer(at: index) },
                            onRemove: { model.togglePick(shot) }
                        )
                    }
                }
                .padding(16)
            }
            .overlay {
                if model.isImporting {
                    importOverlay
                } else if isExporting {
                    exportOverlay
                }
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

    private var exportOverlay: some View {
        VStack(spacing: 12) {
            ProgressView(value: Double(exportCompleted), total: Double(max(exportTotal, 1)))
                .frame(width: 240)
            Text("Exporting \(exportCompleted) of \(exportTotal)…")
                .font(.callout)
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if selectedShots.isEmpty {
                    Text("Nothing selected yet")
                        .font(.callout.weight(.medium))
                } else {
                    Text("\(model.filesToImport.count) files · \(model.totalImportSize.formattedFileSize)")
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
            .disabled(selectedShots.isEmpty || model.isImporting || isExporting)
            Button {
                chooseExportFolder()
            } label: {
                if isExporting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("Export…", systemImage: "square.and.arrow.up")
                }
            }
            .help("Copy the selected files to a folder instead of importing into Photos")
            .disabled(model.filesToImport.isEmpty || model.isImporting || isExporting)
            Button {
                model.importSelected()
            } label: {
                if model.isImporting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("Import (\(model.filesToImport.count))", systemImage: "photo.badge.plus")
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(model.filesToImport.isEmpty || model.isImporting || isExporting)
        }
        .padding(16)
        .alert(exportAlertTitle, isPresented: Binding(
            get: { exportResult != nil },
            set: { isPresented in
                if !isPresented {
                    exportResult = nil
                }
            }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportAlertMessage)
        }
    }

    private func chooseExportFolder() {
        let files = model.filesToImport
        guard !files.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Export"
        panel.message = "Choose a folder to copy \(files.count) files into."
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        startExport(files, to: directory)
    }

    private func startExport(_ files: [PhotoFile], to directory: URL) {
        isExporting = true
        exportCompleted = 0
        exportTotal = files.count
        exportResult = nil

        Task {
            let result = await PhotoFileActions.export(files, to: directory) { completed, total in
                Task { @MainActor in
                    exportCompleted = completed
                    exportTotal = total
                }
            }
            isExporting = false
            exportResult = result
        }
    }

    private var exportAlertTitle: String {
        guard let exportResult else { return "" }
        if exportResult.exportedCount == 0 {
            return "No Files Exported"
        }
        return exportResult.failedCount == 0
            ? "Export Complete"
            : "Export Completed with Issues"
    }

    private var exportAlertMessage: String {
        guard let exportResult else { return "" }
        let total = exportResult.exportedCount + exportResult.failedCount
        var lines: [String] = []
        if exportResult.exportedCount > 0 {
            lines.append("Exported \(exportResult.exportedCount) of \(total) files to “\(exportResult.destination.lastPathComponent)”.")
        } else {
            lines.append("None of the \(total) files could be exported to “\(exportResult.destination.lastPathComponent)”.")
        }
        if !exportResult.failedFiles.isEmpty {
            lines.append("")
            lines.append("Failed:")
            for failure in exportResult.failedFiles {
                lines.append("• \(failure.fileName) — \(failure.reason)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// One picked shot: thumbnail, source location, capture date and the
/// size of every file in the shot.
private struct SelectedPhotoCell: View {
    let model: GalleryModel
    let shot: Shot
    let date: Date?
    let isFolderSource: Bool
    let onOpen: () -> Void
    let onRemove: () -> Void

    private var kindLabel: String {
        if shot.hasBoth { return "RAW+JPEG" }
        return shot.raw != nil ? "RAW" : "JPEG"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topLeading) {
                Color.clear
                    .aspectRatio(3.0 / 2.0, contentMode: .fit)
                    .overlay {
                        if let file = shot.thumbnailFile {
                            ThumbnailView(file: file)
                        } else {
                            Rectangle()
                                .fill(.quaternary)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                Text(kindLabel)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.6), in: Capsule())
                    .foregroundStyle(.white)
                    .padding(6)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            .help("Open in full-screen viewer")
            .overlay(alignment: .topTrailing) {
                Button(action: onRemove) {
                    Image(systemName: "heart.fill")
                        .foregroundStyle(.red)
                        .padding(6)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .help("Remove from selection")
                .padding(6)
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

            if let path = shot.thumbnailFile?.url.path {
                Text(path)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(shot.files.map(\.url.path).joined(separator: "\n"))
                    .textSelection(.enabled)
            }

            // Always show JPEG and RAW rows so cards with single-format
            // shots keep the same height and aligned details.
            VStack(alignment: .leading, spacing: 2) {
                ForEach([PhotoFile.Kind.jpeg, .raw], id: \.self) { kind in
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
        .contextMenu {
            Button("Show in Finder") {
                PhotoFileActions.showInFinder(shot.files)
            }
            Button(shot.hasBoth ? "Copy File Paths" : "Copy File Path") {
                PhotoFileActions.copyPaths(shot.files)
            }
            Divider()
            Button("Remove from selection", role: .destructive, action: onRemove)
        }
    }
}
