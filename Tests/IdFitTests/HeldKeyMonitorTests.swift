import AppKit
import Testing

@testable import IdFit

@MainActor
@Suite struct HeldKeyMonitorTests {
    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    /// The monitor in a window of its own, and what it was told.
    @MainActor private final class Keyboard {
        let window: NSWindow
        let view: HeldKeyMonitor.KeyView
        var said: [String] = []

        init(_ key: HeldKeyMonitor.Key) {
            window = KeyWindow(
                contentRect: NSRect(x: -4000, y: -4000, width: 100, height: 100),
                styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            view = HeldKeyMonitor.KeyView(key: key)
            window.contentView = view
            view.enabled = true
            view.onPress = { [unowned self] in said.append("press") }
            view.onRelease = { [unowned self] in said.append("release") }
            view.onCancel = { [unowned self] in said.append("cancel") }
        }

        /// Whether the monitor kept the event to itself.
        @discardableResult
        func send(
            _ type: NSEvent.EventType, _ characters: String = " ", code: UInt16 = 49,
            modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false
        ) throws -> Bool {
            let event = try #require(
                NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: modifiers, timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: isRepeat, keyCode: code))
            return view.handle(event) == nil
        }

        func close() {
            view.stop()
            window.close()
        }
    }

    @Test func aHeldKeyIsPressedOnceAndReleasedOnce() throws {
        let keyboard = Keyboard(.space)
        defer { keyboard.close() }
        #expect(try keyboard.send(.keyDown))
        #expect(try keyboard.send(.keyDown, isRepeat: true))
        #expect(try keyboard.send(.keyUp))
        #expect(keyboard.said == ["press", "release"])
    }

    /// Space opens a page from the grid and is still down when the editor
    /// appears.
    @Test func aKeyHeldSinceBeforeAsksForNothing() throws {
        let keyboard = Keyboard(.space)
        defer { keyboard.close() }
        #expect(try keyboard.send(.keyDown, isRepeat: true))
        try keyboard.send(.keyUp)
        #expect(keyboard.said.isEmpty)
    }

    @Test func otherKeysAndShortcutsPassThrough() throws {
        let keyboard = Keyboard(.space)
        defer { keyboard.close() }
        #expect(try !keyboard.send(.keyDown, "c", code: 8))
        #expect(try !keyboard.send(.keyDown, modifiers: .command))
        #expect(keyboard.said.isEmpty)
    }

    @Test func whatEndsTheHoldLetsGoOfIt() throws {
        let keyboard = Keyboard(.space)
        defer { keyboard.close() }
        try keyboard.send(.keyDown)
        keyboard.view.enabled = false
        #expect(keyboard.said == ["press", "cancel"])
    }
}
