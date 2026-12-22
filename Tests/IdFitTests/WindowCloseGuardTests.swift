import AppKit
import SwiftUI
import Testing

@testable import IdFit

@MainActor
@Suite struct WindowCloseGuardTests {
    @Observable final class Model {
        var title = "one"
        var attached = 0
        var mayClose = false
        var asked = 0
    }

    private struct Host: View {
        let model: Model

        var body: some View {
            Text(model.title)
                .background(
                    WindowCloseGuard(
                        onAttach: { _ in model.attached += 1 },
                        shouldClose: { [title = model.title] _ in
                            model.asked += title == model.title ? 1 : 0
                            return model.mayClose
                        }
                    ))
        }
    }

    private func open(_ model: Model) async throws -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 200, height: 100),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(model: model))
        window.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(20))
        return window
    }

    /// The app crashed on closing a window: SwiftUI updates the view once more
    /// while the window is being torn down, and the window was handed on again
    /// from there. It is told of once, whatever is drawn later.
    @Test func theWindowIsHandedOverOnce() async throws {
        let model = Model()
        let window = try await open(model)
        defer { window.close() }
        #expect(model.attached == 1)
        model.title = "two"
        try await Task.sleep(for: .milliseconds(20))
        #expect(model.attached == 1)
    }

    @Test func closingAsksWithTheLatestAnswerAndThenCloses() async throws {
        let model = Model()
        let window = try await open(model)
        model.title = "two"
        try await Task.sleep(for: .milliseconds(20))

        CloseInterceptor.requestClose(window)
        #expect(model.asked == 1)
        #expect(window.isVisible)

        model.mayClose = true
        window.standardWindowButton(.closeButton)?.performClick(nil)
        #expect(model.asked == 2)
        #expect(!window.isVisible)
    }
}
