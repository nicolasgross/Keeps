import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Keeps

@Suite("Grid input")
struct GridInputTests {
    @Test func columnCountFitsGalleryGrid() {
        // Gallery: 16 points of horizontal padding and 12 points of spacing.
        let columns = GridInput.columnCount(
            gridWidth: 1000,
            thumbnailWidth: 225,
            spacing: 12,
            horizontalPadding: 16
        )
        #expect(columns == 4)
    }

    @Test func columnCountFitsPicksGrid() {
        // Picks grid: 32 points of horizontal padding and 14 points of spacing.
        let columns = GridInput.columnCount(
            gridWidth: 700,
            thumbnailWidth: 150,
            spacing: 14,
            horizontalPadding: 32
        )
        #expect(columns == 4)
    }

    @Test func columnCountCountsExactFit() {
        // Two cells plus one gap and the padding exactly fill the width.
        let columns = GridInput.columnCount(
            gridWidth: 2 * 225 + 12 + 16,
            thumbnailWidth: 225,
            spacing: 12,
            horizontalPadding: 16
        )
        #expect(columns == 2)
    }

    @Test func columnCountIsAtLeastOne() {
        let narrow = GridInput.columnCount(
            gridWidth: 100,
            thumbnailWidth: 225,
            spacing: 12,
            horizontalPadding: 16
        )
        let unmeasured = GridInput.columnCount(
            gridWidth: 0,
            thumbnailWidth: 225,
            spacing: 12,
            horizontalPadding: 16
        )
        #expect(narrow == 1)
        #expect(unmeasured == 1)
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
