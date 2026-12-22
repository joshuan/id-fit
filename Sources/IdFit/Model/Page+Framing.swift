import CoreGraphics
import Foundation

/// How a page is framed, and every rule about it.
///
/// These are the only functions that may change a page's crop, tilt, corners,
/// parts, format or turn, because the six depend on each other: a crop has to
/// keep its format, stay within reach of the tilt, and give way to corners.
/// Each function leaves the page consistent, so nobody calling one has to
/// remember to tidy up after it.
///
/// `sourceSize` is the pixel size of the page's scan, nil while its file is
/// missing. What needs measuring is then left as it is: a page keeps the
/// framing it has until its file is back.
extension Page {
    // MARK: - Letting go

    /// Takes the page back to its bare scan. What it is marked for — deletion,
    /// a combined PDF — is not framing and stays.
    private mutating func clearFraming() {
        rotation = 0
        crop = nil
        tilt = 0
        quad = nil
        composition = nil
        aspectRatio = nil
    }

    /// Rejects everything about how the page is framed, its format included:
    /// reopening must not put back a crop the user rejected.
    mutating func reset() {
        clearFraming()
        transposedRatio = false
        autoDetected = true
        isReset = true
    }

    /// The page's edits are in its file now, so there is nothing left to do to
    /// it. Holding on to any of them would do it a second time.
    mutating func settleIntoFile(_ newSource: SourceRef? = nil) {
        if let newSource { source = newSource }
        clearFraming()
        isReset = true
    }

    // MARK: - Format

    /// Holds the page to a format, or frees it of one.
    ///
    /// A page already cropped keeps its framing refitted to the shape, one
    /// without gets the largest centred crop, and either holds the shape the
    /// way round it already does. Freed, the page keeps its crop and simply
    /// stops being held. A page made of parts has no one frame to shape.
    mutating func setFormat(_ format: AspectRatio?, sourceSize: CGSize?) {
        guard composition == nil else { return }
        aspectRatio = format
        guard outputRatio != nil else { return }
        isReset = false
        if let crop {
            fitToFormat(crop, sourceSize: sourceSize)
        } else {
            centreCrop(sourceSize: sourceSize)
        }
        fitToTilt(sourceSize: sourceSize)
    }

    /// The format this page's own framing amounts to: the shape of its
    /// exported pixels, which is the crop as the user sees it — after the
    /// page's own turn.
    func framingAsFormat(sourceSize: CGSize) -> AspectRatio? {
        guard let crop else { return nil }
        let pixels = CropGeometry.pixelRect(crop, sourceSize: sourceSize).size.turned(by: rotation)
        let format = AspectRatio(width: pixels.width.rounded(), height: pixels.height.rounded())
        return format.width > 0 && format.height > 0 ? format : nil
    }

    /// Makes the page's own framing its format, keeping exactly the crop that
    /// defined it.
    mutating func adoptFramingAsFormat(_ format: AspectRatio) {
        aspectRatio = format
        transposedRatio = false
        isReset = false
    }

    /// Lays the page's format on its side, for a scan whose document sits the
    /// other way round from the rest.
    mutating func flipFormat(sourceSize: CGSize?) {
        transposedRatio.toggle()
        if let crop { fitToFormat(crop, sourceSize: sourceSize) }
        fitToTilt(sourceSize: sourceSize)
    }

    /// Makes sure a page with a format really does export at it.
    ///
    /// Two cases need it on open: a document from before formats were per page
    /// hands its old format to pages that may have no crop yet, and a page
    /// whose file was missing when its format changed still carries its old
    /// shape. Either one would export a page at a shape nobody chose.
    mutating func restoreConsistency(sourceSize: CGSize?) {
        // For a straightened page the orientation is not a preference but a
        // consequence: straightening maps the corners onto whatever shape the
        // page claims to be, so a page claiming the wrong one comes out
        // stretched. Deriving it on every open rather than trusting a stored
        // flag is what keeps the two from drifting apart.
        if let quad { pointFormat(along: quad, sourceSize: sourceSize) }
        if let sourceSize, let outputRatio {
            if let crop {
                let actual = CropGeometry.exportedRatio(crop, sourceSize: sourceSize, rotation: rotation)
                if abs(actual - outputRatio) > 0.001 { fitToFormat(crop, sourceSize: sourceSize) }
            } else {
                centreCrop(sourceSize: sourceSize)
            }
        }
        fitToTilt(sourceSize: sourceSize)
    }

    // MARK: - Crop

    /// Frames the page with a rectangle given on the unrotated scan.
    mutating func frame(_ crop: CropRect, sourceSize: CGSize?) {
        self.crop = crop
        fitToTilt(sourceSize: sourceSize)
    }

    /// Frames the page with the rectangle just drawn on it, which is given as
    /// the user sees the page — after its turn.
    mutating func draw(_ crop: CropRect, sourceSize: CGSize?) {
        guard crop.width > 0, crop.height > 0 else { return }
        frame(CropGeometry.rotated(crop, by: -rotation), sourceSize: sourceSize)
    }

    /// Frames as much of the page as it can give: the whole scan where nothing
    /// constrains it, otherwise the largest frame its format and tilt allow. A
    /// straightened page takes the scan's four corners, and a page made of
    /// parts has no one frame to give.
    mutating func frameWhole(sourceSize: CGSize?) {
        guard composition == nil else { return }
        if quad != nil {
            straighten(along: DocumentQuad(.whole), sourceSize: sourceSize)
        } else if let sourceSize {
            crop = TiltGeometry.inscribed(
                outputRatio: outputRatio, rotation: rotation, tilt: tilt, sourceSize: sourceSize
            )
        }
    }

    /// Frames the whole scan in the page's format, making up the difference
    /// with white margin — for a scan trimmed narrower (or shorter) than the
    /// sheet it was printed on. A page with no format has no shape to make up,
    /// and a turned, straightened or composed page keeps its own framing.
    mutating func fitWholeScanWithMargins(sourceSize: CGSize?) {
        guard !isWarped, let outputRatio, let sourceSize else { return }
        crop = CropGeometry.wholeScanWithMargins(
            outputRatio: outputRatio, sourceSize: sourceSize, rotation: rotation
        )
        isReset = false
    }

    /// Takes over another page's framing. A page with a format is refitted to
    /// it, so sources of different pixel sizes still export uniformly; one
    /// without simply shares the same region of its scan.
    mutating func copyFraming(_ template: CropRect, sourceSize: CGSize?) {
        guard composition == nil else { return }
        isReset = false
        if outputRatio == nil {
            crop = template
        } else {
            fitToFormat(template, sourceSize: sourceSize)
        }
        fitToTilt(sourceSize: sourceSize)
    }

    /// Recentres the crop, or lets go of it on a page with no format to
    /// recentre onto — which is what hands the page back its draw gesture.
    mutating func resetCrop(sourceSize: CGSize?) {
        if outputRatio == nil {
            crop = nil
        } else {
            centreCrop(sourceSize: sourceSize)
        }
        fitToTilt(sourceSize: sourceSize)
    }

    /// The part of the scan the page is framed on, as an upright box — nil for
    /// a page nobody has framed.
    func framedRegion(sourceSize: CGSize?) -> CropRect? {
        guard let crop, let sourceSize else { return nil }
        return TiltGeometry.derivedQuad(crop: crop, tilt: tilt, sourceSize: sourceSize).boundingCrop
    }

    private mutating func fitToFormat(_ crop: CropRect, sourceSize: CGSize?) {
        guard let outputRatio, let sourceSize else { return }
        self.crop = CropGeometry.refit(
            crop, outputRatio: outputRatio, sourceSize: sourceSize, rotation: rotation
        )
    }

    private mutating func centreCrop(sourceSize: CGSize?) {
        guard let outputRatio, let sourceSize else { return }
        crop = CropGeometry.centeredCrop(
            outputRatio: outputRatio, sourceSize: sourceSize, rotation: rotation
        )
    }

    // MARK: - Turning

    /// Turning a page turns its crop with it: the same corner of the document
    /// stays framed, and since the framed region now comes out the other way
    /// round, the page switches to the sideways form of its format. A page
    /// without one has nothing to lay sideways, and takes the format it is
    /// given later the way it then stands.
    mutating func rotate(by degrees: Int, sourceSize: CGSize?) {
        rotation = QuarterTurn.normalized(rotation + degrees)
        if let quad {
            // Straightened: the corners say which way round the page must be,
            // so read it off them instead of flipping a flag that could drift.
            pointFormat(along: quad, sourceSize: sourceSize)
        } else if aspectRatio != nil, QuarterTurn.swapsSides(degrees) {
            transposedRatio.toggle()
        }
    }

    /// Turns the page by a fine angle — a degree or two of a scan lying askew
    /// on the glass. A straightened page has no use for it: its corners
    /// already say how the document lies.
    ///
    /// A page nobody has framed follows the turn: the frame is the largest
    /// upright rectangle it leaves inside the scan, so the page comes out
    /// square and whole at every angle. A framing that *was* chosen is never
    /// overruled — it only slides and shrinks as far as the turn demands.
    mutating func setTilt(_ degrees: Double, sourceSize: CGSize?) {
        let angle = TiltGeometry.quantized(degrees)
        guard quad == nil, tilt != angle else { return }
        // Asked of the tilt the page has now, which is the one its crop was
        // made for.
        let follows = sourceSize.map(framingFollowsTilt) ?? false
        tilt = angle
        if follows, let sourceSize {
            crop = autoFrame(sourceSize: sourceSize)
        } else {
            fitToTilt(sourceSize: sourceSize)
        }
    }

    /// Whether the crop is the app's own answer to the tilt rather than a
    /// framing somebody chose.
    private func framingFollowsTilt(sourceSize: CGSize) -> Bool {
        guard let crop else { return true }
        return crop.isClose(
            to: TiltGeometry.inscribed(
                outputRatio: outputRatio, rotation: rotation, tilt: tilt, sourceSize: sourceSize
            ))
    }

    /// The frame a page gets for nothing. Nil when there is neither a turn nor
    /// a format to hold it to: a crop covering the whole scan says exactly
    /// what no crop says, and no crop is what hands the page back its draw
    /// gesture.
    private func autoFrame(sourceSize: CGSize) -> CropRect? {
        guard tilt != 0 || outputRatio != nil else { return nil }
        return TiltGeometry.inscribed(
            outputRatio: outputRatio, rotation: rotation, tilt: tilt, sourceSize: sourceSize
        )
    }

    /// Keeps the crop within reach of the tilt. A tilted crop covers a turned
    /// rectangle of the scan, which needs more room than the crop itself. A
    /// turned page is always a framed one: without a frame the export would
    /// have to invent one anyway.
    private mutating func fitToTilt(sourceSize: CGSize?) {
        guard tilt != 0, let sourceSize else { return }
        crop =
            crop.map { TiltGeometry.fitted($0, tilt: tilt, sourceSize: sourceSize) }
            ?? autoFrame(sourceSize: sourceSize)
    }

    // MARK: - Straightening

    /// Sets the document's four corners. They carry any angle themselves, so
    /// the page's tilt goes: keeping both would turn the page twice.
    ///
    /// Corners that cross or collapse describe no sheet of paper and are not
    /// taken.
    mutating func straighten(along corners: DocumentQuad, sourceSize: CGSize?) {
        let corners = corners.clampedToUnitSquare()
        guard corners.isConvex else { return }
        let wasFlat = quad == nil
        quad = corners
        tilt = 0
        // Starting to straighten: point the page whichever way its document
        // actually lies, or it would be stretched onto the wrong shape. Not
        // while a corner is being dragged, or the page would flip under it.
        if wasFlat { pointFormat(along: corners, sourceSize: sourceSize) }
    }

    /// Where the corners start from when a page is first straightened.
    ///
    /// A tilt on the page wins over the corners detection found: the ones it
    /// implies are the framing on screen right now, and taking a stored guess
    /// instead would throw that away.
    func startingQuad(detected: DocumentQuad?, sourceSize: CGSize?) -> DocumentQuad {
        let crop = crop ?? CropRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
        if tilt != 0, let sourceSize {
            return TiltGeometry.derivedQuad(crop: crop, tilt: tilt, sourceSize: sourceSize)
        }
        return detected ?? DocumentQuad(crop)
    }

    /// Stops straightening, falling back to the upright box around the corners
    /// so that the document stays framed.
    mutating func flatten(sourceSize: CGSize?) {
        guard let quad else { return }
        self.quad = nil
        crop = quad.boundingCrop
        fitToFormat(quad.boundingCrop, sourceSize: sourceSize)
    }

    /// Holds the format whichever way round the document actually lies.
    private mutating func pointFormat(along quad: DocumentQuad, sourceSize: CGSize?) {
        guard let sideways = liesSideways(quad, sourceSize: sourceSize), transposedRatio != sideways else { return }
        transposedRatio = sideways
        if let crop { fitToFormat(crop, sourceSize: sourceSize) }
    }

    /// Whether a document fits the page's format better on its side. Nil when
    /// there is no format, or nothing to measure.
    ///
    /// The document's own edge lengths decide, not the upright box around it:
    /// that box tends towards square as the page tilts, and would happily call
    /// a portrait document landscape.
    private func liesSideways(_ quad: DocumentQuad, sourceSize: CGSize?) -> Bool? {
        guard let ratio = aspectRatio?.ratio, ratio > 0, let sourceSize else { return nil }
        let document = quad.rectifiedSize(sourceSize: sourceSize).turned(by: rotation)
        guard document.width > 0, document.height > 0 else { return nil }
        let found = document.width / document.height
        return abs(found - 1 / ratio) < abs(found - ratio)
    }

    // MARK: - Detection

    /// Takes over what edge detection found.
    ///
    /// Separate documents become parts. A single one that is merely lying
    /// askew is offered the turn that puts it upright, and framed by the
    /// document rather than by the box around it. That is asked before
    /// straightening: the two describe the same rectangle, but a sheet that
    /// only needs turning is turned with one slider instead of four corners.
    /// What no single turn can put right goes to the corners.
    mutating func adopt(
        _ detection: DetectedDocument, straightening: Bool, sourceSize: CGSize?
    ) {
        if detection.regions.count > 1 {
            compose(
                PartComposition(
                    regions: detection.regions, layout: composition?.layout ?? .vertical,
                    partCount: detection.regions.count
                ))
            return
        }
        composition = nil
        isReset = false
        let proposal = sourceSize.flatMap {
            DetectedDocument.tiltProposal(for: detection.quad, sourceSize: $0)
        }
        // Detection measured the scan as it lies, so the only turn that
        // survives it is the one it proposed itself; a tilt left over from the
        // framing before would put the new crop askew.
        tilt = proposal?.tilt ?? 0
        crop = proposal?.crop ?? detection.crop
        quad = proposal == nil && straightening && detection.quad.isAskew ? detection.quad : nil

        // A page shot sideways is framed by the same shape turned on its side,
        // rather than being squeezed into the upright one. Without a format
        // the crop stands as detection left it.
        if let sideways = liesSideways(detection.quad, sourceSize: sourceSize) { transposedRatio = sideways }
        if let crop { fitToFormat(crop, sourceSize: sourceSize) }
        fitToTilt(sourceSize: sourceSize)
    }

    // MARK: - Parts

    /// Makes the page out of parts. Its one framing goes, and so does its
    /// format: each part keeps its own shape.
    private mutating func compose(_ parts: PartComposition) {
        let turn = rotation
        reset()
        rotation = turn
        composition = parts
    }

    /// Switches between one framing and two to four parts, keeping as many of
    /// the parts already drawn as the new count has room for.
    mutating func setPartCount(_ count: Int) {
        guard count == 1 || PartComposition.supportedCounts.contains(count),
            count != composition?.partCount ?? 1
        else { return }
        guard count == 1 else {
            compose(
                PartComposition(
                    regions: composition?.regions ?? [], layout: composition?.layout ?? .vertical, partCount: count
                ))
            return
        }
        let first = composition?.regions.first
        let turn = rotation
        reset()
        rotation = turn
        crop = first?.boundingCrop
        quad = first
    }
}
