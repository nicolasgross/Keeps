import Foundation
import Testing
@testable import Keeps

/// Thread-safe collector for progress callbacks fired off the main actor.
nonisolated private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [(Int, Int)] = []

    func record(completed: Int, total: Int) {
        lock.withLock { recorded.append((completed, total)) }
    }

    var values: [(Int, Int)] {
        lock.withLock { recorded }
    }
}

@Suite("Photo file actions")
struct PhotoFileActionsTests {
    @Test func exportsFilesAndReportsProgress() async throws {
        let root = try TestSupport.makeTemporaryDirectory("ExportSuccess")
        defer { TestSupport.remove(root) }
        let source = root.appendingPathComponent("source")
        let destination = root.appendingPathComponent("destination")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        let jpegURL = try TestSupport.writeFile(at: source.appendingPathComponent("a.jpg"), contents: "jpeg-data")
        let rawURL = try TestSupport.writeFile(at: source.appendingPathComponent("b.cr3"), contents: "raw-data")
        let files = [
            PhotoFile(url: jpegURL, kind: .jpeg, fileSize: nil),
            PhotoFile(url: rawURL, kind: .raw, fileSize: nil),
        ]
        let recorder = ProgressRecorder()

        let result = await PhotoFileActions.export(files, to: destination) { completed, total in
            recorder.record(completed: completed, total: total)
        }

        #expect(!result.cancelled)
        #expect(result.exportedFiles == ["a.jpg", "b.cr3"])
        #expect(result.exportedCount == 2)
        #expect(result.failedCount == 0)
        #expect(result.failedFiles.isEmpty)
        #expect(result.destination == destination)
        #expect(recorder.values.map(\.0) == [1, 2])
        #expect(recorder.values.map(\.1) == [2, 2])

        let exportedJPEG = try Data(contentsOf: destination.appendingPathComponent("a.jpg"))
        let exportedRAW = try Data(contentsOf: destination.appendingPathComponent("b.cr3"))
        #expect(String(decoding: exportedJPEG, as: UTF8.self) == "jpeg-data")
        #expect(String(decoding: exportedRAW, as: UTF8.self) == "raw-data")
    }

    @Test func addsNumericSuffixWhenNamesCollide() async throws {
        let root = try TestSupport.makeTemporaryDirectory("ExportCollisions")
        defer { TestSupport.remove(root) }
        let sourceA = root.appendingPathComponent("sourceA")
        let sourceB = root.appendingPathComponent("sourceB")
        let destination = root.appendingPathComponent("destination")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        try TestSupport.writeFile(at: destination.appendingPathComponent("photo.jpg"), contents: "existing")
        let firstURL = try TestSupport.writeFile(at: sourceA.appendingPathComponent("photo.jpg"), contents: "first")
        let secondURL = try TestSupport.writeFile(at: sourceB.appendingPathComponent("photo.jpg"), contents: "second")
        let files = [
            PhotoFile(url: firstURL, kind: .jpeg, fileSize: nil),
            PhotoFile(url: secondURL, kind: .jpeg, fileSize: nil),
        ]

        let result = await PhotoFileActions.export(files, to: destination)

        #expect(result.exportedFiles == ["photo 2.jpg", "photo 3.jpg"])
        #expect(result.failedCount == 0)
        let existing = try Data(contentsOf: destination.appendingPathComponent("photo.jpg"))
        let copiedFirst = try Data(contentsOf: destination.appendingPathComponent("photo 2.jpg"))
        let copiedSecond = try Data(contentsOf: destination.appendingPathComponent("photo 3.jpg"))
        #expect(String(decoding: existing, as: UTF8.self) == "existing")
        #expect(String(decoding: copiedFirst, as: UTF8.self) == "first")
        #expect(String(decoding: copiedSecond, as: UTF8.self) == "second")
    }

    @Test func suffixesKeepPairsTogetherAndUnrelatedFilesApart() async throws {
        let root = try TestSupport.makeTemporaryDirectory("ExportPairs")
        defer { TestSupport.remove(root) }
        let destination = root.appendingPathComponent("destination")
        try TestSupport.writeFile(at: destination.appendingPathComponent("Q.JPG"))
        let files = try ["A/P.JPG", "B/P.RW2", "A/Q.JPG", "A/Q.RW2"].map {
            PhotoFile(
                url: try TestSupport.writeFile(at: root.appendingPathComponent($0)),
                kind: $0.hasSuffix("JPG") ? .jpeg : .raw,
                fileSize: nil
            )
        }
        let result = await PhotoFileActions.export(files, to: destination)
        #expect(result.exportedFiles == ["P.JPG", "P 2.RW2", "Q 2.JPG", "Q 2.RW2"])
        #expect(result.failedCount == 0)
    }

    @Test func recordsFailuresWithoutStoppingOtherFiles() async throws {
        let root = try TestSupport.makeTemporaryDirectory("ExportFailure")
        defer { TestSupport.remove(root) }
        let source = root.appendingPathComponent("source")
        let destination = root.appendingPathComponent("destination")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        let validURL = try TestSupport.writeFile(at: source.appendingPathComponent("valid.jpg"), contents: "ok")
        let missingURL = source.appendingPathComponent("missing.cr3")
        let files = [
            PhotoFile(url: validURL, kind: .jpeg, fileSize: nil),
            PhotoFile(url: missingURL, kind: .raw, fileSize: nil),
        ]

        let result = await PhotoFileActions.export(files, to: destination)

        #expect(result.exportedFiles == ["valid.jpg"])
        #expect(result.exportedCount == 1)
        #expect(result.failedCount == 1)
        #expect(result.failedFiles.first?.fileName == "missing.cr3")
        #expect(result.failedFiles.first?.reason.isEmpty == false)
        #expect(!result.cancelled)
        #expect(FileManager.default.fileExists(atPath: destination.appendingPathComponent("valid.jpg").path))
        #expect(!FileManager.default.fileExists(atPath: destination.appendingPathComponent("missing.cr3").path))
    }

    @Test func cancelledTaskStopsBeforeCopying() async throws {
        let root = try TestSupport.makeTemporaryDirectory("ExportCancel")
        defer { TestSupport.remove(root) }
        let source = root.appendingPathComponent("source")
        let destination = root.appendingPathComponent("destination")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        let urlA = try TestSupport.writeFile(at: source.appendingPathComponent("a.jpg"), contents: "a")
        let urlB = try TestSupport.writeFile(at: source.appendingPathComponent("b.jpg"), contents: "b")
        let files = [
            PhotoFile(url: urlA, kind: .jpeg, fileSize: nil),
            PhotoFile(url: urlB, kind: .jpeg, fileSize: nil),
        ]

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await PhotoFileActions.export(files, to: destination)
        }
        let result = await task.value

        #expect(result.cancelled)
        #expect(result.requestedCount == 2)
        #expect(result.exportedCount == 0)
        #expect(result.failedCount == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
    }

    @Test func cancellationFlagStartsFalseAndStaysCancelled() {
        let flag = CancellationFlag()
        #expect(!flag.isCancelled)
        flag.cancel()
        #expect(flag.isCancelled)
        flag.cancel()
        #expect(flag.isCancelled)
    }

    @Test func exportFailureIdentifiersAreUnique() {
        let first = PhotoExportFailure(fileName: "a.jpg", reason: "r")
        let second = PhotoExportFailure(fileName: "a.jpg", reason: "r")
        #expect(first.id != second.id)
    }
}
