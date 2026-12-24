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

    private func makeWindow(_ content: some View) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 1000, height: 700))
        window.orderFront(nil)
        window.layoutIfNeeded()
        return window
    }

    /// Lets SwiftUI finish the update, so the next key press meets its result.
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(200))
    }

    /// Sends the key to the window itself, so it needn't be the active one.
    private func press(_ key: String, in window: NSWindow) {
        guard let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: key,
            charactersIgnoringModifiers: key,
            isARepeat: false,
            keyCode: 0
        ) else { return }
        window.sendEvent(event)
    }
}

private extension NSView {
    func firstSubview<T: NSView>(of type: T.Type) -> T? {
        for view in subviews {
            if let match = view as? T ?? view.firstSubview(of: type) { return match }
        }
        return nil
    }
}
