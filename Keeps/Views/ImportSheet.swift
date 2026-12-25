import SwiftUI

/// First step of the transfer sheet for an import: asks for the album in Photos.
struct ImportSheet: View {
    /// An existing album, or one to be created.
    enum AlbumSelection: Hashable {
        case existing(String)
        case new
    }

    let model: GalleryModel
    let albums: [String]

    @State private var selection: AlbumSelection
    @State private var newName: String
    @FocusState private var isNameFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(model: GalleryModel, albums: [String]) {
        self.model = model
        self.albums = albums
        let selection = Self.preselection(among: albums, suggested: model.albumTitle)
        _selection = State(initialValue: selection)
        _newName = State(initialValue: selection == .new ? model.albumTitle : "")
    }

    /// The suggested album if Photos has it, else a new one with that name,
    /// so that a first import only needs Return.
    static func preselection(among albums: [String], suggested: String) -> AlbumSelection {
        albums.contains(suggested) ? .existing(suggested) : .new
    }

    private var albumTitle: String {
        switch selection {
        case .existing(let title): title
        case .new: PhotoImporter.trimmed(newName)
        }
    }

    var body: some View {
        let files = model.filesToImport
        VStack(alignment: .leading, spacing: 12) {
            Text("Import into Photos")
                .font(.headline)
            Text(files.totalSummary)
                .monospacedDigit()
                .foregroundStyle(.secondary)

            Form {
                Picker("Album", selection: $selection) {
                    ForEach(albums, id: \.self) { album in
                        Text(album).tag(AlbumSelection.existing(album))
                    }
                    if !albums.isEmpty {
                        Divider()
                    }
                    Text("New Album…").tag(AlbumSelection.new)
                }
                // Always laid out, so the sheet keeps its height.
                TextField("Name", text: $newName)
                    .focused($isNameFocused)
                    .accessibilityLabel("Name of the new album")
                    .opacity(selection == .new ? 1 : 0)
                    .disabled(selection != .new)
                    .accessibilityHidden(selection != .new)
            }

            // Explains why shared albums are missing from the list.
            Text("Photos doesn’t let other apps add to shared albums. Import into another album, then add the photos to the shared one in Photos.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("Import") {
                    model.confirmImport(toAlbum: albumTitle)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(albumTitle.isEmpty || files.isEmpty || model.isTransferring)
            }
        }
        .padding(20)
        .onChange(of: selection) { _, selection in
            if selection == .new {
                isNameFocused = true
            }
        }
    }
}
