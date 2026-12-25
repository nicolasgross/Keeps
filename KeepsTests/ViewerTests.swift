import AVKit
import SwiftUI
import Testing
@testable import Keeps

/// Drives the real window content with key presses. SwiftUI may keep calling
/// key handlers of an earlier update, which tests of the model can't notice.
@Suite(.serialized)
struct ViewerTests {
    @Test func keysActOnTheShownPhoto() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        for name in ["A.JPG", "B.JPG", "D.JPG"] {
            try TestSupport.writeFile(at: folder.appendingPathComponent(name))
        }
        let model = GalleryModel(defaults: defaults)
        model.addFolderSources([folder])
        #expect(await TestSupport.waitUntil { !model.isScanning && model.shots.count == 3 })
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }
        var shown: String? { model.sortedShots.first { $0.id == model.openShotID }?.baseName }
        var picked: [String] { model.pickedShotList.map(\.baseName).sorted() }

        model.openShotID = model.sortedShots[0].id
        // The viewer takes the keyboard shortly after it appears.
        try #require(await TestSupport.waitUntil {
            press("l", in: window)
            return shown == "B"
        })
        await settle()
        press("l", in: window)
        #expect(await TestSupport.waitUntil { shown == "D" })
        await settle()
        press("p", in: window)
        #expect(await TestSupport.waitUntil { picked == ["D"] })

        // A photo that is added while the viewer is open.
        try TestSupport.writeFile(at: folder.appendingPathComponent("C.JPG"))
        model.refreshSelectedSource()
        #expect(await TestSupport.waitUntil { model.shots.count == 4 })
        await settle()
        press("h", in: window)
        #expect(await TestSupport.waitUntil { shown == "C" })
        await settle()
        press("p", in: window)
        #expect(await TestSupport.waitUntil { picked == ["C", "D"] })

        // The card or folder goes away with the photo open.
        model.selectVolume(nil)
        #expect(model.openShotID == nil)
        await settle()
    }

    @Test func switchingTheFormatKeepsTheZoomedArea() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        // The same stripe in both: green in the RAW picture, and blue in the
        // 16:9 JPEG that the camera cropped out of it.
        try writeStripe(.green, at: folder.appendingPathComponent("A.RW2"), height: 800)
        try writeStripe(.blue, at: folder.appendingPathComponent("A.JPG"), height: 675)
        let model = GalleryModel(defaults: defaults)
        model.addFolderSources([folder])
        #expect(await TestSupport.waitUntil { !model.isScanning && model.shots.count == 1 })
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }

        model.openShotID = try #require(model.shots.first?.id)
        try #require(await TestSupport.waitUntil { stripeWidth(.blue, in: window) > 0 })
        // Until the sidebar has slid out.
        try? await Task.sleep(for: .milliseconds(600))
        let fitted = stripeWidth(.blue, in: window)
        for _ in 0..<4 {
            press("+", in: window)
            await settle()
        }
        let zoomed = stripeWidth(.blue, in: window)
        #expect(zoomed > fitted * 2)

        press("v", in: window)
        #expect(await TestSupport.waitUntil { stripeWidth(.green, in: window) > 0 })
        await settle()
        #expect(abs(stripeWidth(.green, in: window) - zoomed) <= 3)
        press("v", in: window)
        #expect(await TestSupport.waitUntil { stripeWidth(.blue, in: window) > 0 })
        await settle()
        #expect(abs(stripeWidth(.blue, in: window) - zoomed) <= 3)
    }

    @Test func showsBothFormatsInFullResolution() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        // Larger than the preview, which is shown first.
        try TestSupport.writeImage(
            at: folder.appendingPathComponent("A.RW2"), type: .jpeg, width: 3200, height: 2000
        ) { _ in }
        try TestSupport.writeImage(
            at: folder.appendingPathComponent("A.JPG"), type: .jpeg, width: 3000, height: 2000
        ) { _ in }
        let model = GalleryModel(defaults: defaults)
        model.addFolderSources([folder])
        #expect(await TestSupport.waitUntil { !model.isScanning && model.shots.count == 1 })
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }
        func shownWidth() -> Int? {
            (window.contentView?.firstSubview(of: SurfaceView.self)?.layer?.contents as? IOSurface)?.width
        }

        model.openShotID = try #require(model.shots.first?.id)
        #expect(await TestSupport.waitUntil { shownWidth() == 3000 })
        press("v", in: window)
        #expect(await TestSupport.waitUntil { shownWidth() == 3200 })
        press("v", in: window)
        #expect(await TestSupport.waitUntil { shownWidth() == 3000 })
    }

    @Test func actualSizeZoomShowsPixelForPixel() {
        let window = CGSize(width: 1000, height: 1000)
        let photo = CGSize(width: 6000, height: 4000)
        #expect(abs(FullScreenViewer.actualSizeZoom(of: photo, in: window, displayScale: 1) - 6) < 0.001)
        #expect(abs(FullScreenViewer.actualSizeZoom(of: photo, in: window, displayScale: 2) - 3) < 0.001)
        // Already enlarged to fit.
        let small = CGSize(width: 500, height: 400)
        #expect(FullScreenViewer.actualSizeZoom(of: small, in: window, displayScale: 1) < 1)
    }

    /// Otherwise only half of the sidebar shows until the end of its slide,
    /// when it jumps into place.
    @Test func sidebarSlidesInWithinANarrowWindow() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        try writeStripe(.blue, at: folder.appendingPathComponent("A.JPG"), height: 800)
        let model = GalleryModel(defaults: defaults)
        model.addFolderSources([folder])
        #expect(await TestSupport.waitUntil { !model.isScanning && model.shots.count == 1 })
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }
        window.setContentSize(window.contentMinSize)
        let columns = try #require(window.contentView?.firstSubview(of: NSSplitView.self)?.arrangedSubviews)
        let sidebar = try #require(columns.first)
        let detail = try #require(columns.last)

        model.openShotID = try #require(model.shots.first?.id)
        #expect(await TestSupport.waitUntil { sidebar.isHidden })
        await settle()
        model.openShotID = nil
        // With Reduce Motion, as on GitHub, the sidebar appears without a slide.
        let slides = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var overflow: CGFloat = 0
        var slideWidths: Set<CGFloat> = []
        #expect(await TestSupport.waitUntil {
            overflow = max(overflow, detail.frame.maxX - window.frame.width)
            slideWidths.insert(sidebar.frame.width)
            return !sidebar.isHidden && sidebar.frame.width >= 180 && (slideWidths.count > 2 || !slides)
        })
        #expect(overflow <= 1)
    }

    @Test func zoomFactorOnlyDependsOnDifferentAspectRatios() {
        let raw = CGSize(width: 2560, height: 1707)
        let tall = CGSize(width: 1000, height: 2000)
        let wide = CGSize(width: 2000, height: 500)
        // The same ratio, also at another size.
        #expect(abs(FullScreenViewer.zoomFactor(fromRAW: raw, toDeveloped: raw, in: wide) - 1) < 0.001)
        #expect(abs(FullScreenViewer.zoomFactor(
            fromRAW: raw, toDeveloped: CGSize(width: 1500, height: 1000), in: wide
        ) - 1) < 0.001)
        // A 16:9 crop has the full width: it already fits a tall window alike,
        // but is enlarged to fill the height of a wide one.
        let cropped = CGSize(width: 1600, height: 900)
        #expect(abs(FullScreenViewer.zoomFactor(fromRAW: raw, toDeveloped: cropped, in: tall) - 1) < 0.001)
        #expect(abs(FullScreenViewer.zoomFactor(fromRAW: raw, toDeveloped: cropped, in: wide) - 0.84375) < 0.001)
    }

    @Test func smallestWindowHasRoomForTheVideoControls() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        try await TestSupport.writeVideo(at: folder.appendingPathComponent("A.MOV"))
        let model = GalleryModel(defaults: defaults)
        model.addFolderSources([folder])
        #expect(await TestSupport.waitUntil { !model.isScanning && model.shots.count == 1 })
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }

        window.setContentSize(NSSize(width: 600, height: 500))
        await settle()
        let width = window.frame.width
        #expect(width == FullScreenViewer.minWidth)

        model.openShotID = try #require(model.shots.first?.id)
        #expect(await TestSupport.waitUntil {
            window.contentView?.firstSubview(of: AVPlayerView.self) != nil
        })
        // Until the sidebar has slid out.
        try? await Task.sleep(for: .milliseconds(600))
        let playerView = try #require(window.contentView?.firstSubview(of: AVPlayerView.self))
        // All but the padding around the video.
        #expect(playerView.frame.width == width - 32)

        // Neither the info sidebar nor the returning sidebar widens the window.
        model.showsPhotoInfo = true
        await settle()
        #expect(window.frame.width == width)
        model.openShotID = nil
        try? await Task.sleep(for: .milliseconds(600))
        #expect(window.frame.width == width)
    }

    @Test func bottomBarKeepsItsHeightInTheSmallestWindow() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        // The second name is too long for the bar.
        for name in ["DSC04230", String(repeating: "Long name ", count: 12)] {
            for type in ["JPG", "ARW"] {
                _ = try TestSupport.writeFile(at: folder.appendingPathComponent("\(name).\(type)"))
            }
        }
        let model = GalleryModel(defaults: defaults)
        model.addFolderSources([folder])
        #expect(await TestSupport.waitUntil { !model.isScanning && model.shots.count == 2 })
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }

        var heights: Set<CGFloat> = []
        for shot in model.sortedShots {
            model.openShotID = shot.id
            for showsInfo in [false, true] {
                model.showsPhotoInfo = showsInfo
                try? await Task.sleep(for: .milliseconds(600))
                // The smallest window with the sidebar, and without it.
                for width in [FullScreenViewer.minWidth, 100] {
                    window.setContentSize(NSSize(width: width, height: 600))
                    await settle()
                    let content = try #require(window.contentView)
                    #expect(content.firstSubview(of: NSSegmentedControl.self) != nil || width == 100)
                    // The Keep button is centered in the bar, above the path. It
                    // is cut off when the bar doesn't fit.
                    let keepButton = try #require(content.firstSubview(of: NSButton.self, where: { button in
                        let frame = button.convert(button.bounds, to: nil)
                        return frame.minX == 16 && frame.maxY < 120
                    }))
                    heights.insert(keepButton.convert(keepButton.bounds, to: nil).midY.rounded())
                }
            }
        }
        #expect(heights.count == 1)
        model.openShotID = nil
        await settle()
    }

    @Test func playerIsTransparentUntilItsFirstFrame() async throws {
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        let url = folder.appendingPathComponent("A.MOV")
        try await TestSupport.writeVideo(at: url)
        let player = AVPlayer()
        let window = makeWindow(VideoPlayerView(player: player))
        defer { window.close() }
        let playerView = try #require(window.contentView?.firstSubview(of: AVPlayerView.self))

        #expect(playerView.alphaValue == 0)
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        #expect(await TestSupport.waitUntil { playerView.alphaValue == 1 })
        #expect(playerView.isReadyForDisplay)
    }

    @Test func keepsScreenWorksByKeyboard() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        let model = try await makeModel(showing: ["A", "B", "C"], in: folder, defaults: defaults)
        for shot in model.sortedShots {
            model.togglePick(shot)
        }
        model.showingSelectedPhotos = true
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }
        await settle()
        var shown: String? { model.sortedShots.first { $0.id == model.openShotID }?.baseName }
        var current: String? { model.sortedShots.first { $0.id == model.galleryCurrentShotID }?.baseName }
        var picked: [String] { model.pickedShotList.map(\.baseName) }

        model.openViewer(for: model.sortedShots[0].id)
        // The viewer takes the keyboard shortly after it appears.
        try #require(await TestSupport.waitUntil {
            press("l", in: window)
            return shown == "B"
        })
        await settle()
        press("p", in: window)
        #expect(await TestSupport.waitUntil { picked == ["A", "C"] })
        await settle()
        // The removed Keep stays on screen while the viewer is open.
        #expect(shown == "B")

        press("\u{1b}", keyCode: 53, in: window)
        #expect(await TestSupport.waitUntil { model.openShotID == nil })
        await settle()
        // The next remaining Keep is selected, and the grid has the keyboard.
        #expect(current == "C")
        #expect(await TestSupport.waitUntil {
            press("h", in: window)
            return current == "A"
        })
        await settle()
        #expect(await TestSupport.waitUntil {
            press("l", in: window)
            return current == "C"
        })
        #expect(model.openShotID == nil)
    }

    @Test func keyboardMovesBetweenGalleryAndViewer() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        let model = try await makeModel(showing: ["A", "B", "C"], in: folder, defaults: defaults)
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }
        await settle()
        var shown: String? { model.sortedShots.first { $0.id == model.openShotID }?.baseName }
        var current: String? { model.sortedShots.first { $0.id == model.galleryCurrentShotID }?.baseName }

        // The grid only has the keyboard once a viewer was closed.
        model.openViewer(for: model.sortedShots[0].id)
        try #require(await TestSupport.waitUntil {
            press("l", in: window)
            return shown == "B"
        })
        await settle()
        press("\u{1b}", keyCode: 53, in: window)
        #expect(await TestSupport.waitUntil { model.openShotID == nil })
        await settle()
        #expect(current == "B")
        #expect(await TestSupport.waitUntil {
            press("l", in: window)
            return current == "C"
        })
        #expect(model.openShotID == nil)
        await settle()

        press("\r", keyCode: 36, in: window)
        #expect(await TestSupport.waitUntil { shown == "C" })
        await settle()
        #expect(await TestSupport.waitUntil {
            press("h", in: window)
            return shown == "B"
        })
        // The grid behind did not get the key.
        #expect(current == "C")
        model.openShotID = nil
        await settle()
    }

    @Test func keepingInTheViewerAndGridWithTheNotKeptFilter() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        let model = try await makeModel(showing: ["A", "B", "C"], in: folder, defaults: defaults)
        model.keepFilter = .notKept
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }
        await settle()
        var shown: String? { model.sortedShots.first { $0.id == model.openShotID }?.baseName }
        var current: String? { model.sortedShots.first { $0.id == model.galleryCurrentShotID }?.baseName }
        var picked: [String] { model.pickedShotList.map(\.baseName) }

        model.openViewer(for: model.sortedShots[0].id)
        // The viewer takes the keyboard shortly after it appears.
        try #require(await TestSupport.waitUntil {
            press("p", in: window)
            await settle()
            return picked == ["A"]
        })
        // The kept photo stays on screen, and browsing goes on from it.
        #expect(shown == "A")
        press("l", in: window)
        #expect(await TestSupport.waitUntil { shown == "B" })
        await settle()
        press("h", in: window)
        #expect(await TestSupport.waitUntil { shown == "A" })
        await settle()

        press("\u{1b}", keyCode: 53, in: window)
        #expect(await TestSupport.waitUntil { model.openShotID == nil })
        await settle()
        #expect(model.sortedShots.map(\.baseName) == ["B", "C"])
        #expect(current == "B")

        // Space keeps one photo after another until none are left.
        #expect(await TestSupport.waitUntil {
            press(" ", keyCode: 49, in: window)
            return current == "C"
        })
        await settle()
        press(" ", keyCode: 49, in: window)
        #expect(await TestSupport.waitUntil { model.sortedShots.isEmpty })
        await settle()
        #expect(picked == ["A", "B", "C"])

        // The grid that returns has the keyboard again.
        model.togglePick(try #require(model.pickedShotList.first))
        model.togglePick(try #require(model.pickedShotList.first))
        await settle()
        #expect(await TestSupport.waitUntil {
            press("l", in: window)
            return current == "A"
        })
        await settle()

        // So does one that was emptied by keeping in the viewer.
        model.togglePick(try #require(model.shots.first { $0.baseName == "B" }))
        await settle()
        let last = try #require(model.sortedShots.first)
        model.openViewer(for: last.id)
        await settle()
        model.togglePickForCommandShots()
        #expect(await TestSupport.waitUntil {
            press("\u{1b}", keyCode: 53, in: window)
            return model.openShotID == nil
        })
        await settle()
        #expect(model.sortedShots.isEmpty)
        model.togglePick(last)
        await settle()
        #expect(await TestSupport.waitUntil {
            press("l", in: window)
            return current == "A"
        })
    }

    @Test func aReturningGridLeavesTheKeyboardWhereItWas() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        let model = try await makeModel(showing: ["A", "B"], in: folder, defaults: defaults)
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }
        await settle()

        // The keyboard is in the sidebar, as after a click there.
        let sidebar = try #require(window.contentView?.firstSubview(of: NSTableView.self))
        #expect(window.makeFirstResponder(sidebar))
        await settle()
        // There are no videos, so the grid goes and comes back.
        model.mediaFilter = .videos
        await settle()
        model.mediaFilter = .all
        await settle()
        press("l", in: window)
        await settle()
        #expect(model.galleryCurrentShotID == nil)
    }

    /// As a click into the empty part of the sidebar does.
    @Test func deselectingInTheSidebarKeepsTheFolderOpen() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        let model = try await makeModel(showing: ["A"], in: folder, defaults: defaults)
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }
        await settle()

        let sidebar = try #require(window.contentView?.firstSubview(of: NSTableView.self))
        let row = sidebar.selectedRow
        #expect(row >= 0)
        sidebar.deselectAll(nil)
        await settle()
        #expect(model.selectedVolume == folder)
        #expect(sidebar.selectedRow == row)

        // Without anything to show, no row is selected in its place.
        model.removeFolderSource(folder)
        await settle()
        #expect(model.selectedVolume == nil)
        #expect(!model.showingSelectedPhotos)
        #expect(sidebar.selectedRow == -1)
    }

    @Test func theImportSheetNeedsOnlyReturn() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        let fake = FakeLibrary()
        let model = try await makeModel(keeping: ["A.JPG"], in: folder, defaults: defaults, fake: fake)
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }
        await settle()

        model.chooseImportAlbum()
        try #require(await TestSupport.waitUntil { window.attachedSheet != nil })
        await settle()
        let sheet = try #require(window.attachedSheet)
        // The default button gets Return as a key equivalent.
        #expect(sheet.performKeyEquivalent(with: try #require(keyDown("\r", keyCode: 36, in: sheet))))

        #expect(await TestSupport.waitUntil { fake.albumTitle == "Keeps" && !model.isImporting })
        #expect(await TestSupport.waitUntil { window.attachedSheet == nil })
        model.selectVolume(nil)
    }

    @Test func oneSheetLeadsFromTheAlbumThroughTheProgressToTheReport() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        let fake = FakeLibrary()
        fake.isHeld = true
        let model = try await makeModel(keeping: ["A.JPG", "bad.JPG"], in: folder, defaults: defaults, fake: fake)
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }
        await settle()

        model.chooseImportAlbum()
        try #require(await TestSupport.waitUntil { window.attachedSheet != nil })
        await settle()
        let sheet = try #require(window.attachedSheet)
        let width = sheet.frame.width

        model.confirmImport(toAlbum: "Trip")
        await settle()
        #expect(model.isImporting)
        #expect(window.attachedSheet === sheet)
        #expect(sheet.frame.width == width)
        // The window can't be closed, which would quit the app.
        window.performClose(nil)
        await settle()
        #expect(window.isVisible)
        #expect(window.attachedSheet === sheet)

        fake.isHeld = false
        #expect(await TestSupport.waitUntil { !model.isImporting })
        await settle()
        #expect(model.importResult != nil)
        #expect(window.attachedSheet === sheet)
        #expect(sheet.frame.width == width)

        // Done closes it.
        #expect(sheet.performKeyEquivalent(with: try #require(keyDown("\r", keyCode: 36, in: sheet))))
        #expect(await TestSupport.waitUntil { window.attachedSheet == nil })
        #expect(model.importResult == nil)
        model.selectVolume(nil)
    }

    @Test(arguments: [false, true])
    func theSheetClosesWithAFinishedOrCancelledImport(isCancelled: Bool) async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        let fake = FakeLibrary()
        fake.isHeld = true
        // A video is a batch of its own, so there is one left to cancel.
        let model = try await makeModel(keeping: ["A.JPG", "B.MOV"], in: folder, defaults: defaults, fake: fake)
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }
        await settle()

        model.importSelected()
        try #require(await TestSupport.waitUntil { window.attachedSheet != nil })
        await settle()
        if isCancelled {
            // Esc presses Cancel.
            let sheet = try #require(window.attachedSheet)
            #expect(sheet.performKeyEquivalent(with: try #require(keyDown("\u{1b}", keyCode: 53, in: sheet))))
        } else {
            fake.isHeld = false
        }

        #expect(await TestSupport.waitUntil { !model.isImporting && window.attachedSheet == nil })
        #expect(model.statusNotice?.kind == (isCancelled ? .cancellation : .success))
        model.selectVolume(nil)
    }

    @Test func aVeryShortExportLeavesNoSheetOpen() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        let destination = try TestSupport.makeTemporaryDirectory("ShortExport")
        defer { TestSupport.remove(destination) }
        let model = try await makeModel(keeping: ["A.JPG"], in: folder, defaults: defaults, fake: FakeLibrary())
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }
        await settle()

        model.exportSelected(to: destination)
        #expect(await TestSupport.waitUntil { !model.isExporting })
        await settle()
        #expect(await TestSupport.waitUntil { window.attachedSheet == nil })
        #expect(FileManager.default.fileExists(atPath: destination.appendingPathComponent("A.JPG").path))
        model.selectVolume(nil)
    }

    @Test func anImportThatFailsAtOnceKeepsItsReportOnScreen() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        let model = try await makeModel(keeping: ["bad.JPG"], in: folder, defaults: defaults, fake: FakeLibrary())
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }
        await settle()

        model.importSelected()
        #expect(await TestSupport.waitUntil { !model.isImporting })
        await settle()
        #expect(model.importResult != nil)
        #expect(window.attachedSheet != nil)
        model.dismissTransferSheet()
        #expect(await TestSupport.waitUntil { window.attachedSheet == nil })
        model.selectVolume(nil)
    }

    @Test func refusedAccessIsShownInTheSheet() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        let fake = FakeLibrary()
        fake.accessError = PhotoImporterError.libraryNotAvailable
        let model = try await makeModel(keeping: ["A.JPG"], in: folder, defaults: defaults, fake: fake)
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }
        await settle()

        model.chooseImportAlbum()
        try #require(await TestSupport.waitUntil { window.attachedSheet != nil })
        await settle()
        #expect(model.importError != nil)

        let sheet = try #require(window.attachedSheet)
        #expect(sheet.performKeyEquivalent(with: try #require(keyDown("\r", keyCode: 36, in: sheet))))
        #expect(await TestSupport.waitUntil { window.attachedSheet == nil })
        #expect(model.importError == nil)
        model.selectVolume(nil)
    }

    @Test func bothGridsShowTheSameNumberOfPhotosPerRow() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        for name in ["A", "B", "C", "D", "E", "F"] {
            try writeStripe(.green, at: folder.appendingPathComponent("\(name).JPG"), height: 800)
        }
        let model = GalleryModel(defaults: defaults, photoLibrary: FakeLibrary())
        // Four of these just fit beside the sidebar.
        model.thumbnailSize = 170
        model.addFolderSources([folder])
        #expect(await TestSupport.waitUntil { !model.isScanning && model.shots.count == 6 })
        for shot in model.sortedShots {
            model.togglePick(shot)
        }
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }
        var size = window.contentMinSize
        // Without a trackpad, macOS shows scroll bars that take up space.
        if NSScroller.preferredScrollerStyle == .legacy {
            size.width += NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
        }
        window.setContentSize(size)

        #expect(await TestSupport.waitUntil { thumbnailsPerRow(in: window) == 4 })
        model.showingSelectedPhotos = true
        await settle()
        #expect(await TestSupport.waitUntil { thumbnailsPerRow(in: window) == 4 })
    }

    @Test func keepsScreenFitsTheSmallestWindow() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        // Long names must not push the footer apart.
        let names = ["DSC04230", String(repeating: "Long name ", count: 12)]
        let model = try await makeModel(showing: names, in: folder, defaults: defaults)
        for shot in model.sortedShots {
            model.togglePick(shot)
        }
        model.showingSelectedPhotos = true
        let window = makeWindow(ContentView(model: model))
        defer { window.close() }

        window.setContentSize(window.contentMinSize)
        await settle()
        #expect(window.frame.width == FullScreenViewer.minWidth)
        let content = try #require(window.contentView)
        // SwiftUI draws Export and Import itself, but gives each a small view
        // of the button's size. Nothing else that small is along the bottom.
        let buttons = content.subviews(of: NSView.self) { view in
            view.frame.height < 40 && (0..<60).contains(view.convert(view.bounds, to: nil).minY)
        }.map { $0.convert($0.bounds, to: content) }
        try #require(buttons.count == 2)
        for button in buttons {
            #expect(content.bounds.contains(button))
        }
        #expect(!buttons[0].intersects(buttons[1]))
    }

    /// A model showing a folder with one stand-in JPEG per name. Its imports
    /// never reach Photos.
    private func makeModel(showing names: [String], in folder: URL, defaults: UserDefaults) async throws -> GalleryModel {
        try await TestSupport.makeModel(
            showing: names.map { "\($0).JPG" }, in: folder, defaults: defaults, photoLibrary: FakeLibrary()
        )
    }

    /// A model showing a folder with these files, all of them kept.
    private func makeModel(
        keeping fileNames: [String], in folder: URL, defaults: UserDefaults, fake: FakeLibrary
    ) async throws -> GalleryModel {
        let model = try await TestSupport.makeModel(
            showing: fileNames, in: folder, defaults: defaults, photoLibrary: fake
        )
        for shot in model.shots {
            model.togglePick(shot)
        }
        return model
    }

    private func makeWindow(_ content: some View) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 1000, height: 700))
        window.orderFront(nil)
        window.layoutIfNeeded()
        return window
    }

    private enum StripeColor { case green, blue }

    /// Writes a black picture, 1200 pixels wide, with a stripe in the middle.
    private func writeStripe(_ color: StripeColor, at url: URL, height: Int) throws {
        try TestSupport.writeImage(at: url, type: .jpeg, width: 1200, height: height) { context in
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: height))
            context.setFillColor(red: 0, green: color == .green ? 1 : 0, blue: color == .blue ? 1 : 0, alpha: 1)
            context.fill(CGRect(x: 540, y: 0, width: 120, height: height))
        }
    }

    /// Width in pixels of the stripe as the window draws it.
    private func stripeWidth(_ color: StripeColor, in window: NSWindow) -> Int {
        guard let view = window.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 0 }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return (0..<bitmap.pixelsWide).count { x in
            isStripe(color, in: bitmap, x: x, y: bitmap.pixelsHigh / 2)
        }
    }

    private func isStripe(_ color: StripeColor, in bitmap: NSBitmapImageRep, x: Int, y: Int) -> Bool {
        guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
        return color == .green
            ? pixel.greenComponent > 0.6 && pixel.blueComponent < 0.5
            : pixel.blueComponent > 0.6 && pixel.greenComponent < 0.5
    }

    /// Number of thumbnails with a green stripe that the window draws side by side.
    private func thumbnailsPerRow(in window: NSWindow) -> Int {
        guard let view = window.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 0 }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        // Close enough together to meet every row of thumbnails.
        let counts = stride(from: 0, to: bitmap.pixelsHigh, by: 40).map { y in
            let row = (0..<bitmap.pixelsWide).map { isStripe(.green, in: bitmap, x: $0, y: y) }
            return zip(row, row.dropFirst()).count { !$0 && $1 }
        }
        return counts.max() ?? 0
    }

    /// Lets SwiftUI finish the update, so the next key press meets its result.
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(200))
    }

    /// Sends the key to the window itself, so it needn't be the active one.
    private func press(_ key: String, keyCode: UInt16 = 0, in window: NSWindow) {
        guard let event = keyDown(key, keyCode: keyCode, in: window) else { return }
        window.sendEvent(event)
    }

    private func keyDown(_ key: String, keyCode: UInt16, in window: NSWindow) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: key,
            charactersIgnoringModifiers: key,
            isARepeat: false,
            keyCode: keyCode
        )
    }
}

private extension NSView {
    func subviews<T: NSView>(of type: T.Type, where matches: (T) -> Bool = { _ in true }) -> [T] {
        subviews.flatMap { view in
            let own = (view as? T).map { matches($0) ? [$0] : [] } ?? []
            return own + view.subviews(of: type, where: matches)
        }
    }

    func firstSubview<T: NSView>(of type: T.Type, where matches: (T) -> Bool = { _ in true }) -> T? {
        subviews(of: type, where: matches).first
    }
}
