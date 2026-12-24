import Foundation
import Testing
@testable import Keeps

@Suite("Models")
struct ModelsTests {
    // MARK: ImportMode

    @Test func importModeOrderAndNames() {
        #expect(ImportMode.allCases == [.jpegOnly, .rawOnly, .both])
        #expect(ImportMode.jpegOnly.displayName == "JPEG or HEIF")
        #expect(ImportMode.rawOnly.displayName == "RAW")
        #expect(ImportMode.both.displayName == "RAW+JPEG/HEIF")
        #expect(ImportMode.allCases.map(\.id) == ["jpegOnly", "rawOnly", "both"])
    }

    @Test func importModeWants() {
        #expect(ImportMode.jpegOnly.wants(.jpeg))
        #expect(!ImportMode.jpegOnly.wants(.raw))
        #expect(!ImportMode.rawOnly.wants(.jpeg))
        #expect(ImportMode.rawOnly.wants(.raw))
        #expect(ImportMode.both.wants(.jpeg))
        #expect(ImportMode.both.wants(.raw))
        #expect(ImportMode.allCases.allSatisfy { $0.wants(.video) })
    }

    // MARK: PhotoFile

    @Test func photoFileNamesAndFormatNames() {
        let card = URL(fileURLWithPath: "/Volumes/CARD")
        let jpeg = PhotoFile(url: card.appendingPathComponent("P1000123.JPG"), kind: .jpeg, fileSize: nil)
        #expect(jpeg.baseName == "P1000123")
        #expect(jpeg.rawFormatName == nil)
        #expect(jpeg.formatDisplayName == "JPEG (.JPG)")

        let raw = PhotoFile(url: card.appendingPathComponent("P1000123.CR3"), kind: .raw, fileSize: nil)
        #expect(raw.baseName == "P1000123")
        #expect(raw.rawFormatName == "Canon CR3")
        #expect(raw.formatDisplayName == "Canon CR3 (.CR3)")

        let lowerCase = PhotoFile(url: card.appendingPathComponent("IMG_1.arw"), kind: .raw, fileSize: nil)
        #expect(lowerCase.rawFormatName == "Sony ARW")
        #expect(lowerCase.formatDisplayName == "Sony ARW (.ARW)")

        let unknownRaw = PhotoFile(url: card.appendingPathComponent("IMG_2.XYZ"), kind: .raw, fileSize: nil)
        #expect(unknownRaw.rawFormatName == "RAW")
        #expect(unknownRaw.formatDisplayName == "RAW (.XYZ)")

        let extensionlessJPEG = PhotoFile(url: card.appendingPathComponent("JPEGFILE"), kind: .jpeg, fileSize: nil)
        #expect(extensionlessJPEG.formatDisplayName == "JPEG")

        let extensionlessRAW = PhotoFile(url: card.appendingPathComponent("RAWFILE"), kind: .raw, fileSize: nil)
        #expect(extensionlessRAW.rawFormatName == "RAW")
        #expect(extensionlessRAW.formatDisplayName == "RAW")
    }

    @Test func photoFileKindsAndExtensions() {
        #expect(PhotoFile.Kind.allCases == [.jpeg, .raw, .video])
        #expect(PhotoFile.Kind.jpeg.displayName == "JPEG")
        #expect(PhotoFile.Kind.raw.displayName == "RAW")

        #expect(PhotoFile.jpegExtensions == ["jpg", "jpeg"])
        #expect(PhotoFile.photoExtensions.contains("jpg"))
        #expect(PhotoFile.photoExtensions.contains("jpeg"))
        #expect(PhotoFile.photoExtensions.contains("cr3"))
        #expect(PhotoFile.photoExtensions.contains("nef"))
        #expect(!PhotoFile.photoExtensions.contains("png"))
    }

    @Test func photoFileFormattedSize() {
        let card = URL(fileURLWithPath: "/Volumes/CARD")
        let withSize = PhotoFile(url: card.appendingPathComponent("A.JPG"), kind: .jpeg, fileSize: 2_500_000)
        #expect(withSize.formattedSize == Int64(2_500_000).formattedFileSize)

        let withoutSize = PhotoFile(url: card.appendingPathComponent("B.JPG"), kind: .jpeg, fileSize: nil)
        #expect(withoutSize.formattedSize == nil)
    }

    // MARK: Shot

    @Test func shotFormatsAndFiles() {
        let both = TestSupport.makeShot(baseName: "IMG_0001")
        #expect(both.hasBoth)
        #expect(both.formatLabel == "RAW+JPEG")
        #expect(both.thumbnailFile?.kind == .jpeg)
        #expect(both.files.map(\.kind) == [.jpeg, .raw])
        #expect(both.file(kind: .jpeg)?.kind == .jpeg)
        #expect(both.file(kind: .raw)?.kind == .raw)
        #expect(both.availableModes == ImportMode.allCases)

        let jpegOnly = TestSupport.makeShot(baseName: "IMG_0002", hasRAW: false)
        #expect(!jpegOnly.hasBoth)
        #expect(jpegOnly.formatLabel == "JPEG")
        #expect(jpegOnly.thumbnailFile?.kind == .jpeg)
        #expect(jpegOnly.files.map(\.kind) == [.jpeg])
        #expect(jpegOnly.availableModes == [.jpegOnly])

        let rawOnly = TestSupport.makeShot(baseName: "IMG_0003", hasJPEG: false)
        #expect(!rawOnly.hasBoth)
        #expect(rawOnly.formatLabel == "RAW")
        #expect(rawOnly.thumbnailFile?.kind == .raw)
        #expect(rawOnly.files.map(\.kind) == [.raw])
        #expect(rawOnly.availableModes == [.rawOnly])
    }

    @Test func shotThumbnailPreference() {
        let both = TestSupport.makeShot(baseName: "IMG_0001")
        #expect(both.thumbnailFile(preferring: .jpeg)?.kind == .jpeg)
        #expect(both.thumbnailFile(preferring: .raw)?.kind == .raw)

        let jpegOnly = TestSupport.makeShot(baseName: "IMG_0002", hasRAW: false)
        #expect(jpegOnly.thumbnailFile(preferring: .raw)?.kind == .jpeg)
        #expect(jpegOnly.thumbnailFile(preferring: .jpeg)?.kind == .jpeg)

        let rawOnly = TestSupport.makeShot(baseName: "IMG_0003", hasJPEG: false)
        #expect(rawOnly.thumbnailFile(preferring: .jpeg)?.kind == .raw)
        #expect(rawOnly.thumbnailFile(preferring: .raw)?.kind == .raw)
    }

    @Test func shotFileSizeSummaries() {
        let both = TestSupport.makeShot(baseName: "IMG_0001", jpegSize: 1_000, rawSize: 2_000)
        #expect(both.fileSizeSummary == "\(Int64(2_000).formattedFileSize) + \(Int64(1_000).formattedFileSize)")
        #expect(both.fileSizeDetails == "RAW \(Int64(2_000).formattedFileSize) · JPEG \(Int64(1_000).formattedFileSize)")

        let noSizes = TestSupport.makeShot(baseName: "IMG_0002", jpegSize: nil, rawSize: nil)
        #expect(noSizes.fileSizeSummary == nil)
        #expect(noSizes.fileSizeDetails == nil)

        let oneSize = TestSupport.makeShot(baseName: "IMG_0003", jpegSize: 1_000, rawSize: nil)
        #expect(oneSize.fileSizeSummary == Int64(1_000).formattedFileSize)
        #expect(oneSize.fileSizeDetails == "JPEG \(Int64(1_000).formattedFileSize)")
    }

    @Test func shotIdentityAndSourceName() {
        let cardA = URL(fileURLWithPath: "/Volumes/CARD_A")
        let cardB = URL(fileURLWithPath: "/Volumes/CARD_B")
        let shotA = TestSupport.makeShot(baseName: "IMG_0001", source: cardA)
        let shotB = TestSupport.makeShot(baseName: "IMG_0001", source: cardB)

        #expect(shotA.id != shotB.id)
        #expect(shotA.id == TestSupport.makeShot(baseName: "IMG_0001", source: cardA).id)
        #expect(shotA.sourceName == "CARD_A")
    }

    // MARK: Enums & notices

    @Test func sortAndThumbnailFormatLabels() {
        #expect(SortOrder.allCases == [.name, .date])
        #expect(SortOrder.name.displayName == "Name")
        #expect(SortOrder.date.displayName == "Date")

        #expect(ThumbnailFormat.allCases == [.jpeg, .raw])
        #expect(ThumbnailFormat.jpeg.displayName == "JPEG or HEIF")
        #expect(ThumbnailFormat.raw.displayName == "RAW")
    }

    @Test func statusNoticeKindImages() {
        #expect(StatusNotice.Kind.success.systemImage == "checkmark.circle.fill")
        #expect(StatusNotice.Kind.cancellation.systemImage == "xmark.circle.fill")
    }

    @Test func formatSummaryCountsAndSizesEachFormat() {
        let first = TestSupport.makeShot(baseName: "A", jpegSize: 1_000, rawSize: 2_000)
        let second = TestSupport.makeShot(baseName: "B", rawSize: 5_000, hasJPEG: false)
        let files = first.files + second.files

        #expect(files.formatSummary == "2 RAWs (\(Int64(7_000).formattedFileSize)) · 1 JPEG (\(Int64(1_000).formattedFileSize))")
        #expect(second.files.formatSummary == "1 RAW (\(Int64(5_000).formattedFileSize))")
        #expect([PhotoFile]().formatSummary == nil)
    }

    // MARK: HEIF & video

    private func file(_ name: String) throws -> PhotoFile {
        let url = URL(fileURLWithPath: "/Volumes/CARD/\(name)")
        return PhotoFile(url: url, kind: try #require(PhotoFile.kind(forExtension: url.pathExtension)), fileSize: 1_000)
    }

    @Test func kindsByExtension() {
        for ext in ["jpg", "JPEG", "heic", "HEIF", "Hif"] {
            #expect(PhotoFile.kind(forExtension: ext) == .jpeg)
        }
        for ext in ["mov", "MP4", "m4v"] {
            #expect(PhotoFile.kind(forExtension: ext) == .video)
        }
        #expect(PhotoFile.kind(forExtension: "CR3") == .raw)
        #expect(PhotoFile.kind(forExtension: "png") == nil)
    }

    @Test func heifFilesAndShotsAreNamedHEIF() throws {
        let heif = try file("A.HIF")
        let jpeg = try file("B.JPG")
        #expect(heif.formatName == "HEIF")
        #expect(heif.formatDisplayName == "HEIF (.HIF)")

        let source = URL(fileURLWithPath: "/Volumes/CARD")
        let pair = Shot(source: source, baseName: "A", jpeg: heif, raw: try file("A.CR3"))
        let single = Shot(source: source, baseName: "A", jpeg: heif, raw: nil)
        #expect(pair.formatLabel == "RAW+HEIF")
        #expect(single.formatLabel == "HEIF")
        #expect(pair.fileSizeDetails?.contains("HEIF ") == true)
        #expect(ImportMode.allCases.map { $0.displayName(for: [pair]) } == ["HEIF", "RAW", "RAW+HEIF"])

        let other = Shot(source: source, baseName: "B", jpeg: jpeg, raw: nil)
        #expect(ImportMode.jpegOnly.displayName(for: [pair, other]) == "JPEG or HEIF")
        #expect(ImportMode.both.displayName(for: [pair, other]) == "RAW+JPEG/HEIF")
    }

    @Test func videoShot() {
        let shot = TestSupport.makeVideoShot(baseName: "C0001")
        #expect(shot.formatLabel == "VIDEO")
        #expect(shot.files.map(\.kind) == [.video])
        #expect(shot.thumbnailFile?.kind == .video)
        #expect(shot.thumbnailFile(preferring: .raw)?.kind == .video)
        #expect(shot.file(kind: .video) == shot.video)
        #expect(shot.availableModes.isEmpty)
        #expect(shot.id.variant == "C0001.MOV")
        #expect(shot.fileSizeSummary == Int64(3_000).formattedFileSize)
    }

    @Test func formatSummaryListsHEIFAndVideos() throws {
        let files = [try file("a.mov"), try file("b.mp4"), try file("c.heic"), try file("d.jpg"), try file("e.arw")]
        let one = Int64(1_000).formattedFileSize
        #expect(files.formatSummary
            == "1 RAW (\(one)) · 1 JPEG (\(one)) · 1 HEIF (\(one)) · 2 videos (\(Int64(2_000).formattedFileSize))")
    }

    @Test func countSummaryNamesPhotosAndVideos() {
        let photo = TestSupport.makeShot(baseName: "A")
        let video = TestSupport.makeVideoShot(baseName: "B")
        #expect([Shot]().countSummary == "0 photos")
        #expect([photo].countSummary == "1 photo")
        #expect([video].countSummary == "1 video")
        #expect([photo, photo, video, video, video].countSummary == "2 photos, 3 videos")
        #expect([video, video].countSummary == "2 videos")
    }
}
