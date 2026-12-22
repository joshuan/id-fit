import AppKit
import SwiftUI
import Testing

@testable import IdFit

/// The canvases under a real pointer: hosted in a window nobody sees, with
/// mouse events sent to it the way AppKit sends them.
///
/// Geometry can be right on paper and still miss — a layer is carried into
/// place by an offset, and a gesture attached on the wrong side of it answers
/// somewhere else on the page. Only a drag tells.
@MainActor
@Suite(.serialized) struct CanvasGestureTests {
    /// A square canvas over a square scan, so a hundredth of the scan is four
    /// points.
    private static let side: CGFloat = 400

    @Observable final class Editor {
        var crop: CropRect?
        var quad: DocumentQuad?
        var drawn: CropRect?
        var parts: [DocumentQuad] = []

        init(crop: CropRect? = nil, quad: DocumentQuad? = nil) {
            self.crop = crop
            self.quad = quad
        }
    }

    private struct CropHost: View {
        let editor: Editor
        let image: CGImage

        var body: some View {
            CropCanvas(
                image: image, displayedSize: CGSize(width: 1000, height: 1000), crop: editor.crop,
                tilt: 0, outputRatio: nil,
                onChange: { editor.crop = $0 }, onDraw: { editor.drawn = $0 }, onDistort: { editor.quad = $0 }
            )
        }
    }

    private struct QuadHost: View {
        let editor: Editor
        let image: CGImage

        var body: some View {
            QuadCanvas(
                image: image, displayedSize: CGSize(width: 1000, height: 1000),
                quad: editor.quad ?? DocumentQuad(.whole)
            ) { editor.quad = $0 }
        }
    }

    private struct PartsHost: View {
        let editor: Editor
        let image: CGImage

        var body: some View {
            PartsCanvas(
                image: image, displayedSize: CGSize(width: 1000, height: 1000), regions: editor.parts,
                partCount: 2, isChoosingOrder: false, onSelect: { _ in },
                onAdd: { editor.parts.append($0) }, onChange: { editor.parts[$0] = $1 }
            )
        }
    }

    /// Drags across a view, given in fractions of the canvas from its top-left.
    private func drag(
        _ view: some View, from start: CGPoint, to end: CGPoint, modifiers: NSEvent.ModifierFlags = []
    ) async throws {
        let frame = NSRect(x: 0, y: 0, width: Self.side, height: Self.side)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.frame(width: Self.side, height: Self.side))
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.orderFrontRegardless()
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        try await settle()

        func send(_ type: NSEvent.EventType, at point: CGPoint) async throws {
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type,
                    location: NSPoint(x: point.x * Self.side, y: (1 - point.y) * Self.side),
                    modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ))
            window.sendEvent(event)
            try await settle()
        }

        try await send(.leftMouseDown, at: start)
        for step in 1...4 {
            let part = CGFloat(step) / 4
            try await send(
                .leftMouseDragged,
                at: CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part))
        }
        try await send(.leftMouseUp, at: end)
    }

    /// Lets SwiftUI take in what just happened.
    private func settle() async throws { try await Task.sleep(for: .milliseconds(15)) }

    private func picture() throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
        context.setFillColor(CGColor(gray: 0.6, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        return try #require(context.makeImage())
    }

    private func isClose(_ a: CropRect?, _ b: CropRect) -> Bool { a?.isClose(to: b, tolerance: 0.011) == true }

    @Test func aRectangleDrawnLandsWhereItWasDrawn() async throws {
        let editor = Editor()
        try await drag(
            CropHost(editor: editor, image: picture()), from: CGPoint(x: 0.3, y: 0.2), to: CGPoint(x: 0.8, y: 0.6))
        #expect(isClose(editor.drawn, CropRect(x: 0.3, y: 0.2, width: 0.5, height: 0.4)))
    }

    @Test func aCropIsMovedByItsMiddle() async throws {
        let editor = Editor(crop: CropRect(x: 0.5, y: 0.5, width: 0.4, height: 0.4))
        try await drag(
            CropHost(editor: editor, image: picture()), from: CGPoint(x: 0.7, y: 0.7), to: CGPoint(x: 0.5, y: 0.4))
        #expect(isClose(editor.crop, CropRect(x: 0.3, y: 0.2, width: 0.4, height: 0.4)))
    }

    @Test func aCornerAndAnEdgeAreWhereTheyAreDrawn() async throws {
        let editor = Editor(crop: CropRect(x: 0.4, y: 0.4, width: 0.5, height: 0.5))
        let host = CropHost(editor: editor, image: try picture())
        try await drag(host, from: CGPoint(x: 0.4, y: 0.4), to: CGPoint(x: 0.2, y: 0.3))
        #expect(isClose(editor.crop, CropRect(x: 0.2, y: 0.3, width: 0.7, height: 0.6)))
        try await drag(host, from: CGPoint(x: 0.9, y: 0.6), to: CGPoint(x: 0.7, y: 0.6))
        #expect(isClose(editor.crop, CropRect(x: 0.2, y: 0.3, width: 0.5, height: 0.6)))
    }

    @Test func aDocumentCornerFollowsThePointer() async throws {
        let editor = Editor(quad: DocumentQuad(CropRect(x: 0.3, y: 0.3, width: 0.5, height: 0.5)))
        try await drag(
            QuadHost(editor: editor, image: picture()), from: CGPoint(x: 0.8, y: 0.8), to: CGPoint(x: 0.9, y: 0.7))
        let corner = try #require(editor.quad).bottomRight
        #expect(abs(corner.x - 0.9) < 0.011)
        #expect(abs(corner.y - 0.7) < 0.011)
    }

    @Test func partsAreDrawnAndThenAdjusted() async throws {
        let editor = Editor()
        let host = PartsHost(editor: editor, image: try picture())
        try await drag(host, from: CGPoint(x: 0.1, y: 0.1), to: CGPoint(x: 0.5, y: 0.4))
        #expect(isClose(editor.parts.first?.boundingCrop, CropRect(x: 0.1, y: 0.1, width: 0.4, height: 0.3)))
        try await drag(host, from: CGPoint(x: 0.5, y: 0.4), to: CGPoint(x: 0.6, y: 0.5))
        #expect(isClose(editor.parts.first?.boundingCrop, CropRect(x: 0.1, y: 0.1, width: 0.5, height: 0.4)))
    }
}
