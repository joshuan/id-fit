import AppKit
import SwiftUI

/// A key that means something for as long as it is held, which a menu's key
/// equivalent cannot tell from a tap. Monitors only this editor's window,
/// leaving text input alone.
struct HeldKeyMonitor: NSViewRepresentable {
    /// A key by its place on the keyboard, and by what it types for layouts
    /// that put the letter elsewhere.
    struct Key {
        let code: UInt16
        let characters: Set<String>

        /// The physical key also works with the Russian keyboard layout.
        static let c = Key(code: 8, characters: ["c", "с"])
        static let space = Key(code: 49, characters: [" "])

        func matches(_ event: NSEvent) -> Bool {
            event.keyCode == code || characters.contains(event.charactersIgnoringModifiers?.lowercased() ?? "")
        }
    }

    let key: Key
    var enabled: Bool
    var onPress: () -> Void
    var onRelease: () -> Void
    var onCancel: () -> Void

    func makeNSView(context: Context) -> KeyView { KeyView(key: key) }

    func updateNSView(_ view: KeyView, context: Context) {
        view.onPress = onPress
        view.onRelease = onRelease
        view.onCancel = onCancel
        view.enabled = enabled
    }

    static func dismantleNSView(_ view: KeyView, coordinator: ()) { view.stop() }

    final class KeyView: NSView {
        private let key: Key
        var enabled = false {
            didSet { if !enabled { cancel() } }
        }
        var onPress: (() -> Void)?
        var onRelease: (() -> Void)?
        var onCancel: (() -> Void)?
        private var monitor: Any?
        private var pressed = false

        init(key: Key) {
            self.key = key
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            NotificationCenter.default.addObserver(
                self, selector: #selector(lostFocus),
                name: NSWindow.didResignKeyNotification, object: window)
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) {
                [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            NotificationCenter.default.removeObserver(self)
            cancel()
        }

        @objc private func lostFocus() { cancel() }

        private func cancel() {
            guard pressed else { return }
            pressed = false
            onCancel?()
        }

        /// Nil when the event was this key's and is dealt with.
        func handle(_ event: NSEvent) -> NSEvent? {
            guard enabled, let window, window.isKeyWindow, event.window === window else { return event }
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if !modifiers.isEmpty || window.firstResponder is NSTextView || window.attachedSheet != nil {
                cancel()
                return event
            }
            guard event.type == .keyDown || event.type == .keyUp else { return event }
            guard key.matches(event) else { return event }
            if event.type == .keyDown {
                // A repeat without a press belongs to a key held since before
                // this began: Space opens a page from the grid, and keeping it
                // down a moment longer asks for nothing here.
                if !pressed, !event.isARepeat {
                    pressed = true
                    onPress?()
                }
                return nil
            }
            if event.type == .keyUp, pressed {
                pressed = false
                onRelease?()
                return nil
            }
            return event
        }
    }
}
