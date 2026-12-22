import CoreGraphics
import Foundation
import Vision

/// Finds where the document sits inside a scan, so the app can propose a crop
/// instead of making the user draw every one by hand.
///
/// Uses Vision's document segmentation model, which ships with macOS — no
/// third-party code involved. It returns a quadrilateral that follows the
/// document's tilt; the app's crops are upright rectangles, so what is used
/// here is the box enclosing that quadrilateral — either as it lies, or, when
/// the corners turn out to be a rectangle merely lying askew, turned back
/// upright first and offered together with the angle
/// (`DetectedDocument.tiltProposal`).
enum DocumentEdgeDetector {
    /// Detection runs on a downscaled render: the model does not need the
    /// full resolution, and the result is normalized, so it maps back to the
    /// original pixels for free.
    static let analysisSize: CGFloat = 1024

    /// Below this the model is guessing, and a wrong suggestion is worse than
    /// none.
    static let minimumConfidence: Float = 0.5

    /// Blocking; call from a background task.
    static func detect(for ref: SourceRef, in folder: URL) -> DetectedDocument? {
        guard
            let image = ThumbnailProvider.shared.renderedImage(
                for: ref, in: folder, maxPixel: analysisSize
            )
        else { return nil }
        return detect(in: image)
    }

    static func detect(in image: CGImage) -> DetectedDocument? {
        let rectangles = VNDetectRectanglesRequest()
        rectangles.maximumObservations = 24
        rectangles.minimumConfidence = 0.7
        rectangles.minimumSize = 0.1
        rectangles.minimumAspectRatio = 0.15
        rectangles.quadratureTolerance = 25
        let rectangleHandler = VNImageRequestHandler(cgImage: image, options: [:])
        if (try? rectangleHandler.perform([rectangles])) != nil {
            let regions = separateRegions(from: (rectangles.results ?? []).map { Self.quad(from: $0) })
            if regions.count > 1 {
                return DetectedDocument(quad: regions[0], crop: regions[0].boundingCrop, regions: regions)
            }
        }

        let request = VNDetectDocumentSegmentationRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }

        guard let observation = request.results?.first,
            observation.confidence >= minimumConfidence
        else { return nil }

        let quad = Self.quad(from: observation)
        let crop = quad.boundingCrop
        guard isUseful(crop) else { return nil }
        return DetectedDocument(quad: quad, crop: crop)
    }

    private static func quad(from observation: VNRectangleObservation) -> DocumentQuad {
        // Vision measures from the bottom-left corner upwards; crops and quads
        // are measured from the top-left corner downwards.
        func flipped(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x, y: 1 - point.y)
        }
        return DocumentQuad(
            topLeft: flipped(observation.topLeft),
            topRight: flipped(observation.topRight),
            bottomRight: flipped(observation.bottomRight),
            bottomLeft: flipped(observation.bottomLeft)
        ).clampedToUnitSquare()
    }

    /// Keep outer document edges rather than their photos, borders or text
    /// boxes. Overlapping alternatives from Vision describe the same part.
    static func separateRegions(from candidates: [DocumentQuad]) -> [DocumentQuad] {
        func box(_ quad: DocumentQuad) -> CGRect {
            let crop = quad.boundingCrop
            return CGRect(x: crop.x, y: crop.y, width: crop.width, height: crop.height)
        }
        let candidates = candidates.filter {
            $0.isConvex && isUseful($0.boundingCrop)
        }.sorted { box($0).width * box($0).height > box($1).width * box($1).height }
        var regions: [DocumentQuad] = []
        for candidate in candidates {
            let bounds = box(candidate)
            let overlaps = regions.contains { region in
                let intersection = bounds.intersection(box(region))
                return !intersection.isNull
                    && intersection.width * intersection.height > bounds.width * bounds.height * 0.2
            }
            if !overlaps { regions.append(candidate) }
        }

        // Group by rows before sorting within a row. A fuzzy pairwise sort
        // would not be transitive for three or more staggered documents.
        var ordered: [DocumentQuad] = []
        while let top = regions.min(by: { box($0).midY < box($1).midY }) {
            let row = regions.filter {
                abs(box($0).midY - box(top).midY) < min(box($0).height, box(top).height) * 0.5
            }.sorted { box($0).midX < box($1).midX }
            ordered.append(contentsOf: row)
            regions.removeAll { row.contains($0) }
        }
        return Array(ordered.prefix(PartComposition.supportedCounts.upperBound))
    }

    /// Largest share of the scan a suggestion may cover. On a featureless
    /// image the model reports the entire frame as the document; acting on
    /// that would shave a sliver off a scan that needed no cropping at all.
    static let maximumCoverage: Double = 0.92

    /// A sliver is a misdetection, and a box covering nearly everything is
    /// the model saying it found nothing in particular.
    private static func isUseful(_ crop: CropRect) -> Bool {
        guard crop.width > 0.1, crop.height > 0.1 else { return false }
        return crop.width * crop.height < maximumCoverage
    }
}
