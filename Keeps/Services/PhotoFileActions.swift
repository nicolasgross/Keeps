import AppKit

/// Finder and pasteboard actions for a shot's photo files.
enum PhotoFileActions {
    /// Opens Finder with the given files selected.
    static func showInFinder(_ files: [PhotoFile]) {
        let urls = files.map(\.url)
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// Copies the POSIX paths of the given files to the pasteboard.
    static func copyPaths(_ files: [PhotoFile]) {
        let paths = files.map(\.url.path).joined(separator: "\n")
        guard !paths.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(paths, forType: .string)
    }
}
