import AppKit
import SwiftUI

/// Zooming the page under the pointer: a mouse wheel, a pinch on a trackpad,
/// or a scroll with ⌘ held. A trackpad's own two-finger scroll is left alone
/// to pan the zoomed page, which is what it is for; a mouse has no such
/// gesture, so its wheel zooms and the scroll bars pan.
///
/// SwiftUI has no hook for the scroll wheel, so the events are watched in this
/// window and taken only while the pointer is over the canvas.
struct CanvasZoomMonitor: NSViewRepresentable {
    /// A factor to multiply the zoom by, and where the pointer was, measured
    /// from the canvas's top-left corner.
    var onZoom: (CGFloat, CGPoint) -> Void

    func makeNSView(context: Context) -> ZoomView { ZoomView() }

    func updateNSView(_ view: ZoomView, context: Context) {
        view.onZoom = onZoom
    }

    static func dismantleNSView(_ view: ZoomView, coordinator: ()) { view.stop() }

    final class ZoomView: NSView {
        var onZoom: ((CGFloat, CGPoint) -> Void)?
        private var monitor: Any?

        override var isFlipped: Bool { true }

        /// Only watching: clicks and drags belong to the canvas above.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window else { return event }
            let point = convert(event.locationInWindow, from: nil)
            guard bounds.contains(point) else { return event }
            switch event.type {
            case .magnify:
                onZoom?(1 + event.magnification, point)
                return nil
            case .scrollWheel:
                let zooms = !event.hasPreciseScrollingDeltas || event.modifierFlags.contains(.command)
                guard zooms, event.scrollingDeltaY != 0 else { return event }
                // A wheel notch is a line or so; a trackpad reports points.
                let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 100 : event.scrollingDeltaY / 8
                onZoom?(exp(max(-0.5, min(0.5, delta))), point)
                return nil
            default:
                return event
            }
        }
    }
}
