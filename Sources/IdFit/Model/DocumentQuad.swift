import CoreGraphics
import Foundation

/// The four corners of a document as it lies in a photograph.
///
/// Points are normalized against the unrotated source and measured from its
/// top-left corner, like `CropRect`. Unlike a crop, the shape need not be a
/// rectangle — that is the whole point: a document shot at an angle is a
/// trapezium on the sensor, and straightening it means mapping these corners
/// back onto a true rectangle.
struct DocumentQuad: Codable, Equatable, Hashable, Sendable {
    var topLeft: CGPoint
    var topRight: CGPoint
    var bottomRight: CGPoint
    var bottomLeft: CGPoint

    var corners: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }

    /// Crossed or collapsed corners cannot describe a document surface.
    var isConvex: Bool {
        let points = corners
        return points.indices.allSatisfy { index in
            let a = points[index]
            let b = points[(index + 1) % 4]
            let c = points[(index + 2) % 4]
            return a.x.isFinite && a.y.isFinite
                && (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x) > 0.000001
        }
    }

    func contains(_ point: CGPoint) -> Bool {
        let points = corners
        return points.indices.allSatisfy { index in
            let a = points[index]
            let b = points[(index + 1) % 4]
            return (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x) >= -0.000001
        }
    }

    init(topLeft: CGPoint, topRight: CGPoint, bottomRight: CGPoint, bottomLeft: CGPoint) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
    }

    /// The upright rectangle a straight-on shot would have produced.
    init(_ crop: CropRect) {
        self.init(
            topLeft: CGPoint(x: crop.x, y: crop.y),
            topRight: CGPoint(x: crop.x + crop.width, y: crop.y),
            bottomRight: CGPoint(x: crop.x + crop.width, y: crop.y + crop.height),
            bottomLeft: CGPoint(x: crop.x, y: crop.y + crop.height)
        )
    }

    enum Corner: Int, CaseIterable, Hashable {
        case topLeft, topRight, bottomRight, bottomLeft
    }

    subscript(corner: Corner) -> CGPoint {
        get {
            switch corner {
            case .topLeft: topLeft
            case .topRight: topRight
            case .bottomRight: bottomRight
            case .bottomLeft: bottomLeft
            }
        }
        set {
            switch corner {
            case .topLeft: topLeft = newValue
            case .topRight: topRight = newValue
            case .bottomRight: bottomRight = newValue
            case .bottomLeft: bottomLeft = newValue
            }
        }
    }

    /// The two corners sharing an edge with this one, in cycle order — the
    /// edges a magnifier should draw through it.
    func neighbours(of corner: Corner) -> [CGPoint] {
        let cycle = corners
        let index = corner.rawValue
        return [cycle[(index + 3) % 4], cycle[(index + 1) % 4]]
    }

    func clampedToUnitSquare() -> DocumentQuad {
        func clamp(_ point: CGPoint) -> CGPoint {
            CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1))
        }
        return DocumentQuad(
            topLeft: clamp(topLeft),
            topRight: clamp(topRight),
            bottomRight: clamp(bottomRight),
            bottomLeft: clamp(bottomLeft)
        )
    }

    /// The upright box enclosing the quad — what the crop falls back to when
    /// straightening is off.
    var boundingCrop: CropRect {
        let xs = corners.map(\.x)
        let ys = corners.map(\.y)
        let minX = xs.min() ?? 0
        let minY = ys.min() ?? 0
        return CropRect(
            x: minX,
            y: minY,
            width: (xs.max() ?? 1) - minX,
            height: (ys.max() ?? 1) - minY
        ).clampedToUnitSquare()
    }

    /// How far from a true rectangle this shape is, as a fraction of the
    /// source.
    var skew: Double {
        let box = boundingCrop
        let square = DocumentQuad(box)
        return zip(corners, square.corners)
            .map { hypot($0.x - $1.x, $0.y - $1.y) }
            .max() ?? 0
    }

    /// Whether straightening this shape is worth it: warping a scan that is
    /// already square only risks blurring it through resampling.
    var isAskew: Bool { skew > 0.002 }

    /// The proportions the document itself has, as its own corners describe
    /// them. On a page with no format this is the only thing that
    /// says what shape a straightened page should come out.
    func naturalAspect(sourceSize: CGSize) -> Double? {
        let size = rectifiedSize(sourceSize: sourceSize)
        guard size.width > 0, size.height > 0 else { return nil }
        return size.width / size.height
    }

    /// Rough pixel size of the straightened result, taken from the longest
    /// opposing edges so nothing is downsampled.
    func rectifiedSize(sourceSize: CGSize) -> CGSize {
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            hypot((a.x - b.x) * sourceSize.width, (a.y - b.y) * sourceSize.height)
        }
        return CGSize(
            width: max(distance(topLeft, topRight), distance(bottomLeft, bottomRight)),
            height: max(distance(topLeft, bottomLeft), distance(topRight, bottomRight))
        )
    }
}
