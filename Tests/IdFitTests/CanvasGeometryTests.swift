import CoreGraphics
import Testing

@testable import IdFit

/// The one place where the pointer's points become fractions of a scan.
@Suite struct CanvasGeometryTests {
    private let canvas = CanvasGeometry(
        scanSize: CGSize(width: 2000, height: 1000), in: CGSize(width: 500, height: 400)
    )

    @Test func aScanIsFittedAndCentred() {
        #expect(canvas.frame == CGRect(x: 0, y: 75, width: 500, height: 250))
    }

    @Test func thereAndBackIsTheSamePoint() {
        let point = CGPoint(x: 0.3, y: 0.8)
        let back = canvas.fraction(at: canvas.point(point))
        #expect(abs(back.x - point.x) < 1e-9)
        #expect(abs(back.y - point.y) < 1e-9)
    }

    @Test func aDragIsMeasuredInPixelsOfTheScan() {
        #expect(canvas.pixels(CGSize(width: 10, height: -5)) == CGSize(width: 40, height: -20))
    }

    @Test func aRectangleDrawnPastTheScanEndsAtItsEdge() {
        // Drawn upwards and to the left, starting inside and ending outside.
        let drawn = canvas.drawn(from: CGPoint(x: 250, y: 200), to: CGPoint(x: -40, y: 0))
        #expect(drawn == CropRect(x: 0, y: 0, width: 0.5, height: 0.5))
    }

    /// A page with white margins past its scan shows them too.
    @Test func whatHasToBeInSightIs() {
        let extent = CGRect(x: 0, y: -0.5, width: 1, height: 2)
        let wide = CanvasGeometry(
            scanSize: CGSize(width: 1000, height: 1000), in: CGSize(width: 400, height: 400), showing: extent
        )
        let shown = wide.rect(CropRect(x: 0, y: -0.5, width: 1, height: 2))
        #expect(shown == CGRect(x: 100, y: 0, width: 200, height: 400))
    }

    @Test func aCornerDraggedOffTheScanStopsAtItsEdge() {
        let quad = canvas.dragging(.topLeft, of: DocumentQuad(.whole), by: CGSize(width: -30, height: 25))
        #expect(quad.topLeft == CGPoint(x: 0, y: 0.1))
        #expect(quad.bottomRight == CGPoint(x: 1, y: 1))
    }
}
