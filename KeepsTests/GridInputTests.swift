import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Keeps

@Suite("Grid input")
struct GridInputTests {
    @Test func columnCountFitsTheGrid() {
        #expect(GridInput.columnCount(gridWidth: 1000, thumbnailWidth: 225) == 4)
    }

    @Test func columnCountCountsExactFit() {
        // Two cells plus one gap and the padding exactly fill the width.
        let width = 2 * 225 + GridInput.spacing + 2 * GridInput.padding
        #expect(GridInput.columnCount(gridWidth: width, thumbnailWidth: 225) == 2)
        #expect(GridInput.columnCount(gridWidth: width - 1, thumbnailWidth: 225) == 1)
    }

    @Test func columnCountIsAtLeastOne() {
        #expect(GridInput.columnCount(gridWidth: 100, thumbnailWidth: 225) == 1)
        // Not measured yet.
        #expect(GridInput.columnCount(gridWidth: 0, thumbnailWidth: 225) == 1)
    }

    @Test func dragProviderCarriesImageCopyNotFileURL() {
        let url = URL(fileURLWithPath: "/Volumes/CARD/DCIM/IMG_0001.JPG")
        let file = PhotoFile(url: url, kind: .jpeg, fileSize: 1_000)

        let provider = photoDragProvider(for: file)

        #expect(provider.registeredTypeIdentifiers.contains(UTType.jpeg.identifier))
        #expect(!provider.registeredTypeIdentifiers.contains("public.file-url"))
        #expect(provider.suggestedName == "IMG_0001")
    }
}
