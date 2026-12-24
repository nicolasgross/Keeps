import IOSurface
import SwiftUI

/// Draws a photo in full resolution. `Image` is not suited for that: Core
/// Animation keeps its own copy of every large picture it was given, even after
/// it is gone, while it draws a surface directly.
struct FullSizeImageView: NSViewRepresentable {
    let surface: IOSurface

    func makeNSView(context: Context) -> SurfaceView {
        SurfaceView()
    }

    func updateNSView(_ view: SurfaceView, context: Context) {
        view.layer?.contents = surface
    }

    static func dismantleNSView(_ view: SurfaceView, coordinator: ()) {
        view.layer?.contents = nil
    }
}

final class SurfaceView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.contentsGravity = .resize
        // Fine patterns would flicker in a picture that is much larger than the window.
        layer?.minificationFilter = .trilinear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Clicks and drags belong to the viewer.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
