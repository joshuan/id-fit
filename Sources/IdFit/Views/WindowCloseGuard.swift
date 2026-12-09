import AppKit
import SwiftUI

/// Lets a window be asked before it closes — by its close button, ⌘W, or
/// anything else that goes through `performClose`.
///
/// SwiftUI has no say-so over closing, and it owns the window's delegate. So
/// the delegate is wrapped rather than replaced: `CloseInterceptor` answers
/// `windowShouldClose` and hands every other message on to SwiftUI's own,
/// which keeps working as if nothing stood in between.
struct WindowCloseGuard: NSViewRepresentable {
    /// Answers whether the window may close now. Returning false and closing
    /// it later, once some work is done, is what `close` is for.
    let shouldClose: (_ close: @escaping @MainActor () -> Void) -> Bool

    func makeNSView(context: Context) -> GuardView {
        GuardView()
    }

    func updateNSView(_ view: GuardView, context: Context) {
        view.interceptor.shouldClose = shouldClose
        view.install()
    }

    final class GuardView: NSView {
        let interceptor = CloseInterceptor()

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            install()
        }

        /// Again on every update: should SwiftUI ever hand the window a new
        /// delegate, the wrapper goes back around that one.
        func install() {
            guard let window, window.delegate !== interceptor else { return }
            interceptor.original = window.delegate
            window.delegate = interceptor
        }
    }
}

final class CloseInterceptor: NSObject, NSWindowDelegate {
    /// SwiftUI's delegate. Weak, as `NSWindow.delegate` itself is: SwiftUI
    /// keeps it alive, and this must not keep it beyond that.
    nonisolated(unsafe) weak var original: (any NSWindowDelegate)?
    var shouldClose: ((_ close: @escaping @MainActor () -> Void) -> Bool)?
    /// Set once the window has been let go, so the close that follows the
    /// work is not asked about a second time.
    private var isReleased = false

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if !isReleased, let shouldClose {
            let allowed = shouldClose { [weak self, weak sender] in
                self?.isReleased = true
                sender?.performClose(nil)
            }
            guard allowed else { return false }
        }
        return original?.windowShouldClose?(sender) ?? true
    }

    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || (original?.responds(to: selector) ?? false)
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
        if let original, original.responds(to: selector) { return original }
        return super.forwardingTarget(for: selector)
    }
}
