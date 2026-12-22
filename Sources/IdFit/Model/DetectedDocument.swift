import CoreGraphics

/// What edge detection saw on a scan, and what it can be read as.
struct DetectedDocument: Equatable, Sendable {
    /// The document's outline, following its tilt.
    var quad: DocumentQuad
    /// The upright box around it, used when straightening is off.
    var crop: CropRect
    /// Separate documents, in reading order. Empty for a single document.
    var regions: [DocumentQuad] = []

    // MARK: - Reading a lean out of the corners

    /// What a detection says when the document is not photographed from an
    /// angle but simply lying askew on the glass.
    struct TiltProposal: Equatable, Sendable {
        /// Ready for `Page.tilt`: the turn that puts the document back
        /// upright, which is the lean it was measured at, negated.
        var tilt: Double
        /// The document's own rectangle — the crop the tilt goes with, rather
        /// than the box holding the corners and the slivers beside them.
        var crop: CropRect
    }

    /// Widest the four edges may disagree about the lean before the shape is
    /// taken for a document seen from an angle. A tilt turns the page and
    /// nothing more, so proposing one for a trapezium would leave it just as
    /// far out of square, only pointing a different way; those go to
    /// straightening or to the box around them.
    static let maximumEdgeSpread: Double = 1.5

    /// The tilt a detected quad is worth, if any: nil when the corners are not
    /// a rotated rectangle, and nil when the lean is finer than the app can
    /// store, where the box around the corners is already the document.
    static func tiltProposal(for quad: DocumentQuad, sourceSize: CGSize) -> TiltProposal? {
        guard let lean = TiltGeometry.lean(of: quad, sourceSize: sourceSize),
            lean.spread <= maximumEdgeSpread,
            abs(lean.angle) >= TiltGeometry.step
        else { return nil }

        // Quantized before the crop is taken, so the crop and the tilt that is
        // stored describe the same rectangle rather than one a rounding apart.
        let angle = TiltGeometry.quantized(lean.angle)
        return TiltProposal(
            tilt: -angle,
            crop: TiltGeometry.uprightBox(of: quad, lean: angle, sourceSize: sourceSize)
        )
    }
}
