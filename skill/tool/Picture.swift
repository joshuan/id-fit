import CoreGraphics
import CoreText
import Foundation
import UniformTypeIdentifiers

/// The pictures an agent looks at: scans under a grid, framings, contact sheets.
enum Picture {
    struct Cell {
        var image: CGImage
        var caption: String
    }

    static func write(_ image: CGImage, to url: URL) throws {
        try ImageWriter.write(image, to: url, type: .jpeg, inheritingMetadataFrom: nil)
    }

    // MARK: - Grid

    /// Lines at round fractions of the scan, numbered along the top and left.
    /// `region` is the part of the scan the image shows.
    static func grid(over image: CGImage, region: CropRect) -> CGImage {
        let size = CGSize(width: image.width, height: image.height)
        let font = max(14, max(size.width, size.height) / 70)
        return draw(size: size) { canvas in
            canvas.draw(image, in: CGRect(origin: .zero, size: size))
            for (start, length, vertical) in [(region.x, region.width, true), (region.y, region.height, false)] {
                let step = step(for: length, over: vertical ? size.width : size.height, font: font)
                var number = Int((start / step).rounded(.up))
                while Double(number) * step <= start + length + 1e-9 {
                    let fraction = Double(number) * step
                    let along = (fraction - start) / length
                    let isMain = number % 5 == 0
                    canvas.setStrokeColor(CGColor(red: 1, green: 0, blue: 0.6, alpha: isMain ? 0.9 : 0.45))
                    canvas.setLineWidth(isMain ? 2 : 1)
                    let text = String(format: step < 0.01 ? "%.3f" : "%.2f", fraction)
                    if vertical {
                        let x = along * size.width
                        canvas.strokeLineSegments(between: [CGPoint(x: x, y: 0), CGPoint(x: x, y: size.height)])
                        label(text, at: CGPoint(x: min(x + 2, size.width - font * 2.4), y: 2), font: font, in: canvas)
                    } else {
                        let y = along * size.height
                        canvas.strokeLineSegments(between: [
                            CGPoint(x: 0, y: size.height - y), CGPoint(x: size.width, y: size.height - y),
                        ])
                        label(text, at: CGPoint(x: 2, y: min(y + 2, size.height - font * 1.3)), font: font, in: canvas)
                    }
                    number += 1
                }
            }
        } ?? image
    }

    /// The finest round step that leaves room for its numbers.
    private static func step(for length: Double, over pixels: CGFloat, font: CGFloat) -> Double {
        [0.001, 0.002, 0.005, 0.01, 0.02, 0.05].first { pixels * $0 / length >= font * 3.6 } ?? 0.1
    }

    /// The image enlarged until its longer side is `side`, for a detail of a
    /// scan that has few pixels of its own.
    static func enlarged(_ image: CGImage, to side: CGFloat) -> CGImage {
        let size = CGSize(width: image.width, height: image.height)
        guard max(size.width, size.height) < side else { return image }
        let larger = fit(size, into: CGSize(width: side, height: side))
        return draw(size: larger) { $0.draw(image, in: CGRect(origin: .zero, size: larger)) } ?? image
    }

    // MARK: - Framing

    /// The scan with what is framed on it outlined, beside what comes out.
    static func framing(of page: Page, on scan: CGImage, result: CGImage?) -> CGImage {
        let size = CGSize(width: scan.width, height: scan.height)
        let gap: CGFloat = 24
        let shown = result.map { fit(CGSize(width: $0.width, height: $0.height), into: size) } ?? .zero
        let whole = CGSize(width: size.width + gap + max(shown.width, 1), height: size.height)
        return draw(size: whole) { canvas in
            canvas.setFillColor(CGColor(gray: 0.35, alpha: 1))
            canvas.fill(CGRect(origin: .zero, size: whole))
            canvas.draw(scan, in: CGRect(origin: .zero, size: size))
            for (index, quad) in outlines(of: page, sourceSize: size).enumerated() {
                let points = quad.corners.map { CGPoint(x: $0.x * size.width, y: (1 - $0.y) * size.height) }
                canvas.addLines(between: points)
                canvas.closePath()
                canvas.setStrokeColor(CGColor(red: 1, green: 0, blue: 0.2, alpha: 1))
                canvas.setLineWidth(3)
                canvas.strokePath()
                if page.composition != nil {
                    let place = CGPoint(x: quad.topLeft.x * size.width + 6, y: quad.topLeft.y * size.height + 6)
                    label("\(index + 1)", at: place, font: 28, in: canvas)
                }
            }
            if let result {
                canvas.draw(
                    result,
                    in: CGRect(
                        x: size.width + gap, y: size.height - shown.height, width: shown.width, height: shown.height))
            }
        } ?? scan
    }

    private static func outlines(of page: Page, sourceSize: CGSize) -> [DocumentQuad] {
        if let parts = page.composition { return parts.regions }
        if let quad = page.quad { return [quad] }
        return page.crop.map { [TiltGeometry.derivedQuad(crop: $0, tilt: page.tilt, sourceSize: sourceSize)] } ?? []
    }

    // MARK: - Contact sheet

    static func sheet(_ cells: [Cell]) throws -> CGImage {
        let columns = min(5, max(1, cells.count))
        let rows = (cells.count + columns - 1) / columns
        let cell = CGSize(width: 380, height: 440)
        let size = CGSize(width: cell.width * CGFloat(columns), height: cell.height * CGFloat(rows))
        let sheet = draw(size: size) { canvas in
            canvas.setFillColor(CGColor(gray: 0.35, alpha: 1))
            canvas.fill(CGRect(origin: .zero, size: size))
            for (index, item) in cells.enumerated() {
                let left = CGFloat(index % columns) * cell.width
                let top = CGFloat(index / columns) * cell.height
                let room = CGSize(width: cell.width - 16, height: cell.height - 44)
                let shown = fit(CGSize(width: item.image.width, height: item.image.height), into: room)
                canvas.draw(
                    item.image,
                    in: CGRect(
                        x: left + (cell.width - shown.width) / 2, y: size.height - top - 34 - shown.height,
                        width: shown.width, height: shown.height))
                label(item.caption, at: CGPoint(x: left + 8, y: top + 6), font: 16, width: room.width, in: canvas)
            }
        }
        guard let sheet else { throw ToolError("could not draw the overview") }
        return sheet
    }

    // MARK: - Drawing

    private static func fit(_ size: CGSize, into room: CGSize) -> CGSize {
        let scale = min(room.width / size.width, room.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    private static func draw(size: CGSize, _ work: (CGContext) -> Void) -> CGImage? {
        guard
            let canvas = CGContext(
                data: nil, width: Int(size.width.rounded(.up)), height: Int(size.height.rounded(.up)),
                bitsPerComponent: 8, bytesPerRow: 0, space: PageRenderer.sRGB,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        canvas.interpolationQuality = .high
        work(canvas)
        return canvas.makeImage()
    }

    /// Text on a dark plate, placed by its top-left corner measured from the
    /// top of the canvas.
    private static func label(
        _ text: String, at point: CGPoint, font size: CGFloat, width: CGFloat = .infinity, in canvas: CGContext
    ) {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(
                "Menlo" as CFString, size, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
        ]
        let full = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let dots = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
        let line = width.isFinite ? CTLineCreateTruncatedLine(full, width, .middle, dots) ?? full : full
        let plate = CGRect(
            x: point.x, y: CGFloat(canvas.height) - point.y - size * 1.25,
            width: CTLineGetTypographicBounds(line, nil, nil, nil) + 4, height: size * 1.25)
        canvas.setFillColor(CGColor(gray: 0, alpha: 0.7))
        canvas.fill(plate)
        canvas.textPosition = CGPoint(x: plate.minX + 2, y: plate.minY + size * 0.3)
        CTLineDraw(line, canvas)
    }
}
