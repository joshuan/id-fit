import AppKit
import SwiftUI

/// Lets a window be asked before it closes — by its close button or ⌘W.
///
/// SwiftUI has no say-so over closing, and the window's delegate is SwiftUI's
/// own: replacing or wrapping it left SwiftUI's controller to be released and
/// windows that would no longer close at all. So the guard stands in front of
/// the two ways a person closes a window instead — the close button, whose
/// target it takes over, and the File menu's Close, which asks
/// `CloseInterceptor.requestClose(_:)` — and once it agrees it closes the
/// window the way the button would have, delegate and all.
struct WindowCloseGuard: NSViewRepresentable {
    /// Told which window the guard ended up in.
    var onAttach: (NSWindow) -> Void = { _ in }
    /// Answers whether the window may close now. Returning false and closing
    /// it later, once some work is done, is what `close` is for.
    let shouldClose: (_ close: @escaping @MainActor () -> Void) -> Bool

    func makeNSView(context: Context) -> GuardView {
        GuardView()
    }

    func updateNSView(_ view: GuardView, context: Context) {
        view.interceptor.shouldClose = shouldClose
        view.onAttach = onAttach
        view.interceptor.takeOverCloseButton()
    }

    final class GuardView: NSView {
        let interceptor = CloseInterceptor()
        var onAttach: (NSWindow) -> Void = { _ in }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Told once, as the view arrives, and never from an update: the last
            // of those comes while the window is being torn down, `window` still
            // names it then, and a weak reference to a window on its way out is
            // a crash.
            guard let window else { return }
            onAttach(window)
            interceptor.attach(to: window)
        }
    }
}

@MainActor
final class CloseInterceptor: NSObject {
    var shouldClose: ((_ close: @escaping @MainActor () -> Void) -> Bool)?
    private weak var window: NSWindow?

    func attach(to window: NSWindow) {
        self.window = window
        takeOverCloseButton()
    }

    /// Done again on every update, in case the button was given back.
    func takeOverCloseButton() {
        guard let button = window?.standardWindowButton(.closeButton), button.target !== self else { return }
        button.target = self
        button.action = #selector(closeClicked(_:))
    }

    @objc private func closeClicked(_ sender: Any?) {
        requestClose()
    }

    /// The File menu's Close: the guarded window — known by whom its close
    /// button answers to — asks first, any other closes as it always did.
    static func requestClose(_ window: NSWindow) {
        if let interceptor = window.standardWindowButton(.closeButton)?.target as? CloseInterceptor {
            interceptor.requestClose()
        } else {
            window.performClose(nil)
        }
    }

    private func requestClose() {
        if shouldClose?({ [weak self] in self?.closeNow() }) ?? true { closeNow() }
    }

    /// SwiftUI still gets its say, as it would through `performClose`.
    private func closeNow() {
        guard let window else { return }
        guard window.delegate?.windowShouldClose?(window) ?? true else { return }
        window.close()
    }
}
