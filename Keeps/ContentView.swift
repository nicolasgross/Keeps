import SwiftUI
import AppKit

struct ContentView: View {
    /// Top-level navigation in the sidebar. The selected-photos overview
    /// lives alongside cards and folders as a source-list destination.
    private enum SidebarSelection: Hashable {
        case source(URL)
        case selectedPhotos
    }

    @Bindable var model: GalleryModel
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showThumbnailSize = false
    /// Hides the sidebar while the viewer is open.
    @State private var isSidebarHiddenByViewer = false
    /// True while the sidebar slides out for the viewer or back in after it.
    @State private var isSidebarSliding = false
    /// The sidebar button is only for the gallery. After the viewer closes, it
    /// returns once the sidebar is in place, so it doesn't push the title aside.
    @State private var showsSidebarButton = true
    private let sidebarWidth: CGFloat = 220

    /// The sidebar belongs to the gallery: it returns as the user left it when
    /// the viewer closes, and showing it closes the viewer.
    private var sidebarVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { isSidebarHiddenByViewer || model.isSidebarHidden ? .detailOnly : .all },
            set: { visibility in
                // The split view sets this at the end of every slide, also of
                // those the user didn't start.
                if isSidebarSliding {
                    isSidebarSliding = false
                    updateSidebarForViewer()
                } else if model.openShotID == nil {
                    model.isSidebarHidden = visibility == .detailOnly
                } else if visibility != .detailOnly {
                    model.isSidebarHidden = false
                    isSidebarHiddenByViewer = false
                    model.sendViewerCommand(.close)
                }
            }
        )
    }

    var body: some View {
        NavigationSplitView(columnVisibility: sidebarVisibility) {
            sidebar
                .toolbar(removing: showsSidebarButton ? nil : .sidebarToggle)
                // Must stay the last modifier, or the split view ignores it.
                .navigationSplitViewColumnWidth(min: 180, ideal: sidebarWidth)
        } detail: {
            // Transfers keep running while the user moves between sources, so
            // their progress and results are shown here for every destination.
            detail
                .overlay {
                    transferOverlay
                }
                .navigationTitle(detailTitle)
                .navigationSubtitle(detailSubtitle)
                // The minimum belongs to this column. On the whole split view,
                // macOS would demand it in addition to the sidebar's width while
                // the sidebar slides in, and push both out of a narrow window.
                .frame(minWidth: FullScreenViewer.minWidth - sidebarWidth)
        }
        .frame(minHeight: 300)
        .overlay(alignment: .top) {
            if let notice = model.statusNotice {
                StatusToastView(notice: notice)
                    .padding(.top, 12)
                    .padding(.horizontal, 16)
                    .transition(reduceMotion
                                ? .opacity
                                : .move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.statusNotice)
        .toolbar {
            // The viewer puts its own buttons here while it is open.
            if model.openShotID == nil {
                // Right-side order: refresh, Clear Keeps, filter, sort, thumbnail size.
                // Settings lives in the standard app menu Settings… window (⌘,).
                ToolbarItem(placement: .primaryAction) {
                    refreshButton
                }
                ToolbarItem(placement: .primaryAction) {
                    clearKeepsButton
                }
                // The Keeps screen always shows every Keep.
                if !model.showingSelectedPhotos {
                    ToolbarItem(placement: .primaryAction) {
                        filterMenu
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    sortMenu
                }
                ToolbarItem(placement: .primaryAction) {
                    thumbnailSizeButton
                }
            }
        }
        .alert(importErrorReport.title, isPresented: Binding(
            get: { model.importError != nil },
            set: { isPresented in
                if !isPresented {
                    model.importError = nil
                }
            }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importErrorReport.summary)
        }
        .sheet(isPresented: Binding(
            get: { model.importResult != nil || model.exportResult != nil },
            set: { isPresented in
                if !isPresented {
                    model.importResult = nil
                    model.exportResult = nil
                }
            }
        )) {
            TransferReportSheet(
                report: transferReport,
                problemsTitle: model.importResult != nil ? "Not Imported" : "Not Exported"
            )
        }
        .sheet(item: $model.importChoice) { choice in
            ImportSheet(model: model, albums: choice.albums)
        }
        .onAppear {
            model.isWindowOpen = true
            model.startMonitoring()
            model.undoManager = undoManager
        }
        .onChange(of: undoManager) { _, manager in
            model.undoManager = manager
        }
        .onChange(of: model.openShotID != nil) { _, isViewing in
            if isViewing {
                showsSidebarButton = false
            }
            updateSidebarForViewer()
        }
        .onDisappear {
            // The model outlives the window, which reopens with the gallery.
            model.openShotID = nil
            model.isWindowOpen = false
            model.importChoice = nil
            model.stopMonitoring()
        }
        .onChange(of: model.statusNotice) { _, notice in
            if let notice {
                AccessibilityNotification.Announcement(notice.message).post()
            }
        }
    }

    // MARK: Sidebar

    /// Slides the sidebar out for the viewer and back in for the gallery, then
    /// shows its button again. A running slide finishes first: macOS would
    /// otherwise keep the width the sidebar has at that moment.
    private func updateSidebarForViewer() {
        guard !isSidebarSliding else { return }
        let isViewing = model.openShotID != nil
        if isSidebarHiddenByViewer != isViewing {
            // A sidebar the user has hidden stays where it is.
            isSidebarSliding = !model.isSidebarHidden
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                isSidebarHiddenByViewer = isViewing
            }
        }
        if !isViewing, !isSidebarSliding {
            showsSidebarButton = true
        }
    }

    private var sidebar: some View {
        List(selection: sidebarSelection) {
            Section {
                Label(
                    "Keeps",
                    systemImage: model.pickedCount > 0 ? "heart.fill" : "heart"
                )
                .badge(model.pickedCount)
                .tag(SidebarSelection.selectedPhotos)
            }

            Section("Cards") {
                if model.volumes.isEmpty {
                    Text("No cards found")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.volumes, id: \.self) { volume in
                    Label(volume.lastPathComponent, systemImage: "sdcard")
                        .badge(model.pickedCount(in: volume))
                        .tag(SidebarSelection.source(volume))
                        .contextMenu {
                            Button("Show in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([volume])
                            }
                            Button("Eject") {
                                model.requestEject(volume)
                            }
                            .disabled(model.isTransferring)
                        }
                }
            }

            Section {
                ForEach(model.folderSources, id: \.self) { folder in
                    let isMissing = model.isFolderMissing(folder)
                    Label(
                        folder.lastPathComponent,
                        systemImage: isMissing ? "folder.badge.questionmark" : "folder"
                    )
                    .foregroundStyle(isMissing ? Color.secondary : Color.primary)
                    .badge(model.pickedCount(in: folder))
                    .help(isMissing
                          ? "Folder not found at \(folder.path)"
                          : folder.path)
                    .tag(SidebarSelection.source(folder))
                    .contextMenu {
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([folder])
                        }
                        .disabled(isMissing)
                        Button("Remove from Sidebar") {
                            model.removeFolderSource(folder)
                        }
                        .disabled(model.isTransferring)
                    }
                }
            } header: {
                // Trailing “+” in the section header, following the macOS
                // navigator pattern (Xcode-style): the action belongs to the
                // section, not to the list of rows.
                HStack(spacing: 0) {
                    Text("Folders")
                    Spacer()
                    Button {
                        chooseFolder()
                    } label: {
                        Label("Add a folder of photos…", systemImage: "plus")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 13, weight: .semibold))
                            // Easier to hit than the symbol alone.
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Add a folder of photos… (⌘O)")
                }
            }
        }
        .onDeleteCommand {
            // Delete removes the selected folder source only; cards and
            // keeps are never removed this way.
            guard !model.isTransferring,
                  !model.showingSelectedPhotos,
                  let selected = model.selectedVolume,
                  model.folderSources.contains(selected) else { return }
            model.removeFolderSource(selected)
        }
        .dropDestination(for: URL.self) { urls, _ in
            let folders = urls.filter { !model.isFolderMissing($0) }
            guard !folders.isEmpty else { return false }
            model.addFolderSources(folders)
            return true
        }
        .confirmationDialog(
            "Eject “\(model.ejectConfirmation?.lastPathComponent ?? "")”?",
            isPresented: Binding(
                get: { model.ejectConfirmation != nil },
                set: { isPresented in
                    if !isPresented {
                        model.ejectConfirmation = nil
                    }
                }
            ),
            titleVisibility: .visible,
            presenting: model.ejectConfirmation
        ) { volume in
            Button("Eject") {
                model.eject(volume)
            }
            Button("Cancel", role: .cancel) {}
        } message: { volume in
            Text(ejectMessage(for: volume))
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                if let warning = model.scanWarning {
                    Label(warning, systemImage: "exclamationmark.triangle")
                }
                if let summary = model.lastImportSummary {
                    Text(summary)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(8)
        }
    }

    /// Explains what ejecting a card does to the keeps taken from it.
    private func ejectMessage(for volume: URL) -> String {
        let count = model.pickedCount(in: volume)
        if count == 1 {
            return "1 Keep from this card leaves the list, because it can’t be imported without the card. It comes back when you insert the card again."
        }
        return "\(count) Keeps from this card leave the list, because they can’t be imported without the card. They come back when you insert the card again."
    }

    /// Maps sidebar selection to either the overview or a card/folder source.
    private var sidebarSelection: Binding<SidebarSelection?> {
        Binding(
            get: {
                if model.showingSelectedPhotos {
                    return .selectedPhotos
                }
                return model.selectedVolume.map(SidebarSelection.source)
            },
            set: { newValue in
                switch newValue {
                case .selectedPhotos:
                    model.showingSelectedPhotos = true
                case .source(let url):
                    model.showingSelectedPhotos = false
                    model.selectVolume(url)
                case nil:
                    model.showingSelectedPhotos = false
                    model.selectVolume(nil)
                }
            }
        )
    }

    /// Lets the user pick one or more folders as alternative photo sources.
    private func chooseFolder() {
        model.addFolderSources(PhotoFileActions.choosePhotoFolders())
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        if model.showingSelectedPhotos {
            SelectedPhotosView(model: model)
        } else if model.selectedVolume == nil {
            ContentUnavailableView {
                Label("Insert SD Card", systemImage: "sdcard")
            } description: {
                Text("Insert an SD card or add a folder.\nYour photos and videos will appear here, ready to keep and import.")
            } actions: {
                Button("Add Folder…") {
                    chooseFolder()
                }
            }
        } else if model.isScanning {
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                Text("Scanning “\(model.selectedVolume?.lastPathComponent ?? "")”…")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let scanError = model.scanError {
            ContentUnavailableView {
                Label("Can’t Read Source", systemImage: "exclamationmark.triangle")
            } description: {
                Text(scanError)
            } actions: {
                Button("Try Again") {
                    model.refreshSelectedSource()
                }
                if let source = model.selectedVolume,
                   model.folderSources.contains(source) {
                    Button("Remove Folder from Sidebar", role: .destructive) {
                        model.removeFolderSource(source)
                    }
                }
            }
        } else {
            GalleryView(model: model)
        }
    }

    /// Window title: the keeps screen, the selected card or folder, or the app name.
    private var detailTitle: String {
        if model.showingSelectedPhotos {
            return "Keeps"
        }
        if let volume = model.selectedVolume {
            return volume.lastPathComponent
        }
        return "Keeps"
    }

    /// Window subtitle with the photo and video counts, or the keep and location counts;
    /// empty while scanning.
    private var detailSubtitle: String {
        if model.showingSelectedPhotos {
            let keeps = model.pickedCount == 1 ? "1 Keep" : "\(model.pickedCount) Keeps"
            let locationCount = Set(model.pickedShots.map(\.source)).count
            guard locationCount > 0 else { return keeps }
            return "\(keeps) from \(locationCount) \(locationCount == 1 ? "location" : "locations")"
        }
        guard model.selectedVolume != nil, !model.isScanning, model.scanError == nil else {
            return ""
        }
        return model.shots.countSummary
    }

    // MARK: Transfer feedback

    @ViewBuilder
    private var transferOverlay: some View {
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

    /// Report shown in the transfer sheet: the import outcome, else the export outcome.
    private var transferReport: TransferReport {
        if model.importResult != nil {
            return importReport
        }
        if let result = model.exportResult {
            return TransferReportFormatter.exportReport(result)
        }
        return TransferReport(title: "", summary: "", problems: [])
    }

    private var importReport: TransferReport {
        TransferReportFormatter.importReport(error: nil, result: model.importResult)
    }

    private var importErrorReport: TransferReport {
        TransferReportFormatter.importReport(error: model.importError, result: nil)
    }

    // MARK: Refresh

    /// Re-scans the currently selected card or folder for new or removed media.
    private var refreshButton: some View {
        Button {
            model.refreshSelectedSource()
        } label: {
            if model.isRefreshing {
                ProgressView()
                    .controlSize(.small)
            } else {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
        }
        .help("Refresh the selected card or folder (⌘R)")
        .disabled(
            model.selectedVolume == nil || model.isScanning || model.isRefreshing
        )
    }

    // MARK: Filter

    /// Toolbar menu for the shots the gallery shows. The filled icon marks
    /// an active filter.
    private var filterMenu: some View {
        Menu {
            GalleryFilterPickers(model: model)
                .pickerStyle(.inline)
        } label: {
            Label(
                "Filter",
                systemImage: model.isFiltering
                    ? "line.3.horizontal.decrease.circle.fill"
                    : "line.3.horizontal.decrease.circle"
            )
        }
        .help("Filter by photos or videos, and by Keeps")
    }

    // MARK: Clear Keeps

    /// No trash icon: the photos themselves stay where they are.
    private var clearKeepsButton: some View {
        Button("Clear Keeps", systemImage: "heart.slash") {
            model.clearPicks()
        }
        .help("Clear the Keeps from all cards and folders")
        .disabled(model.pickedCount == 0 || model.isTransferring)
    }

    // MARK: Sort

    /// Toolbar menu for gallery order: Finder/Photos-style sections
    /// with checkmarks, plus a compact label showing the current state.
    private var sortMenu: some View {
        Menu {
            Section("Sort by") {
                ForEach(SortOrder.allCases) { order in
                    Button {
                        model.sortOrder = order
                    } label: {
                        if model.sortOrder == order {
                            Label(order.displayName, systemImage: "checkmark")
                        } else {
                            Text(order.displayName)
                        }
                    }
                }
            }
            Section("Order") {
                Button {
                    model.sortAscending = true
                } label: {
                    if model.sortAscending {
                        Label("Ascending", systemImage: "checkmark")
                    } else {
                        Text("Ascending")
                    }
                }
                Button {
                    model.sortAscending = false
                } label: {
                    if !model.sortAscending {
                        Label("Descending", systemImage: "checkmark")
                    } else {
                        Text("Descending")
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: model.sortAscending ? "arrow.up" : "arrow.down")
                Text(model.sortOrder.displayName)
            }
        }
        .help("Sort photos by name or capture date")
    }

    // MARK: Thumbnail size

    /// Toolbar button opening a popover with the thumbnail-size slider.
    private var thumbnailSizeButton: some View {
        Button {
            showThumbnailSize.toggle()
        } label: {
            Label("Thumbnail size", systemImage: "square.grid.3x3")
        }
        .help("Adjust the size of gallery thumbnails")
        .popover(isPresented: $showThumbnailSize, arrowEdge: .bottom) {
            thumbnailSizePopover
        }
    }

    /// Slider for the gallery thumbnail size; the grid behind updates live.
    private var thumbnailSizePopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Slider(value: $model.thumbnailSize,
                   in: GalleryModel.thumbnailSizeRange,
                   step: 25) {
                Text("Thumbnail size")
            } minimumValueLabel: {
                Image(systemName: "photo")
                    .imageScale(.small)
            } maximumValueLabel: {
                Image(systemName: "photo")
                    .imageScale(.large)
            }
            .frame(width: 220)

            Text("Width of the thumbnails in the gallery and in Keeps.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
    }

}
