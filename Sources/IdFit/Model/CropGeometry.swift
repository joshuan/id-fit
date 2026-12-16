import CoreGraphics
import Foundation

/// Pure crop math. Crops are stored normalized (fractions of the source), but
/// the aspect ratio the user cares about is the ratio of the *exported*
/// image in pixels — so every conversion needs the source's pixel size.
enum CropGeometry {
    enum Corner: Hashable, CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    enum Edge: Hashable, CaseIterable {
        case top, bottom, left, right
    }

    /// Smallest allowed crop, as a fraction of the source, to keep the rect
    /// grabbable and the export meaningful.
    static let minimumFraction: Double = 0.05

    /// The width/height ratio the crop must have *in source pixels* to export
    /// at `outputRatio`. A page rotated by 90° swaps the two.
    static func sourceAspect(outputRatio: Double, rotation: Int) -> Double {
        let normalized = ((rotation % 360) + 360) % 360
        return normalized % 180 == 0 ? outputRatio : 1 / outputRatio
    }

    /// Maps a crop expressed on the unrotated source into the coordinates of
    /// the same source rotated clockwise by `degrees`.
    static func rotated(_ crop: CropRect, by degrees: Int) -> CropRect {
        switch ((degrees % 360) + 360) % 360 {
        case 90:
            CropRect(x: 1 - crop.y - crop.height, y: crop.x, width: crop.height, height: crop.width)
        case 180:
            CropRect(x: 1 - crop.x - crop.width, y: 1 - crop.y - crop.height, width: crop.width, height: crop.height)
        case 270:
            CropRect(x: crop.y, y: 1 - crop.x - crop.width, width: crop.height, height: crop.width)
        default:
            crop
        }
    }

    /// The width/height ratio this crop will actually produce once exported.
    static func exportedRatio(_ crop: CropRect, sourceSize: CGSize, rotation: Int = 0) -> Double {
        let width = crop.width * sourceSize.width
        let height = crop.height * sourceSize.height
        guard width > 0, height > 0 else { return 0 }
        let normalized = ((rotation % 360) + 360) % 360
        return normalized % 180 == 0 ? width / height : height / width
    }

    /// Where a given corner of the crop sits, in source pixels.
    static func cornerPoint(_ corner: Corner, of crop: CropRect, sourceSize: CGSize) -> CGPoint {
        let rect = pixelRect(crop, sourceSize: sourceSize)
        return switch corner {
        case .topLeft: CGPoint(x: rect.minX, y: rect.minY)
        case .topRight: CGPoint(x: rect.maxX, y: rect.minY)
        case .bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomRight: CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }

    /// The midpoint of a given edge of the crop, in source pixels.
    static func edgePoint(_ edge: Edge, of crop: CropRect, sourceSize: CGSize) -> CGPoint {
        let rect = pixelRect(crop, sourceSize: sourceSize)
        return switch edge {
        case .top: CGPoint(x: rect.midX, y: rect.minY)
        case .bottom: CGPoint(x: rect.midX, y: rect.maxY)
        case .left: CGPoint(x: rect.minX, y: rect.midY)
        case .right: CGPoint(x: rect.maxX, y: rect.midY)
        }
    }

    static func pixelRect(_ crop: CropRect, sourceSize: CGSize) -> CGRect {
        CGRect(
            x: crop.x * sourceSize.width,
            y: crop.y * sourceSize.height,
            width: crop.width * sourceSize.width,
            height: crop.height * sourceSize.height
        )
    }

    static func cropRect(_ pixels: CGRect, sourceSize: CGSize) -> CropRect {
        unclampedCropRect(pixels, sourceSize: sourceSize).clampedToUnitSquare()
    }

    private static func unclampedCropRect(_ pixels: CGRect, sourceSize: CGSize) -> CropRect {
        CropRect(
            x: pixels.origin.x / sourceSize.width,
            y: pixels.origin.y / sourceSize.height,
            width: pixels.width / sourceSize.width,
            height: pixels.height / sourceSize.height
        )
    }

    /// Where a crop may go when it is allowed past the scan (⌥ in the
    /// editor): the scan with its own size again on every side, which is more
    /// white than any page needs to make up its format.
    static func marginArea(sourceSize: CGSize) -> CGRect {
        CGRect(
            x: -sourceSize.width, y: -sourceSize.height,
            width: sourceSize.width * 3, height: sourceSize.height * 3
        )
    }

    /// A rect in pixels as a crop, kept within `area` — the scan itself, or
    /// the margin area around it when white margins are allowed.
    private static func cropRect(_ pixels: CGRect, sourceSize: CGSize, within area: CGRect) -> CropRect {
        let scan = CGRect(origin: .zero, size: sourceSize)
        guard area != scan else { return cropRect(pixels, sourceSize: sourceSize) }
        return unclampedCropRect(pixels.intersection(area), sourceSize: sourceSize)
    }

    /// The smallest crop of the required ratio that holds the whole scan:
    /// what the scan falls short of comes out as white margin, split evenly.
    /// For a scan trimmed narrower than the format it was printed on.
    static func wholeScanWithMargins(outputRatio: Double, sourceSize: CGSize, rotation: Int = 0) -> CropRect {
        let aspect = sourceAspect(outputRatio: outputRatio, rotation: rotation)
        var width = sourceSize.width
        var height = width / aspect
        if height < sourceSize.height {
            height = sourceSize.height
            width = height * aspect
        }
        return unclampedCropRect(CGRect(
            x: (sourceSize.width - width) / 2,
            y: (sourceSize.height - height) / 2,
            width: width,
            height: height
        ), sourceSize: sourceSize)
    }

    /// The largest crop of the required ratio, centered on the source.
    static func centeredCrop(outputRatio: Double, sourceSize: CGSize, rotation: Int = 0) -> CropRect {
        let aspect = sourceAspect(outputRatio: outputRatio, rotation: rotation)
        var width = sourceSize.width
        var height = width / aspect
        if height > sourceSize.height {
            height = sourceSize.height
            width = height * aspect
        }
        let rect = CGRect(
            x: (sourceSize.width - width) / 2,
            y: (sourceSize.height - height) / 2,
            width: width,
            height: height
        )
        return cropRect(rect, sourceSize: sourceSize)
    }

    /// Reshapes an existing crop to a new ratio, keeping its center and as
    /// much of its area as fits.
    static func refit(_ crop: CropRect, outputRatio: Double, sourceSize: CGSize, rotation: Int = 0) -> CropRect {
        let aspect = sourceAspect(outputRatio: outputRatio, rotation: rotation)
        let current = pixelRect(crop, sourceSize: sourceSize)
        guard aspect > 0, current.width > 0, current.height > 0 else { return crop }
        let center = CGPoint(x: current.midX, y: current.midY)

        // Reshape without resizing: the crop keeps covering as much of the
        // scan as it did. Growing it to whatever would fit — which this used
        // to do — throws away a framing the user chose deliberately and
        // leaves a wide margin around anything detected.
        let area = current.width * current.height
        var width = (area * aspect).squareRoot()
        var height = width / aspect

        // Only shrink when it genuinely cannot fit the source at all.
        let fit = min(1, min(sourceSize.width / width, sourceSize.height / height))
        width *= fit
        height *= fit

        // Prefer sliding back inside over shrinking further.
        var rect = CGRect(
            x: center.x - width / 2,
            y: center.y - height / 2,
            width: width,
            height: height
        )
        rect.origin.x = min(max(rect.origin.x, 0), sourceSize.width - width)
        rect.origin.y = min(max(rect.origin.y, 0), sourceSize.height - height)
        return cropRect(rect, sourceSize: sourceSize).clampedToUnitSquare()
    }

    /// Moves the crop by a delta given in source pixels, keeping it inside
    /// the source — or inside `area`, when it may reach past the scan.
    static func moved(_ crop: CropRect, byPixels delta: CGSize, sourceSize: CGSize, within area: CGRect? = nil) -> CropRect {
        let area = area ?? CGRect(origin: .zero, size: sourceSize)
        var rect = pixelRect(crop, sourceSize: sourceSize)
        rect.origin.x = min(max(rect.origin.x + delta.width, area.minX), area.maxX - rect.width)
        rect.origin.y = min(max(rect.origin.y + delta.height, area.minY), area.maxY - rect.height)
        return cropRect(rect, sourceSize: sourceSize, within: area)
    }

    /// Resizes the crop by dragging one corner; the opposite corner stays put
    /// and the result stays inside the source. With a ratio the crop keeps its
    /// shape; without one the two sides follow the pointer independently.
    static func resized(
        _ crop: CropRect,
        corner: Corner,
        toPixelPoint point: CGPoint,
        outputRatio: Double?,
        sourceSize: CGSize,
        rotation: Int = 0,
        within area: CGRect? = nil
    ) -> CropRect {
        let area = area ?? CGRect(origin: .zero, size: sourceSize)
        let rect = pixelRect(crop, sourceSize: sourceSize)

        let anchor: CGPoint
        switch corner {
        case .topLeft: anchor = CGPoint(x: rect.maxX, y: rect.maxY)
        case .topRight: anchor = CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomLeft: anchor = CGPoint(x: rect.maxX, y: rect.minY)
        case .bottomRight: anchor = CGPoint(x: rect.minX, y: rect.minY)
        }

        let goingLeft = point.x < anchor.x
        let goingUp = point.y < anchor.y
        let maxWidth = goingLeft ? anchor.x - area.minX : area.maxX - anchor.x
        let maxHeight = goingUp ? anchor.y - area.minY : area.maxY - anchor.y
        let minWidth = min(max(minimumFraction * sourceSize.width, 1), maxWidth)

        var width = min(abs(point.x - anchor.x), maxWidth)
        var height: Double
        if let outputRatio {
            let aspect = sourceAspect(outputRatio: outputRatio, rotation: rotation)
            height = width / aspect
            if height > maxHeight {
                height = maxHeight
                width = height * aspect
            }
            // The source's edge wins over the minimum: a crop pushed into a
            // corner has to be allowed to end up smaller than it likes.
            if width < minWidth {
                width = minWidth
                height = width / aspect
                if height > maxHeight {
                    height = maxHeight
                    width = height * aspect
                }
            }
        } else {
            let minHeight = min(max(minimumFraction * sourceSize.height, 1), maxHeight)
            width = max(width, minWidth)
            height = min(max(abs(point.y - anchor.y), minHeight), maxHeight)
        }

        let result = CGRect(
            x: goingLeft ? anchor.x - width : anchor.x,
            y: goingUp ? anchor.y - height : anchor.y,
            width: width,
            height: height
        )
        return cropRect(result, sourceSize: sourceSize, within: area)
    }

    /// Resizes the crop by dragging one edge, along that edge's axis only —
    /// the opposite edge stays put either way.
    ///
    /// With a ratio the whole crop is scaled, so the other axis has to give as
    /// well; it grows and shrinks about the centre it already has, which is
    /// what keeps the drag feeling like a scale rather than a slide.
    static func resized(
        _ crop: CropRect,
        edge: Edge,
        toPixelPoint point: CGPoint,
        outputRatio: Double?,
        sourceSize: CGSize,
        rotation: Int = 0,
        within area: CGRect? = nil
    ) -> CropRect {
        let area = area ?? CGRect(origin: .zero, size: sourceSize)
        let rect = pixelRect(crop, sourceSize: sourceSize)
        let aspect = outputRatio.map { sourceAspect(outputRatio: $0, rotation: rotation) }

        switch edge {
        case .left, .right:
            let anchor = edge == .left ? rect.maxX : rect.minX
            let (width, height) = edgeLengths(
                dragged: edge == .left ? anchor - point.x : point.x - anchor,
                anchorRoom: edge == .left ? anchor - area.minX : area.maxX - anchor,
                centeredRoom: 2 * min(rect.midY - area.minY, area.maxY - rect.midY),
                acrossPerAlong: aspect.map { 1 / $0 },
                across: rect.height,
                minimumAlong: max(minimumFraction * sourceSize.width, 1)
            )
            return cropRect(CGRect(
                x: edge == .left ? anchor - width : anchor,
                y: aspect == nil ? rect.minY : rect.midY - height / 2,
                width: width,
                height: height
            ), sourceSize: sourceSize, within: area)
        case .top, .bottom:
            let anchor = edge == .top ? rect.maxY : rect.minY
            let (height, width) = edgeLengths(
                dragged: edge == .top ? anchor - point.y : point.y - anchor,
                anchorRoom: edge == .top ? anchor - area.minY : area.maxY - anchor,
                centeredRoom: 2 * min(rect.midX - area.minX, area.maxX - rect.midX),
                acrossPerAlong: aspect,
                across: rect.width,
                minimumAlong: max(minimumFraction * sourceSize.height, 1)
            )
            return cropRect(CGRect(
                x: aspect == nil ? rect.minX : rect.midX - width / 2,
                y: edge == .top ? anchor - height : anchor,
                width: width,
                height: height
            ), sourceSize: sourceSize, within: area)
        }
    }

    /// The two lengths an edge drag settles on, seen from the dragged edge:
    /// `along` runs across that edge — the distance the pointer controls — and
    /// `across` is the perpendicular one, free only when a ratio ties it to
    /// the first. Written once for both axes, which differ only in which of
    /// the two the ratio multiplies.
    private static func edgeLengths(
        dragged: Double,
        anchorRoom: Double,
        centeredRoom: Double,
        acrossPerAlong: Double?,
        across: Double,
        minimumAlong: Double
    ) -> (along: Double, across: Double) {
        // Dragging an edge past the one it is anchored to does not flip the
        // crop over: it just stops at the smallest allowed size.
        let minimum = min(minimumAlong, anchorRoom)
        var along = min(max(dragged, 0), anchorRoom)
        guard let scale = acrossPerAlong else {
            return (max(along, minimum), across)
        }

        var other = along * scale
        if other > centeredRoom {
            other = centeredRoom
            along = other / scale
        }
        if along < minimum {
            along = minimum
            other = along * scale
            if other > centeredRoom {
                other = centeredRoom
                along = other / scale
            }
        }
        return (along, other)
    }
}
