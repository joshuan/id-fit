import SwiftUI

/// Draws the page with a dimmed area outside the crop and drag handles on its
/// corners and edges. Editing happens in the page's rotated pixel space, which
/// is the same space the exported image lives in.
struct CropCanvas: View {
    let image: CGImage
    let displayedSize: CGSize
    let crop: CropRect?
    /// Clockwise degrees the page is turned by. The crop frame stays upright
    /// and still while the image turns beneath it, which is exactly what the
    /// export does with the region the frame ends up over.
    let tilt: Double
    let outputRatio: Double?
    let onChange: (CropRect) -> Void
    /// Called with a freehand rectangle drawn on a page that has no crop yet.
    let onDraw: (CropRect) -> Void
    /// Called once, when a corner has been pulled out of square with Command
    /// held — the deliberate gesture that starts perspective correction.
    let onDistort: (DocumentQuad) -> Void

    @State private var drag: Drag?
    @State private var drawn: CropRect?
    /// The corner the pointer is over, for the magnifier to follow.
    @State private var hoveredCorner: CropGeometry.Corner?

    /// What a drag took hold of, and everything decided at the grab: it must
    /// not change its mind halfway through.
    private struct Drag {
        enum Grip: Equatable {
            case frame
            case corner(CropGeometry.Corner)
            case edge(CropGeometry.Edge)
        }

        let grip: Grip
        let start: CropRect
        /// Whether this drag may take the crop past the scan: Option held, or a
        /// crop that already reaches past it. What lies beyond comes out as
        /// white paper — the margin a trimmed scan needs to make up its format.
        /// Not on a turned page, whose turn keeps the frame on the scan.
        let allowsMargins: Bool
        /// The corners while one is being pulled out of square. Committed on
        /// release, so the page does not switch editors mid-drag.
        var distorted: DocumentQuad?

        var corner: CropGeometry.Corner? {
            if case .corner(let corner) = grip { corner } else { nil }
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let canvas = CanvasGeometry(scanSize: displayedSize, in: geometry.size, showing: visibleExtent)

            ZStack(alignment: .topLeading) {
                if let crop, crop.extendsBeyondScan {
                    margin(canvas.rect(crop))
                }
                ScanPicture(
                    image: image, frame: canvas.frame, tilt: tilt, anchor: tiltAnchor,
                    // The sheet casts the shadow when the scan lies on white
                    // margin; cast by the scan, it would grey the margin.
                    castsShadow: crop?.extendsBeyondScan != true
                )
                if let crop {
                    dimming(around: crop, on: canvas, size: geometry.size)
                    if let distorted = drag?.distorted {
                        QuadShape(points: canvas.points(distorted))
                            .contrastStroke()
                            .allowsHitTesting(false)
                    } else {
                        frameLayers(crop, on: canvas)
                    }
                    corners(of: crop, on: canvas)
                    if let corner = drag?.corner ?? hoveredCorner {
                        // The magnifier looks at the untilted scan, so it has
                        // to be pointed at where the handle's corner actually
                        // falls on it.
                        CornerLoupe(
                            image: image, corner: corner, quad: drag?.distorted ?? turnedQuad(crop), canvas: canvas)
                    }
                } else {
                    // Nothing framed yet: let the user draw this page's crop.
                    TouchArea(frame: canvas.frame, pointer: .rectSelection)
                        .gesture(drawGesture(on: canvas))
                    if let drawn {
                        drawnFrame(canvas.rect(drawn))
                    }
                }
            }
        }
        // Esc in the middle of a drag takes away the layer that would have
        // reported its end.
        .onChange(of: crop == nil) { drag = nil }
    }

    // MARK: - Layers

    /// The paper the page is being given, under the scan.
    private func margin(_ rect: CGRect) -> some View {
        Rectangle()
            .fill(.white)
            .frame(width: rect.width, height: rect.height)
            .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
            .offset(x: rect.minX, y: rect.minY)
            .allowsHitTesting(false)
    }

    private func drawnFrame(_ rect: CGRect) -> some View {
        Rectangle()
            .contrastStroke(dash: [6, 4])
            .background(Rectangle().fill(.white.opacity(0.12)))
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .allowsHitTesting(false)
    }

    /// Darkens what the crop leaves out. A crop reaching past the scan (never on
    /// a turned page) widens the area to hold it: a hole sticking out of the
    /// area would be filled by the even-odd rule, greying the white margin.
    private func dimming(around crop: CropRect, on canvas: CanvasGeometry, size: CGSize) -> some View {
        let rect = canvas.rect(crop)
        let distorted = drag?.distorted
        return DimmedArea(
            area: crop.extendsBeyondScan && distorted == nil
                ? DimmedArea.corners(of: canvas.frame.union(rect))
                : pictureCorners(on: canvas),
            hole: distorted.map(canvas.points) ?? DimmedArea.corners(of: rect)
        )
        .fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func frameLayers(_ crop: CropRect, on canvas: CanvasGeometry) -> some View {
        let rect = canvas.rect(crop)

        Rectangle()
            .contrastStroke()
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .allowsHitTesting(false)
        TouchArea(frame: rect, pointer: drag?.grip == .frame ? .grabActive : .grabIdle)
            .gesture(gesture(.frame, on: canvas))

        // Thirds are how a page gets placed by eye, so they appear for as long
        // as it is being placed.
        if drag != nil {
            ThirdsGuides()
                .stroke(.white.opacity(0.4), lineWidth: 0.5)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
                .allowsHitTesting(false)
        }

        ForEach(CropGeometry.Edge.allCases, id: \.self) { edge in
            TouchArea(frame: strip(along: edge, of: rect), pointer: .frameResize(position: edge.resizePosition))
                .gesture(gesture(.edge(edge), on: canvas))
        }
    }

    private func corners(of crop: CropRect, on canvas: CanvasGeometry) -> some View {
        let quad = drag?.distorted ?? DocumentQuad(crop)
        return ForEach(CropGeometry.Corner.allCases, id: \.self) { corner in
            CornerHandle(
                point: canvas.point(quad[corner]),
                pointer: .frameResize(position: corner.resizePosition),
                reach: reach(CornerHandle.reach, in: canvas.rect(crop))
            )
            .onHover { hoveredCorner = $0 ? corner : (hoveredCorner == corner ? nil : hoveredCorner) }
            .gesture(gesture(.corner(corner), on: canvas))
        }
    }

    // MARK: - Drawing a crop

    private func drawGesture(on canvas: CanvasGeometry) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { drawn = canvas.drawn(from: $0.startLocation, to: $0.location) }
            .onEnded { value in
                drawn = nil
                let rect = canvas.drawn(from: value.startLocation, to: value.location)
                // Ignore stray clicks that would produce a degenerate crop.
                guard rect.width > CropGeometry.minimumFraction, rect.height > CropGeometry.minimumFraction
                else { return }
                onDraw(crop(coveringDrawn: rect, on: canvas))
            }
    }

    /// The crop a rectangle drawn on the page stands for.
    ///
    /// On a tilted page the drawing was made while the image turned about the
    /// canvas's centre, and the crop that comes out of it will turn the image
    /// about itself instead — so its centre has to be carried back through that
    /// same turn for the new frame to cover what was drawn over.
    private func crop(coveringDrawn rect: CropRect, on canvas: CanvasGeometry) -> CropRect {
        guard tilt != 0 else { return rect }
        let drawn = canvas.rect(rect)
        let centre = canvas.fraction(
            at: turned(CGPoint(x: drawn.midX, y: drawn.midY), about: anchorPoint(on: canvas), by: -tilt)
        )
        return CropRect(
            x: centre.x - rect.width / 2, y: centre.y - rect.height / 2, width: rect.width, height: rect.height
        ).clampedToUnitSquare()
    }

    // MARK: - Dragging a crop

    /// Every drag on the frame, whatever it took hold of.
    ///
    /// Tracked by how far the pointer moved rather than where it is: a location
    /// is reported in the space of the layer the gesture is attached to, while a
    /// translation is a plain delta and needs no conversion.
    private func gesture(_ grip: Drag.Grip, on canvas: CanvasGeometry) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard let crop else { return }
                var current = drag ?? grab(grip, of: crop)
                if let corner = current.corner, current.distorted != nil {
                    // Pulling a corner out of square on a tilted page starts
                    // from the corners the tilt already implies, so the shape
                    // does not jump upright the moment it is grabbed.
                    current.distorted = canvas.dragging(corner, of: turnedQuad(current.start), by: value.translation)
                } else {
                    onChange(cropped(current, by: canvas.pixels(value.translation)))
                }
                drag = current
            }
            .onEnded { _ in
                let distorted = drag?.distorted
                drag = nil
                if let distorted { onDistort(distorted) }
            }
    }

    private func grab(_ grip: Drag.Grip, of crop: CropRect) -> Drag {
        let modifiers = NSEvent.modifierFlags
        var grabbed = Drag(
            grip: grip,
            start: crop,
            allowsMargins: tilt == 0 && (modifiers.contains(.option) || crop.extendsBeyondScan)
        )
        if grabbed.corner == nil {
            // The pointer is demonstrably not on a corner, so a magnifier left
            // over from one has nothing to show.
            hoveredCorner = nil
        } else if modifiers.contains(.command) {
            // Perspective is pulled out of a corner; an edge has none to pull.
            grabbed.distorted = turnedQuad(crop)
        }
        return grabbed
    }

    /// The crop as this drag has it now.
    private func cropped(_ drag: Drag, by delta: CGSize) -> CropRect {
        let area = drag.allowsMargins ? CropGeometry.marginArea(sourceSize: displayedSize) : nil
        switch drag.grip {
        case .frame:
            return area.map {
                CropGeometry.moved(drag.start, byPixels: delta, sourceSize: displayedSize, within: $0)
            } ?? TiltGeometry.moved(drag.start, byPixels: delta, tilt: tilt, sourceSize: displayedSize)
        case .corner(let corner):
            let origin = CropGeometry.cornerPoint(corner, of: drag.start, sourceSize: displayedSize)
            let point = CGPoint(x: origin.x + delta.width, y: origin.y + delta.height)
            return area.map {
                CropGeometry.resized(
                    drag.start, corner: corner, toPixelPoint: point,
                    outputRatio: outputRatio, sourceSize: displayedSize, within: $0
                )
            }
                ?? TiltGeometry.resized(
                    drag.start, corner: corner, toPixelPoint: point,
                    outputRatio: outputRatio, tilt: tilt, sourceSize: displayedSize
                )
        case .edge(let edge):
            let origin = CropGeometry.edgePoint(edge, of: drag.start, sourceSize: displayedSize)
            let point = CGPoint(x: origin.x + delta.width, y: origin.y + delta.height)
            return area.map {
                CropGeometry.resized(
                    drag.start, edge: edge, toPixelPoint: point,
                    outputRatio: outputRatio, sourceSize: displayedSize, within: $0
                )
            }
                ?? TiltGeometry.resized(
                    drag.start, edge: edge, toPixelPoint: point,
                    outputRatio: outputRatio, tilt: tilt, sourceSize: displayedSize
                )
        }
    }

    // MARK: - The turn

    /// The scan, and the crop as well where it reaches past it — so white
    /// margins stay on the canvas. Measured on the crop a drag started from,
    /// so the page does not rescale under the pointer mid-drag; it settles
    /// when the drag ends.
    private var visibleExtent: CGRect {
        let scan = CanvasGeometry.wholeScan
        guard tilt == 0, let shown = drag?.start ?? crop, shown.extendsBeyondScan else { return scan }
        return scan.union(CGRect(x: shown.x, y: shown.y, width: shown.width, height: shown.height))
    }

    /// The point the image turns about: the crop's own centre, so the crop
    /// keeps covering the same corner of the document as the page turns, or the
    /// middle of the picture while there is nothing framed yet.
    private var tiltAnchor: UnitPoint {
        guard let crop else { return .center }
        return UnitPoint(x: crop.x + crop.width / 2, y: crop.y + crop.height / 2)
    }

    private func anchorPoint(on canvas: CanvasGeometry) -> CGPoint {
        canvas.point(CGPoint(x: tiltAnchor.x, y: tiltAnchor.y))
    }

    /// The corners of the crop as they fall on the untilted scan.
    private func turnedQuad(_ crop: CropRect) -> DocumentQuad {
        TiltGeometry.derivedQuad(crop: crop, tilt: tilt, sourceSize: displayedSize)
    }

    /// The picture's own four corners on the canvas — turned with the page, so
    /// the dimming follows it rather than the upright box it started in.
    private func pictureCorners(on canvas: CanvasGeometry) -> [CGPoint] {
        let corners = DimmedArea.corners(of: canvas.frame)
        guard tilt != 0 else { return corners }
        return corners.map { turned($0, about: anchorPoint(on: canvas), by: tilt) }
    }

    private func turned(_ point: CGPoint, about anchor: CGPoint, by degrees: Double) -> CGPoint {
        let radians = degrees * .pi / 180
        let dx = point.x - anchor.x
        let dy = point.y - anchor.y
        return CGPoint(
            x: anchor.x + dx * cos(radians) - dy * sin(radians),
            y: anchor.y + dx * sin(radians) + dy * cos(radians)
        )
    }

    // MARK: - Room for the pointer

    /// Handles sit on top of the area that moves the crop, so on a small crop
    /// they can leave nothing to grab: four 32 pt corner squares alone swallow
    /// a crop 64 pt across. None of them may claim more than a third of the
    /// crop's shorter side, which always leaves the middle third free to move.
    private func reach(_ full: CGFloat, in rect: CGRect) -> CGFloat {
        min(full, min(rect.width, rect.height) / 3)
    }

    /// An invisible strip along one edge, stopping short of the corner squares
    /// so that the ends of an edge still resize in two directions.
    private func strip(along edge: CropGeometry.Edge, of rect: CGRect) -> CGRect {
        let thickness = reach(24, in: rect)
        let inset = reach(CornerHandle.reach, in: rect) / 2
        let across = rect.insetBy(dx: inset, dy: 0)
        let down = rect.insetBy(dx: 0, dy: inset)
        return switch edge {
        case .top: CGRect(x: across.minX, y: rect.minY - thickness / 2, width: across.width, height: thickness)
        case .bottom: CGRect(x: across.minX, y: rect.maxY - thickness / 2, width: across.width, height: thickness)
        case .left: CGRect(x: rect.minX - thickness / 2, y: down.minY, width: thickness, height: down.height)
        case .right: CGRect(x: rect.maxX - thickness / 2, y: down.minY, width: thickness, height: down.height)
        }
    }
}

extension CropGeometry.Corner {
    fileprivate var resizePosition: FrameResizePosition {
        switch self {
        case .topLeft: .topLeading
        case .topRight: .topTrailing
        case .bottomLeft: .bottomLeading
        case .bottomRight: .bottomTrailing
        }
    }
}

extension CropGeometry.Edge {
    fileprivate var resizePosition: FrameResizePosition {
        switch self {
        case .top: .top
        case .bottom: .bottom
        case .left: .leading
        case .right: .trailing
        }
    }
}

/// The rule-of-thirds lines drawn inside the crop while it is being placed.
private struct ThirdsGuides: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for step in 1...2 {
            let x = rect.minX + rect.width * CGFloat(step) / 3
            path.move(to: CGPoint(x: x, y: rect.minY))
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
            let y = rect.minY + rect.height * CGFloat(step) / 3
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }
}
