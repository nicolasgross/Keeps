import AVKit
import SwiftUI

/// Plays a video in place with AVKit's controls, without ever taking the
/// keyboard away from the viewer around it.
struct VideoPlayerView: NSViewRepresentable {
    let player: AVPlayer
    /// Called after a click moved the keyboard focus into the player.
    var onFocusTaken: () -> Void = {}

    /// Stops playback and closes the file, which would block ejecting its card.
    static func release(_ player: AVPlayer) {
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    func makeNSView(context: Context) -> UnfocusablePlayerView {
        let view = UnfocusablePlayerView()
        // The floating controls sit higher up and cannot be placed.
        view.controlsStyle = .inline
        // Live Text on paused frames would take clicks and add its own buttons.
        view.allowsVideoFrameAnalysis = false
        view.player = player
        view.onFocusTaken = onFocusTaken
        return view
    }

    func updateNSView(_ view: UnfocusablePlayerView, context: Context) {
        view.player = player
        view.onFocusTaken = onFocusTaken
    }

    static func dismantleNSView(_ view: UnfocusablePlayerView, coordinator: ()) {
        if let player = view.player {
            release(player)
        }
        view.player = nil
    }
}

/// An `AVPlayerView` that gives up the keyboard again when it, or one of its
/// controls, gets it. Otherwise it would handle the arrows and Space itself.
final class UnfocusablePlayerView: AVPlayerView {
    var onFocusTaken: () -> Void = {}
    private var focusObservation: NSKeyValueObservation?

    override var acceptsFirstResponder: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusObservation = window?.observe(\.firstResponder) { [weak self] _, _ in
            // Not while AppKit is still changing the first responder.
            Task { @MainActor [weak self] in
                self?.giveUpFocus()
            }
        }
    }

    private func giveUpFocus() {
        guard let window, let view = window.firstResponder as? NSView, view.isDescendant(of: self) else {
            return
        }
        window.makeFirstResponder(nil)
        onFocusTaken()
    }
}
