import CoreGraphics

/// Where a scan lies on a canvas, and the way between the two.
///
/// Crops and corners are kept as fractions of the scan, pointers move in points
/// of the canvas, and a format is held in the scan's pixels. Every canvas makes
/// the trip through here rather than doing the arithmetic for itself.
struct CanvasGeometry {
    /// The scan's pixel size, the way round it is shown.
    let scanSize: CGSize
    /// The scan on the canvas.
    let frame: CGRect

    static let wholeScan = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// Fits a scan into the canvas, centred.
    ///
    /// - Parameter extent: what has to be in sight, in fractions of the scan —
    ///   more than the scan itself when a page has white margins past it.
    init(scanSize: CGSize, in container: CGSize, showing extent: CGRect = wholeScan) {
        self.scanSize = scanSize
        let scale = min(
            container.width / (scanSize.width * extent.width),
            container.height / (scanSize.height * extent.height)
        )
        let size = CGSize(width: scanSize.width * scale, height: scanSize.height * scale)
        frame = CGRect(
            x: (container.width - extent.width * size.width) / 2 - extent.minX * size.width,
            y: (container.height - extent.height * size.height) / 2 - extent.minY * size.height,
            width: size.width,
            height: size.height
        )
    }

    // MARK: - From the scan to the canvas

    func point(_ point: CGPoint) -> CGPoint {
        CGPoint(x: frame.minX + point.x * frame.width, y: frame.minY + point.y * frame.height)
    }

    func points(_ quad: DocumentQuad) -> [CGPoint] { quad.corners.map(point) }

    func rect(_ crop: CropRect) -> CGRect {
        CGRect(
            x: frame.minX + crop.x * frame.width,
            y: frame.minY + crop.y * frame.height,
            width: crop.width * frame.width,
            height: crop.height * frame.height
        )
    }

    // MARK: - From the canvas to the scan

    func fraction(at point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - frame.minX) / frame.width, y: (point.y - frame.minY) / frame.height)
    }

    /// How far a drag went, in pixels of the scan.
    func pixels(_ translation: CGSize) -> CGSize {
        CGSize(
            width: translation.width * scanSize.width / frame.width,
            height: translation.height * scanSize.height / frame.height
        )
    }

    /// A corner carried along by a drag, kept on the scan with the others.
    func dragging(
        _ corner: DocumentQuad.Corner, of quad: DocumentQuad, by translation: CGSize
    ) -> DocumentQuad {
        var edited = quad
        edited[corner].x += translation.width / frame.width
        edited[corner].y += translation.height / frame.height
        return edited.clampedToUnitSquare()
    }

    /// The rectangle drawn between two points, as much of it as is on the scan.
    func drawn(from start: CGPoint, to end: CGPoint) -> CropRect {
        func onScan(_ point: CGPoint) -> CGPoint {
            let fraction = fraction(at: point)
            return CGPoint(x: min(max(fraction.x, 0), 1), y: min(max(fraction.y, 0), 1))
        }
        let a = onScan(start)
        let b = onScan(end)
        return CropRect(
            x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)
        )
    }
}
