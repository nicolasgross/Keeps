import SwiftUI
import AppKit

extension View {
    /// Slides the window's title bar, including its toolbar, up out of the
    /// window or back in, with the same timing as the system's sidebar slide.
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

    /// The view holding the window buttons and the toolbar.
    private var titlebar: NSView? {
        window?.standardWindowButton(.closeButton)?.superview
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

    /// The title bar changes windows with full screen, so set it up again.
    @objc private func fullScreenDidChange(_ notification: Notification) {
        if isTitlebarHidden {
            titlebar?.isHidden = true
        }
        updateClickThrough()
    }

    /// In full screen, macOS keeps the title bar in a window of its own on top
    /// of ours. Even with a hidden title bar that window would catch the clicks
    /// meant for the viewer's buttons, so it lets them through.
    private func updateClickThrough() {
        guard let titlebarWindow = titlebar?.window, titlebarWindow !== window else { return }
        titlebarWindow.ignoresMouseEvents = isTitlebarHidden
    }

    func setTitlebarHidden(_ isHidden: Bool, animated: Bool) {
        guard isHidden != isTitlebarHidden, let titlebar else { return }
        isTitlebarHidden = isHidden
        slideCount += 1
        updateClickThrough()

        guard animated, let layer = titlebar.layer else {
            titlebar.layer?.removeAnimation(forKey: Self.animationKey)
            titlebar.isHidden = isHidden
            return
        }

        let keyPath = "transform.translation.y"
        let height = titlebar.bounds.height
        let hiddenOffset = titlebar.superview?.isFlipped == true ? -height : height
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

        titlebar.isHidden = false
        let slideID = slideCount
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak titlebar] in
            MainActor.assumeIsolated {
                guard let self, self.slideCount == slideID else { return }
                // A hidden view takes no clicks above the photo.
                titlebar?.isHidden = self.isTitlebarHidden
                titlebar?.layer?.removeAnimation(forKey: Self.animationKey)
            }
        }
        layer.add(slide, forKey: Self.animationKey)
        CATransaction.commit()
    }
}
