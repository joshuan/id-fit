import AppKit
import SwiftUI
import Testing

@testable import IdFit

/// The editor's canvas drawn to pixels: with Space held it has to show the
/// page as it comes out, not as it is framed.
@MainActor
@Suite struct ResultCanvasTests {
    private struct Host: View {
        let store: DocumentStore
        @State private var zoom: CGFloat = 1
        @State private var selection = PageSelection()

        var body: some View {
            if let page = store.state.pages.first {
                PageEditorView(
                    store: store, page: page, targets: [page.id], selection: $selection, zoom: $zoom, onClose: {})
            }
        }
    }

    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    /// Red all over, but for a green sheet lying in the middle as a trapezium.
    private static let sheet = DocumentQuad(
        topLeft: CGPoint(x: 0.4, y: 0.3), topRight: CGPoint(x: 0.6, y: 0.3),
        bottomRight: CGPoint(x: 0.75, y: 0.7), bottomLeft: CGPoint(x: 0.25, y: 0.7))

    private func addScan(to folder: ScanFolder) throws {
        let side: CGFloat = 800
        let context = try #require(
            CGContext(
                data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0,
                space: PageRenderer.sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1))
        context.addLines(between: Self.sheet.corners.map { CGPoint(x: $0.x * side, y: (1 - $0.y) * side) })
        context.fillPath()
        try ImageWriter.write(
            try #require(context.makeImage()), to: folder.file("scan.png"), type: .png, inheritingMetadataFrom: nil)
    }

    /// Fractions of red and green in the canvas, left of the small result.
    private func colours(of view: NSView) throws -> (red: Double, green: Double) {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        var red = 0.0, green = 0.0, count = 0.0
        for x in stride(from: 0, to: bitmap.pixelsWide * 3 / 4, by: 8) {
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 8) {
                guard let colour = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                count += 1
                if colour.redComponent > 0.3, colour.greenComponent < 0.35 { red += 1 }
                if colour.greenComponent > 0.6, colour.redComponent < 0.6 { green += 1 }
            }
        }
        return (red / count, green / count)
    }

    /// SwiftUI draws when it gets round to it, which on a loaded machine is
    /// not soon.
    private func wait(for view: NSView, until isRight: (Double, Double) -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        var seen = try colours(of: view)
        while !isRight(seen.red, seen.green) {
            try #require(ContinuousClock.now < deadline, "saw \(seen)")
            try await Task.sleep(for: .milliseconds(20))
            seen = try colours(of: view)
        }
    }

    /// By way of the application, where the key monitors listen.
    private func space(_ type: NSEvent.EventType, in window: NSWindow) throws {
        NSApp.sendEvent(
            try #require(
                NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: " ",
                    charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)))
    }

    @Test func holdingSpaceShowsTheStraightenedSheetAlone() async throws {
        let folder = try ScanFolder("result")
        try addScan(to: folder)
        let store = await folder.open()
        store.setQuad(Self.sheet, forPageID: store.state.pages[0].id)

        let window = KeyWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 1000, height: 900),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: Host(store: store).frame(width: 1000, height: 900))
        window.contentView = view
        window.orderFrontRegardless()
        defer { window.close() }

        // Framing: the sheet among what will be cropped away.
        try await wait(for: view) { red, green in red > 0.15 && green > 0.03 }
        // The result: the sheet, squared up, and next to nothing around it.
        try space(.keyDown, in: window)
        try await wait(for: view) { red, green in red < 0.02 && green > 0.25 }
        try space(.keyUp, in: window)
        try await wait(for: view) { red, green in red > 0.15 }
    }
}
