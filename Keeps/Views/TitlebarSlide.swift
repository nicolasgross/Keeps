import SwiftUI
import AppKit

extension View {
    /// Slides the window's title bar, including its toolbar, up out of the
    /// window or back in, with the same timing as the system's sidebar slide.
    /// The close, minimize and zoom buttons stay, except in full screen.
    /// `toolbarVisibility` cannot animate: it hides the title bar in one step.
    func titlebarHidden(_ isHidden: Bool, animated: Bool) -> some View {
        background(TitlebarSlide(isHidden: isHidden, animated: animated))
    }
}

private struct TitlebarSlide: NSViewRepresentable {
    let isHidden: Bool
    let animated: Bool

    func makeNSView(context: Context) -> TitlebarSlideView {
        TitlebarSlideView()
    }

    func updateNSView(_ view: TitlebarSlideView, context: Context) {
        view.setTitlebarHidden(isHidden, animated: animated)
    }
}

/// Invisible view that finds and moves the title bar of the window it is in.
private final class TitlebarSlideView: NSView {
    private static let animationKey = "KeepsTitlebarSlide"
    /// Matches the slide of a NavigationSplitView sidebar.
    private static let duration: TimeInterval = 0.25

    private var isTitlebarHidden = false
    /// Counts slides, so the end of an interrupted one is ignored.
    private var slideCount = 0
    /// The views that are hidden or slide, to bring the same ones back.
    private var slidingViews: [NSView] = []

    /// The view holding the window buttons and the toolbar.
    private var titlebar: NSView? {
        window?.standardWindowButton(.closeButton)?.superview
    }

    /// In full screen, macOS keeps the title bar in a window of its own.
    private var isTitlebarDetached: Bool {
        titlebar?.window !== window
    }

    /// Everything in the title bar but the window buttons. In full screen the
    /// whole title bar, as its window lets no click through to the buttons.
    private func findSlidingViews() -> [NSView] {
        guard let window, let titlebar else { return [] }
        if isTitlebarDetached { return [titlebar] }
        let buttonTypes: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        let buttons: [NSView] = buttonTypes.compactMap { window.standardWindowButton($0) }
        return titlebar.subviews.filter { !$0.isHidden && !buttons.contains($0) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        let center = NotificationCenter.default
        let names = [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification]
        for name in names {
            center.removeObserver(self, name: name, object: nil)
            if let newWindow {
                center.addObserver(self, selector: #selector(fullScreenDidChange), name: name, object: newWindow)
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // A window reopened with a photo still open gets its toolbar only now.
        Task { @MainActor [weak self] in
            self?.updateSlidingViews()
        }
    }

    /// The title bar changes windows with full screen, so set it up again.
    @objc private func fullScreenDidChange(_ notification: Notification) {
        updateSlidingViews()
    }

    private func updateSlidingViews() {
        if isTitlebarHidden {
            slidingViews.forEach { $0.isHidden = false }
            slidingViews = findSlidingViews()
            slidingViews.forEach { $0.isHidden = true }
        }
        updateClickThrough()
    }

    /// In full screen, the title bar's own window is on top of ours. Even with
    /// a hidden title bar it would catch the clicks meant for the viewer's
    /// buttons, so it lets them through.
    private func updateClickThrough() {
        guard isTitlebarDetached, let titlebarWindow = titlebar?.window else { return }
        titlebarWindow.ignoresMouseEvents = isTitlebarHidden
    }

    func setTitlebarHidden(_ isHidden: Bool, animated: Bool) {
        guard isHidden != isTitlebarHidden else { return }
        isTitlebarHidden = isHidden
        // Without a window yet, `viewDidMoveToWindow` hides the title bar.
        guard titlebar != nil else { return }
        slideCount += 1
        updateClickThrough()
        // Not while they still slide back in: the same ones turn around.
        if slidingViews.isEmpty {
            slidingViews = findSlidingViews()
        }

        guard animated else {
            finishSlide()
            return
        }
        let slideID = slideCount
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.slideCount == slideID else { return }
                self.finishSlide()
            }
        }
        slidingViews.forEach { slide($0, out: isHidden) }
        CATransaction.commit()
    }

    private func finishSlide() {
        for view in slidingViews {
            // A hidden view takes no clicks above the photo.
            view.isHidden = isTitlebarHidden
            view.layer?.removeAnimation(forKey: Self.animationKey)
        }
        if !isTitlebarHidden {
            slidingViews = []
        }
    }

    private func slide(_ view: NSView, out isHidden: Bool) {
        view.isHidden = false
        guard let layer = view.layer else { return }
        let keyPath = "transform.translation.y"
        let height = view.bounds.height
        let hiddenOffset = view.superview?.isFlipped == true ? -height : height
        // An interrupted slide turns around from where it is.
        let isSliding = layer.animation(forKey: Self.animationKey) != nil
        let currentOffset = isSliding
            ? layer.presentation()?.value(forKeyPath: keyPath) as? CGFloat
            : nil

        // Only the drawing moves. The view keeps its frame, so window layout
        // and toolbar updates cannot conflict with the slide.
        let slide = CABasicAnimation(keyPath: keyPath)
        slide.fromValue = currentOffset ?? (isHidden ? 0 : hiddenOffset)
        slide.toValue = isHidden ? hiddenOffset : 0
        slide.duration = Self.duration
        slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        slide.fillMode = .forwards
        slide.isRemovedOnCompletion = false
        layer.add(slide, forKey: Self.animationKey)
    }
}
