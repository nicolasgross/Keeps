import AppKit
import Foundation
import Testing
@testable import Keeps

@Suite("App lifecycle")
struct AppLifecycleTests {
    // MARK: Quit warning

    @Test func quitWarningIsNilWhenIdle() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = GalleryModel(defaults: defaults)
        #expect(AppDelegate.quitWarning(for: model) == nil)
    }

    @Test func quitWarningForOnePick() throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = GalleryModel(defaults: defaults)
        model.pickedShots = [TestSupport.makeShot(baseName: "A").id]
        let warning = try #require(AppDelegate.quitWarning(for: model))
        #expect(warning.title == "Quit with 1 Keep?")
        #expect(warning.message.hasPrefix("Your Keep is only stored for this session."))
    }

    @Test func quitWarningForSeveralPicks() throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = GalleryModel(defaults: defaults)
        model.pickedShots = [
            TestSupport.makeShot(baseName: "A").id,
            TestSupport.makeShot(baseName: "B").id
        ]
        let warning = try #require(AppDelegate.quitWarning(for: model))
        #expect(warning.title == "Quit with 2 Keeps?")
        #expect(warning.message.hasPrefix("Your 2 Keeps are only stored for this session."))
    }

    @Test func quitWarningWhileImporting() throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = GalleryModel(defaults: defaults)
        model.isImporting = true
        let warning = try #require(AppDelegate.quitWarning(for: model))
        #expect(warning.title == "Quit Keeps while importing?")
        #expect(warning.message.contains("Photos not yet imported will be left out."))
        #expect(warning.message.contains("may be missing from the album"))
        #expect(!warning.message.contains("Keeps"))
    }

    @Test func quitWarningWhileExporting() throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = GalleryModel(defaults: defaults)
        model.isExporting = true
        let warning = try #require(AppDelegate.quitWarning(for: model))
        #expect(warning.title == "Quit Keeps while exporting?")
        #expect(warning.message.contains("Files not yet copied will be left out"))
        #expect(warning.message.contains("may be incomplete"))
        #expect(!warning.message.contains("Keeps"))
    }

    @Test func quitWarningWhileImportingWithPicksMentionsPicks() throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = GalleryModel(defaults: defaults)
        model.isImporting = true
        model.pickedShots = [TestSupport.makeShot(baseName: "A").id]
        let warning = try #require(AppDelegate.quitWarning(for: model))
        #expect(warning.title == "Quit Keeps while importing?")
        #expect(warning.message.hasSuffix("Your Keeps and per-photo import settings will be lost too."))
    }

    // MARK: Menu rules

    @Test func thumbnailStepStaysInsideRange() {
        let range = GalleryModel.thumbnailSizeRange
        #expect(KeepsMenuRules.thumbnailSize(stepping: 225, by: 25, range: range) == 250)
        #expect(KeepsMenuRules.thumbnailSize(stepping: 225, by: -25, range: range) == 200)
        #expect(KeepsMenuRules.thumbnailSize(stepping: 390, by: 25, range: range) == 400)
        #expect(KeepsMenuRules.thumbnailSize(stepping: 110, by: -25, range: range) == 100)
        #expect(KeepsMenuRules.thumbnailSize(stepping: 400, by: 25, range: range) == 400)
        #expect(KeepsMenuRules.thumbnailSize(stepping: 100, by: -25, range: range) == 100)
    }

    @Test func sharedImportModesKeepOnlyModesEveryShotCanUse() {
        let both = TestSupport.makeShot(baseName: "A")
        let jpegOnly = TestSupport.makeShot(baseName: "B", hasRAW: false)
        let rawOnly = TestSupport.makeShot(baseName: "C", hasJPEG: false)

        #expect(KeepsMenuRules.sharedImportModes(for: []).isEmpty)
        #expect(KeepsMenuRules.sharedImportModes(for: [both]) == ImportMode.allCases)
        #expect(KeepsMenuRules.sharedImportModes(for: [both, jpegOnly]) == [.jpegOnly])
        #expect(KeepsMenuRules.sharedImportModes(for: [jpegOnly, rawOnly]).isEmpty)
    }

    @Test func commonImportModeOnlyWhenAllShotsAgree() {
        let a = TestSupport.makeShot(baseName: "A")
        let b = TestSupport.makeShot(baseName: "B")
        let modes: [String: ImportMode] = ["A": .rawOnly, "B": .rawOnly]
        #expect(KeepsMenuRules.commonImportMode(for: []) { _ in .both } == nil)
        #expect(KeepsMenuRules.commonImportMode(for: [a, b]) { modes[$0.baseName] ?? .both } == .rawOnly)

        let mixed: [String: ImportMode] = ["A": .both, "B": .jpegOnly]
        #expect(KeepsMenuRules.commonImportMode(for: [a, b]) { mixed[$0.baseName] ?? .both } == nil)
    }

    @Test func pickTitleReflectsWhetherAllShotsAreKept() {
        let a = TestSupport.makeShot(baseName: "A")
        let b = TestSupport.makeShot(baseName: "B")
        let keptA: Set<Shot.ID> = [a.id]
        let keptAll: Set<Shot.ID> = [a.id, b.id]

        #expect(KeepsMenuRules.pickTitle(for: [], isPicked: { _ in true }) == "Keep")
        #expect(KeepsMenuRules.pickTitle(for: [a, b], isPicked: { keptA.contains($0.id) }) == "Keep")
        #expect(KeepsMenuRules.pickTitle(for: [a, b], isPicked: { keptAll.contains($0.id) }) == "Remove from Keeps")
    }

    // MARK: Volume monitor

    /// Counts callbacks from a monitor wired to a private notification center.
    @MainActor
    private final class Harness {
        let center = NotificationCenter()
        let monitor: VolumeMonitor
        var calls = 0

        init() {
            monitor = VolumeMonitor(center: center)
            monitor.onVolumesChanged = { [unowned self] in
                self.calls += 1
            }
        }
    }

    private static let volumeNotifications: [Notification.Name] = [
        NSWorkspace.didMountNotification,
        NSWorkspace.didUnmountNotification,
        NSWorkspace.didRenameVolumeNotification
    ]

    @Test func eachVolumeNotificationTriggersCallbackOnce() async {
        for name in Self.volumeNotifications {
            let harness = Harness()
            harness.monitor.start()
            harness.center.post(name: name, object: nil)
            let delivered = await TestSupport.waitUntil { harness.calls == 1 }
            #expect(delivered, "No callback for \(name.rawValue)")
            try? await Task.sleep(for: .milliseconds(50))
            #expect(harness.calls == 1, "Callback count for \(name.rawValue)")
            harness.monitor.stop()
        }
    }

    @Test func repeatedStartDoesNotDuplicateCallbacks() async {
        let harness = Harness()
        harness.monitor.start()
        harness.monitor.start()
        harness.center.post(name: NSWorkspace.didMountNotification, object: nil)
        let delivered = await TestSupport.waitUntil { harness.calls >= 1 }
        #expect(delivered)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(harness.calls == 1)
        harness.monitor.stop()
    }

    @Test func nothingFiresAfterStop() async {
        let harness = Harness()
        harness.monitor.start()
        harness.monitor.stop()
        for name in Self.volumeNotifications {
            harness.center.post(name: name, object: nil)
        }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(harness.calls == 0)
    }
}
