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
    @State private var showSettings = false
    @State private var showThumbnailSize = false
    @State private var showingSelectedPhotos = false

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .toolbar {
            // Right-side order: refresh, sort, thumbnail size, settings.
            ToolbarItem(placement: .primaryAction) {
                refreshButton
            }
            ToolbarItem(placement: .primaryAction) {
                sortMenu
            }
            ToolbarItem(placement: .primaryAction) {
                thumbnailSizeButton
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showSettings = true
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(model: model)
        }
        .alert(importAlertTitle, isPresented: Binding(
            get: { model.importError != nil || model.importResult != nil },
            set: { isPresented in
                if !isPresented {
                    model.importError = nil
                    model.importResult = nil
                }
            }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importAlertMessage)
        }
        .onAppear {
            model.startMonitoring()
        }
        .onDisappear {
            model.stopMonitoring()
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        List(selection: sidebarSelection) {
            Section {
                HStack {
                    Label(
                        "Selected Photos",
                        systemImage: model.pickedCount > 0 ? "heart.fill" : "heart"
                    )
                    Spacer()
                    if model.pickedCount > 0 {
                        Text("\(model.pickedCount)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .tag(SidebarSelection.selectedPhotos)
            }

            Section("Cards") {
                if model.volumes.isEmpty {
                    Text("No cards found")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.volumes, id: \.self) { volume in
                    Label(volume.lastPathComponent, systemImage: "sdcard")
                        .tag(SidebarSelection.source(volume))
                }
            }

            Section {
                ForEach(model.folderSources, id: \.self) { folder in
                    let isMissing = model.isFolderMissing(folder)
                    HStack {
                        Label(
                            folder.lastPathComponent,
                            systemImage: isMissing ? "folder.badge.questionmark" : "folder"
                        )
                        .foregroundStyle(isMissing ? Color.secondary : Color.primary)
                        Spacer()
                        Button {
                            model.removeFolderSource(folder)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help(isMissing
                              ? "Remove missing folder \(folder.lastPathComponent) from the list"
                              : "Remove \(folder.lastPathComponent) from the list")
                    }
                    .help(isMissing
                          ? "Folder not found at \(folder.path)"
                          : folder.path)
                    .tag(SidebarSelection.source(folder))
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
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Add a folder of photos…")
                    // Sidebar headers have a smaller trailing inset than
                    // list rows, so pad the button to line it up with the
                    // row-level ✕ removal buttons below.
                    .padding(.trailing, 15)
                }
            }
        }
        .navigationSplitViewColumnWidth(min: 180, ideal: 220)
        .safeAreaInset(edge: .bottom) {
            if let summary = model.lastImportSummary {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
            }
        }
    }

    /// Maps sidebar selection to either the overview or a card/folder source.
    private var sidebarSelection: Binding<SidebarSelection?> {
        Binding(
            get: {
                if showingSelectedPhotos {
                    return .selectedPhotos
                }
                return model.selectedVolume.map(SidebarSelection.source)
            },
            set: { newValue in
                switch newValue {
                case .selectedPhotos:
                    showingSelectedPhotos = true
                case .source(let url):
                    selectSource(url)
                case nil:
                    selectSource(nil)
                }
            }
        )
    }

    private func selectSource(_ url: URL?) {
        showingSelectedPhotos = false
        model.selectVolume(url)
    }

    /// Lets the user pick a folder as an alternative photo source.
    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        if panel.runModal() == .OK {
            for url in panel.urls {
                model.addFolderSource(url)
            }
            if let first = panel.urls.first {
                selectSource(first)
            }
        }
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        if showingSelectedPhotos {
            SelectedPhotosView(model: model)
        } else if model.selectedVolume == nil {
            ContentUnavailableView(
                "Insert SD Card",
                systemImage: "sdcard",
                description: Text("Insert an SD card or add a folder of photos.\nYour photos will appear here for picking and import.")
            )
        } else if model.isScanning {
            ContentUnavailableView("Scanning card…", systemImage: "hourglass")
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

    // MARK: Import report

    private var importAlertTitle: String {
        if model.importError != nil {
            return "Import Failed"
        }
        if let result = model.importResult {
            if result.importedCount == 0 {
                return "No Photos Imported"
            }
            return result.rejectedCount == 0
                ? "Import Successful"
                : "Import Completed with Issues"
        }
        return ""
    }

    private var importAlertMessage: String {
        if let error = model.importError {
            return error
        }
        guard let result = model.importResult else { return "" }
        if result.rejectedCount == 0 {
            let fileWord = result.importedCount == 1 ? "file" : "files"
            return "Successfully imported \(result.importedCount) \(fileWord) to “\(result.albumTitle)” in Photos."
        }
        let total = result.importedCount + result.rejectedCount
        var lines: [String] = []
        if result.importedCount > 0 {
            lines.append("Imported \(result.importedCount) of \(total) files to “\(result.albumTitle)”.")
        } else {
            lines.append("None of the \(result.rejectedCount) files could be imported to “\(result.albumTitle)”.")
        }
        if !result.importedFiles.isEmpty {
            lines.append("")
            lines.append("Imported:")
            lines.append(contentsOf: result.importedFiles.map { "• \($0)" })
        }
        if !result.rejectedFiles.isEmpty {
            lines.append("")
            lines.append("Rejected:")
            lines.append(contentsOf: result.rejectedFiles.map { "• \($0)" })
        }
        return lines.joined(separator: "\n")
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
        .keyboardShortcut("r", modifiers: .command)
        .disabled(
            model.selectedVolume == nil || model.isScanning || model.isRefreshing
        )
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

            Text("Width of the thumbnails in the gallery and selected photos.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
    }

}
