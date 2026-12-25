import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Click, keyboard and layout rules shared by the gallery and the picks grid.
enum GridInput {
    /// Space between grid cells, in points, both between rows and columns.
    static let spacing: CGFloat = 12
    /// Space around the grid, in points.
    static let padding: CGFloat = 8

    /// As many columns as fit, the same in both grids.
    static func columns(thumbnailWidth: CGFloat) -> [GridItem] {
        [GridItem(.adaptive(minimum: thumbnailWidth), spacing: spacing)]
    }

    /// Number of columns that fit, used for up and down moves.
    static func columnCount(gridWidth: CGFloat, thumbnailWidth: CGFloat) -> Int {
        let available = max(gridWidth - 2 * padding, thumbnailWidth)
        return max(1, Int((available + spacing) / (thumbnailWidth + spacing)))
    }

    /// Selects a shot on click: Shift extends the range, Command toggles it,
    /// and a plain click selects only that shot.
    static func handleClick(on shot: Shot, model: GalleryModel) {
        let modifiers = NSEvent.modifierFlags
        if modifiers.contains(.shift) {
            model.extendGallerySelection(to: shot)
        } else if modifiers.contains(.command) {
            model.toggleGallerySelection(shot)
        } else {
            model.selectGalleryShot(shot)
        }
    }

    /// Handles the keys both grids share: arrows and H J K L (Shift extends),
    /// Return to open the current shot, Space through `onSpace`, and Command-A.
    /// Returns `.ignored` for keys the grid does not use.
    static func handleKeyPress(
        _ press: KeyPress,
        model: GalleryModel,
        columnCount: Int,
        onOpen: () -> Void,
        onSpace: () -> Void
    ) -> KeyPress.Result {
        let modifiers = press.modifiers
        if modifiers.contains(.command)
            || modifiers.contains(.option)
            || modifiers.contains(.control) {
            if modifiers.contains(.command),
               press.characters.lowercased() == "a" {
                model.selectAllGalleryShots()
                return .handled
            }
            return .ignored
        }

        if press.key == .return {
            onOpen()
            return .handled
        }

        let extending = modifiers.contains(.shift)
        if press.key == .space {
            guard !extending else { return .ignored }
            onSpace()
            return .handled
        }

        let delta: Int?
        if press.key == .leftArrow {
            delta = -1
        } else if press.key == .rightArrow {
            delta = 1
        } else if press.key == .upArrow {
            delta = -columnCount
        } else if press.key == .downArrow {
            delta = columnCount
        } else {
            switch press.characters.lowercased() {
            case "h": delta = -1
            case "l": delta = 1
            case "k": delta = -columnCount
            case "j": delta = columnCount
            default: delta = nil
            }
        }

        guard let delta else { return .ignored }
        return model.moveGallerySelection(by: delta, extending: extending)
            ? .handled
            : .ignored
    }
}

extension GridInput {
    /// Drag provider for a shot's first file that the shot would import.
    static func dragProvider(for shot: Shot, model: GalleryModel) -> NSItemProvider {
        guard let file = model.filesToImport(from: [shot]).first ?? shot.thumbnailFile else {
            return NSItemProvider()
        }
        return photoDragProvider(for: file)
    }
}

/// Changes the thumbnail size with a pinch on the trackpad.
struct ThumbnailPinch: ViewModifier {
    let model: GalleryModel
    @GestureState private var startSize: Double?

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            MagnifyGesture()
                .updating($startSize) { _, startSize, _ in
                    startSize = startSize ?? model.thumbnailSize
                }
                .onChanged { value in
                    let startSize = startSize ?? model.thumbnailSize
                    model.thumbnailSize = KeepsMenuRules.thumbnailSize(
                        stepping: startSize,
                        by: startSize * (value.magnification - 1),
                        range: GalleryModel.thumbnailSizeRange
                    )
                }
        )
    }
}

/// Drag provider that hands Finder or another app a copy of `file`.
/// The provider carries no file URL, so the original can never be moved.
func photoDragProvider(for file: PhotoFile) -> NSItemProvider {
    let url = file.url
    let provider = NSItemProvider()
    provider.suggestedName = url.deletingPathExtension().lastPathComponent
    let type = UTType(filenameExtension: url.pathExtension) ?? .image
    provider.registerFileRepresentation(
        forTypeIdentifier: type.identifier,
        fileOptions: [],
        visibility: .all
    ) { completion in
        completion(url, false, nil)
        return nil
    }
    return provider
}
