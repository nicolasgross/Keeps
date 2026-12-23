import SwiftUI
import AppKit

@main struct MyApp: App {
    @State private var model = GalleryModel()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .onAppear {
                    appDelegate.model = model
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
    }
}

/// Confirms before quitting when session-only selections would be lost.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: GalleryModel?

    func applicationShouldTerminate(
        _ sender: NSApplication
    ) -> NSApplication.TerminateReply {
        guard let model, model.pickedCount > 0 else { return .terminateNow }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = model.pickedCount == 1
            ? "Quit Keeps with 1 selected photo?"
            : "Quit Keeps with \(model.pickedCount) selected photos?"
        let selection = model.pickedCount == 1
            ? "Your selected photo is"
            : "Your \(model.pickedCount) selected photos are"
        alert.informativeText = "\(selection) only kept for this session. If you quit now, your picks and per-photo import settings will be lost."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }
}

/// Standard menu commands for folders, importing, refreshing and help.
struct KeepsCommands: Commands {
    let model: GalleryModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Keeps") {
                openWindow(id: "about")
            }
        }

        CommandGroup(replacing: .newItem) {
            Button("Add Folder of Photos…") {
                model.addFolderSources(PhotoFileActions.choosePhotoFolders())
            }
            .keyboardShortcut("o", modifiers: .command)
        }

        CommandGroup(after: .pasteboard) {
            Button("Select All") {
                model.selectAllGalleryShots()
            }
            .keyboardShortcut("a", modifiers: .command)
            .disabled(model.showingSelectedPhotos || model.sortedShots.isEmpty)
        }

        CommandGroup(after: .importExport) {
            Button("Import Selected Photos") {
                model.importSelected()
            }
            .keyboardShortcut("i", modifiers: .command)
            .disabled(model.filesToImport.isEmpty || model.isTransferring)
        }

        CommandGroup(after: .toolbar) {
            Button("Refresh Current Source") {
                model.refreshSelectedSource()
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(
                model.selectedVolume == nil || model.isScanning || model.isRefreshing
            )

            Button("Show Selected Photos") {
                model.showingSelectedPhotos = true
            }
            .disabled(model.showingSelectedPhotos)
        }

        CommandGroup(after: .help) {
            Button("Keeps Help and Shortcuts") {
                model.showsHelp = true
            }
        }
    }
}
