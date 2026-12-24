import Foundation
import Testing
@testable import Keeps

@Suite("Card scanner")
struct CardScannerTests {
    @Test func scansSupportedPhotosRecursivelyAndSkipsOthers() throws {
        let root = try TestSupport.makeTemporaryDirectory("CardScannerScan")
        defer { TestSupport.remove(root) }

        let jpeg1 = try TestSupport.writeFile(
            at: root.appendingPathComponent("IMG_0001.jpg"),
            contents: "12345"
        )
        _ = try TestSupport.writeFile(at: root.appendingPathComponent("DCIM/100/IMG_0002.JPG"), contents: "123")
        _ = try TestSupport.writeFile(at: root.appendingPathComponent("DCIM/100/IMG_0002.CR3"), contents: "1234567")
        _ = try TestSupport.writeFile(at: root.appendingPathComponent("DCIM/100/notes.txt"), contents: "ignore")
        _ = try TestSupport.writeFile(at: root.appendingPathComponent(".hidden.jpg"), contents: "ignore")
        _ = try TestSupport.writeFile(at: root.appendingPathComponent(".hidden/IMG_0000.jpg"), contents: "ignore")
        _ = try TestSupport.writeFile(at: root.appendingPathComponent("other/IMG_0003.ARW"), contents: "1234")
        _ = try TestSupport.writeFile(at: root.appendingPathComponent("other/IMG_0004.png"), contents: "ignore")

        let files = try CardScanner.scanPhotos(on: root).files

        #expect(files.map(\.baseName).sorted() == ["IMG_0001", "IMG_0002", "IMG_0002", "IMG_0003"])
        // Files are sorted by base name so paired files sit next to each other.
        #expect(files.map(\.baseName) == files.map(\.baseName).sorted())

        let fileNames = files.map(\.url.lastPathComponent)
        #expect(!fileNames.contains("notes.txt"))
        #expect(!fileNames.contains(".hidden.jpg"))
        #expect(!fileNames.contains("IMG_0000.jpg"))
        #expect(!fileNames.contains("IMG_0004.png"))

        let scannedJpeg = files.first { TestSupport.pathsMatch($0.url, jpeg1) }
        #expect(scannedJpeg?.kind == .jpeg)
        #expect(scannedJpeg?.fileSize == 5)

        let kindsByBaseName = Dictionary(grouping: files, by: \.baseName).mapValues { Set($0.map(\.kind)) }
        #expect(kindsByBaseName["IMG_0001"] == [.jpeg])
        #expect(kindsByBaseName["IMG_0002"] == [.jpeg, .raw])
        #expect(kindsByBaseName["IMG_0003"] == [.raw])
    }

    @Test func scansHEIFAndVideosButNotSonyHelperFolders() throws {
        let root = try TestSupport.makeTemporaryDirectory("CardScannerVideo")
        defer { TestSupport.remove(root) }
        let wanted = [
            "a.HEIC", "b.heif", "c.HIF", "d.MOV", "e.mp4", "f.M4V",
            "PRIVATE/M4ROOT/CLIP/C0001.MP4", "SUB/g.mp4", "THMBNL/h.jpg", "M4ROOT/CLIP/SUB/i.mp4",
        ]
        let helpers = ["PRIVATE/M4ROOT/SUB/C0001S03.MP4", "PRIVATE/M4ROOT/THMBNL/C0001T01.JPG"]
        for path in wanted + helpers {
            try TestSupport.writeFile(at: root.appendingPathComponent(path))
        }

        let files = try CardScanner.scanPhotos(on: root).files

        #expect(Set(files.map(\.url.lastPathComponent)) == Set(wanted.map { ($0 as NSString).lastPathComponent }))
        #expect(files.first { $0.baseName == "c" }?.kind == .jpeg)
        #expect(files.first { $0.baseName == "d" }?.kind == .video)
    }

    @Test func unreadableSubfolderIsSkippedAndReported() throws {
        let root = try TestSupport.makeTemporaryDirectory("CardScannerUnreadable")
        let locked = root.appendingPathComponent("locked")
        try TestSupport.writeFile(at: root.appendingPathComponent("a.jpg"))
        try TestSupport.writeFile(at: locked.appendingPathComponent("b.jpg"))
        try TestSupport.writeFile(at: root.appendingPathComponent("z/c.jpg"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            TestSupport.remove(root)
        }
        let result = try CardScanner.scanPhotos(on: root)
        #expect(result.files.map(\.baseName) == ["a", "c"])
        #expect(result.skippedFolders.map(\.lastPathComponent) == ["locked"])
    }

    @Test func scanThrowsForMissingSource() {
        let missing = URL(fileURLWithPath: "/private/tmp/KeepsMissing-\(UUID().uuidString)")
        #expect(throws: CardScannerError.self) {
            _ = try CardScanner.scanPhotos(on: missing)
        }
    }

    @Test func scanThrowsForNonDirectorySource() throws {
        let root = try TestSupport.makeTemporaryDirectory("CardScannerFile")
        defer { TestSupport.remove(root) }
        let file = try TestSupport.writeFile(at: root.appendingPathComponent("photo.jpg"))

        #expect(throws: CardScannerError.self) {
            _ = try CardScanner.scanPhotos(on: file)
        }
    }

    @Test func errorDescriptions() {
        let source = URL(fileURLWithPath: "/Volumes/CARD")
        #expect(CardScannerError.missingSource(source).errorDescription?.contains("no longer exists") == true)
        #expect(CardScannerError.notDirectory(source).errorDescription?.contains("is not a folder or volume") == true)
        let unreadable = CardScannerError.unreadableSource(source, detail: "Permission denied.")
        #expect(unreadable.errorDescription == "Could not read “CARD”: Permission denied.")
    }

    @Test func detectsCameraVolumeByDCIMFolder() throws {
        let root = try TestSupport.makeTemporaryDirectory("CardScannerDCIM")
        defer { TestSupport.remove(root) }
        #expect(!CardScanner.isCameraVolume(root))

        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("DCIM"),
            withIntermediateDirectories: true
        )
        #expect(CardScanner.isCameraVolume(root))
    }
}
