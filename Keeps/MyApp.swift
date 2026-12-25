import SwiftUI
import AppKit

@main struct MyApp: App {
    /// Unit tests run inside the app, which must then leave the user's saved Keeps alone.
    @State private var model = GalleryModel(
        keepsStore: ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil ? .standard : nil
    )
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Keeps", id: "main") {
            ContentView(model: model)
                .onAppear {
                    appDelegate.model = model
                }
                // Closing the only main window quits the app. By itself, SwiftUI
                // would keep it running while Help or Settings is open.
                .onDisappear {
                    NSApp.terminate(nil)
                }
        }
        .defaultSize(width: 1120, height: 720)
        .commands {
            KeepsCommands(model: model)
        }

        Settings {
            SettingsView(model: model)
        }

        Window("About Keeps", id: "about") {
            AboutView()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window("Keeps Help", id: "help") {
            KeepsHelpView()
        }
        .windowResizability(.contentSize)
    }
}

/// Confirms before quitting when a transfer is running, and saves Keeps on quit.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: GalleryModel?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Every window shows something else, so tabs are of no use. This also
        // removes the tab items from the View menu.
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.saveKeepsNow()
    }

    /// The quit alert text, or nil when quitting loses nothing.
    static func quitWarning(for model: GalleryModel) -> (title: String, message: String)? {
        if model.isImporting {
            return (
                "Quit Keeps while importing?",
                "Photos not yet imported will be left out. Photos already added to Photos may be missing from the album."
            )
        }
        if model.isExporting {
            return (
                "Quit Keeps while exporting?",
                "Files not yet copied will be left out, and the file being copied may be incomplete."
            )
        }
        return nil
    }

    func applicationShouldTerminate(
        _ sender: NSApplication
    ) -> NSApplication.TerminateReply {
        guard let model, let warning = Self.quitWarning(for: model) else {
            return .terminateNow
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = warning.title
        alert.informativeText = warning.message
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }
}

/// Rules behind the menu commands, free of UI so tests can check them.
enum KeepsMenuRules {
    /// Change in thumbnail width, in points, for each Zoom In or Zoom Out.
    static let thumbnailStep: Double = 25

    /// Thumbnail width after a change of `delta`, kept inside `range`.
    static func thumbnailSize(stepping size: Double, by delta: Double, range: ClosedRange<Double>) -> Double {
        min(max(size + delta, range.lowerBound), range.upperBound)
    }

    /// The shots import modes apply to: videos are always imported as they are.
    static func photos(in shots: [Shot]) -> [Shot] {
        shots.filter { $0.video == nil }
    }

    /// Import modes every photo can use, in display order.
    static func sharedImportModes(for shots: [Shot]) -> [ImportMode] {
        let shots = photos(in: shots)
        guard !shots.isEmpty else { return [] }
        return ImportMode.allCases.filter { mode in
            shots.allSatisfy { $0.availableModes.contains(mode) }
        }
    }

    /// The import mode every photo effectively uses, or nil when they differ or there are none.
    static func commonImportMode(for shots: [Shot], effectiveMode: (Shot) -> ImportMode) -> ImportMode? {
        let shots = photos(in: shots)
        guard let first = shots.first else { return nil }
        let mode = effectiveMode(first)
        return shots.allSatisfy { effectiveMode($0) == mode } ? mode : nil
    }

    /// "Remove from Keeps" when every shot is already kept, else "Keep".
    static func pickTitle(for shots: [Shot], isPicked: (Shot) -> Bool) -> String {
        !shots.isEmpty && shots.allSatisfy(isPicked) ? "Remove from Keeps" : "Keep"
    }
}

/// Menu bar commands. Each menu is a small struct to keep type-checking fast.
struct KeepsCommands: Commands {
    let model: GalleryModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Keeps") {
                openWindow(id: "about")
            }
        }

        KeepsFileCommands(model: model)
        KeepsEditCommands(model: model)
        KeepsPhotoCommands(model: model)
        KeepsViewCommands(model: model)

        CommandGroup(replacing: .help) {
            Button("Keeps Help") {
                openWindow(id: "help")
            }
            .keyboardShortcut("?", modifiers: .command)
        }
    }
}

/// File menu: adding folders, importing and exporting keeps, and the selected source.
struct KeepsFileCommands: Commands {
    let model: GalleryModel

    /// The selected source when it is a mounted card.
    private var selectedCard: URL? {
        guard let volume = model.selectedVolume, model.volumes.contains(volume) else { return nil }
        return volume
    }

    /// The selected source when it is a folder in the sidebar.
    private var selectedFolder: URL? {
        guard let folder = model.selectedVolume, model.folderSources.contains(folder) else { return nil }
        return folder
    }

    /// Whether the selected source can change: not on the keeps screen, no transfer.
    private var canChangeSource: Bool {
        !model.showingSelectedPhotos && !model.isTransferring
    }

    private var ejectTitle: String {
        guard let card = selectedCard else { return "Eject" }
        return "Eject “\(card.lastPathComponent)”"
    }

    private var canTransferKeeps: Bool {
        !model.filesToImport.isEmpty && !model.isTransferring
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Folder of Photos…") {
                model.addFolderSources(PhotoFileActions.choosePhotoFolders())
            }
            .keyboardShortcut("o", modifiers: .command)
        }

        CommandGroup(after: .importExport) {
            Button("Import Keeps into Photos…") {
                model.chooseImportAlbum()
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])
            .disabled(!canTransferKeeps)

            Button("Export Keeps to Folder…") {
                exportKeeps()
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(!canTransferKeeps || model.isChoosingImportAlbum)

            Divider()

            Button("Show in Finder") {
                PhotoFileActions.showInFinder(model.commandShots.flatMap(\.files))
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(model.commandShots.isEmpty)

            Button(ejectTitle) {
                if let card = selectedCard {
                    model.requestEject(card)
                }
            }
            .keyboardShortcut("e", modifiers: .command)
            .disabled(selectedCard == nil || !canChangeSource)

            Button("Remove Folder from Sidebar") {
                if let folder = selectedFolder {
                    model.removeFolderSource(folder)
                }
            }
            .disabled(selectedFolder == nil || !canChangeSource)
        }
    }

    private func exportKeeps() {
        guard let directory = PhotoFileActions.chooseExportFolder(fileCount: model.filesToImport.count) else {
            return
        }
        model.exportSelected(to: directory)
    }
}

/// Edit menu: copying file paths and clearing keeps. Select All is the standard command.
struct KeepsEditCommands: Commands {
    let model: GalleryModel

    private var commandFiles: [PhotoFile] {
        model.commandShots.flatMap(\.files)
    }

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Button(commandFiles.count == 1 ? "Copy File Path" : "Copy File Paths") {
                PhotoFileActions.copyPaths(commandFiles)
            }
            .keyboardShortcut("c", modifiers: [.command, .option])
            .disabled(commandFiles.isEmpty)

            Button("Clear Keeps") {
                model.clearPicks()
            }
            .disabled(model.pickedCount == 0 || model.isTransferring)
        }
    }
}

/// Photo menu: the viewer, keeping, navigation, import format and photo info.
struct KeepsPhotoCommands: Commands {
    let model: GalleryModel

    private var isViewerOpen: Bool {
        model.openShotID != nil
    }

    /// The shot open in the viewer, or nil when the viewer is closed.
    private var viewerShot: Shot? {
        isViewerOpen ? model.commandShots.first : nil
    }

    private var commonImportMode: ImportMode? {
        KeepsMenuRules.commonImportMode(for: model.commandShots) { model.effectiveMode(for: $0) }
    }

    private var importFormatMenu: some View {
        let photos = KeepsMenuRules.photos(in: model.commandShots)
        let modes = KeepsMenuRules.sharedImportModes(for: photos)
        return Menu("Import Format") {
            ForEach(modes) { mode in
                Button {
                    for shot in photos {
                        model.setModeOverride(mode, for: shot)
                    }
                } label: {
                    if commonImportMode == mode {
                        Label(mode.displayName(for: photos), systemImage: "checkmark")
                    } else {
                        Text(mode.displayName(for: photos))
                    }
                }
            }
        }
        .disabled(modes.isEmpty)
    }

    var body: some Commands {
        CommandMenu("Photo") {
            if isViewerOpen {
                Button("Close Viewer") {
                    model.sendViewerCommand(.close)
                }
            } else {
                Button("Open in Viewer") {
                    model.openViewer(for: model.commandShots.first?.id)
                }
                .disabled(model.commandShots.isEmpty)
            }

            Button(KeepsMenuRules.pickTitle(for: model.commandShots, isPicked: model.isPicked)) {
                model.togglePickForCommandShots()
            }
            .keyboardShortcut("l", modifiers: .command)
            .disabled(model.commandShots.isEmpty || (model.showingSelectedPhotos && model.isTransferring))

            Divider()

            Button("Previous Photo") {
                model.sendViewerCommand(.previous)
            }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(!isViewerOpen)

            Button("Next Photo") {
                model.sendViewerCommand(.next)
            }
            .keyboardShortcut("]", modifiers: .command)
            .disabled(!isViewerOpen)

            Divider()

            Button("Show \(viewerShot?.jpeg?.formatName ?? "JPEG/HEIF") or RAW Version") {
                model.sendViewerCommand(.toggleVariant)
            }
            .disabled(viewerShot?.hasBoth != true)

            Button("Play or Pause Video") {
                model.sendViewerCommand(.playPause)
            }
            .disabled(viewerShot?.video == nil)

            importFormatMenu

            Divider()

            Button(model.showsPhotoInfo ? "Hide Photo Info" : "Show Photo Info") {
                model.showsPhotoInfo.toggle()
            }
            .keyboardShortcut("i", modifiers: .command)
            .disabled(!isViewerOpen)
        }
    }
}

/// View menu: sidebar, zoom, sorting, the keeps screen and refresh.
struct KeepsViewCommands: Commands {
    let model: GalleryModel

    private var isViewerOpen: Bool {
        model.openShotID != nil
    }

    /// Whether a thumbnail size change of `delta` would change the size.
    private func canStepThumbnails(by delta: Double) -> Bool {
        KeepsMenuRules.thumbnailSize(
            stepping: model.thumbnailSize,
            by: delta,
            range: GalleryModel.thumbnailSizeRange
        ) != model.thumbnailSize
    }

    private func stepThumbnails(by delta: Double) {
        model.thumbnailSize = KeepsMenuRules.thumbnailSize(
            stepping: model.thumbnailSize,
            by: delta,
            range: GalleryModel.thumbnailSizeRange
        )
    }

    var body: some Commands {
        SidebarCommands()

        CommandGroup(after: .sidebar) {
            Button("Zoom In") {
                if isViewerOpen {
                    model.sendViewerCommand(.zoomIn)
                } else {
                    stepThumbnails(by: KeepsMenuRules.thumbnailStep)
                }
            }
            .keyboardShortcut("+", modifiers: .command)
            .disabled(!isViewerOpen && !canStepThumbnails(by: KeepsMenuRules.thumbnailStep))

            Button("Zoom Out") {
                if isViewerOpen {
                    model.sendViewerCommand(.zoomOut)
                } else {
                    stepThumbnails(by: -KeepsMenuRules.thumbnailStep)
                }
            }
            .keyboardShortcut("-", modifiers: .command)
            .disabled(!isViewerOpen && !canStepThumbnails(by: -KeepsMenuRules.thumbnailStep))

            Button("Zoom to Fit") {
                model.sendViewerCommand(.resetZoom)
            }
            .keyboardShortcut("0", modifiers: .command)
            .disabled(!isViewerOpen)

            Divider()

            Menu("Sort By") {
                Picker("Order", selection: Bindable(model).sortOrder) {
                    ForEach(SortOrder.allCases) { order in
                        Text(order.displayName).tag(order)
                    }
                }
                .pickerStyle(.inline)

                Picker("Direction", selection: Bindable(model).sortAscending) {
                    Text("Ascending").tag(true)
                    Text("Descending").tag(false)
                }
                .pickerStyle(.inline)
            }
            .disabled(isViewerOpen || model.showingSelectedPhotos)

            GalleryFilterPickers(model: model)
                .pickerStyle(.menu)
                .disabled(isViewerOpen || model.showingSelectedPhotos)
        }

        CommandGroup(after: .toolbar) {
            Button("Refresh Current Source") {
                model.refreshSelectedSource()
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(
                model.selectedVolume == nil || model.isScanning || model.isRefreshing
            )

            Button("Show Keeps") {
                model.showingSelectedPhotos = true
            }
            .disabled(model.showingSelectedPhotos)
        }
    }
}
