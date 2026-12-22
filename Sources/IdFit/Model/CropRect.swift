import Foundation

/// Normalized crop rectangle: all values are fractions of the source
/// width/height (0...1), so the crop survives copies of the same scan with a
/// different resolution or DPI.
struct CropRect: Codable, Equatable, Hashable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    /// The scan as it is, corner to corner.
    static let whole = CropRect(x: 0, y: 0, width: 1, height: 1)

    /// Whether two crops describe the same rectangle, give or take the
    /// rounding a trip through pixels and back leaves behind.
    func isClose(to other: CropRect, tolerance: Double = 0.001) -> Bool {
        abs(x - other.x) <= tolerance
            && abs(y - other.y) <= tolerance
            && abs(width - other.width) <= tolerance
            && abs(height - other.height) <= tolerance
    }

    /// Whether the rect reaches past the scan — a page given white margins to
    /// make up a format the scan falls short of.
    var extendsBeyondScan: Bool {
        x < -0.0005 || y < -0.0005 || x + width > 1.0005 || y + height > 1.0005
    }

    /// Clamps the rect into the unit square, shrinking it only when it cannot
    /// fit by moving.
    func clampedToUnitSquare() -> CropRect {
        let w = min(max(width, 0), 1)
        let h = min(max(height, 0), 1)
        let nx = min(max(x, 0), 1 - w)
        let ny = min(max(y, 0), 1 - h)
        return CropRect(x: nx, y: ny, width: w, height: h)
    }
}
