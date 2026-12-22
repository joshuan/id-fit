import CoreGraphics
import Foundation
import ImageIO
import PDFKit

/// Produces the final, export-ready content of a page: the source with its
/// crop and rotation applied, at full resolution. Sources are only ever read.
enum PageRenderer {
    /// Raster resolution for PDF pages that need perspective or composition.
    static let pdfRasterSize: CGFloat = 4000

    /// PDF sources stay vector — rasterizing a scanner's PDF would lose
    /// quality and bloat the file — so callers get the page itself plus the
    /// crop to apply while drawing.
    enum Content {
        case image(CGImage)
        case pdfPage(CGPDFPage, displayedSize: CGSize, crop: CropRect, rotation: Int)

        /// Size of the exported content in pixels (images) or points (PDF).
        var size: CGSize {
            switch self {
            case .image(let image):
                CGSize(width: image.width, height: image.height)
            case .pdfPage(_, let displayed, let crop, let rotation):
                CGSize(width: crop.width * displayed.width, height: crop.height * displayed.height)
                    .turned(by: rotation)
            }
        }
    }

    /// Nil when the page's file cannot be read, or the page is not finished.
    static func content(for page: Page, in folder: URL) -> Content? {
        let url = page.source.url(in: folder)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }

        if url.isPDF, !page.isWarped {
            guard let document = CGPDFDocument(url as CFURL),
                let pdfPage = document.page(at: (page.source.pdfPage ?? 0) + 1),
                let displayed = SourceGeometry.shared.size(for: page.source, in: folder)
            else { return nil }
            return .pdfPage(
                pdfPage, displayedSize: displayed, crop: page.crop ?? .whole, rotation: page.rotation
            )
        }

        guard let source = sourcePixels(for: page, at: url, in: folder) else { return nil }
        return render(source, for: page).map(Content.image)
    }

    /// Always pixels, whatever the source was — needed when writing an image
    /// format, where a PDF page cannot stay vector.
    static func image(for page: Page, in folder: URL) -> CGImage? {
        let url = page.source.url(in: folder)
        guard FileManager.default.fileExists(atPath: url.path),
            let source = sourcePixels(for: page, at: url, in: folder)
        else { return nil }
        return render(source, for: page)
    }

    /// The shape a straightened page is mapped onto, in the *unrotated*
    /// source's own space. The page's format decides it where there is one —
    /// held sideways when the page is turned — and otherwise the document's
    /// four corners are the only thing that says what shape it is.
    static func straighteningAspect(
        quad: DocumentQuad,
        outputRatio: Double?,
        rotation: Int,
        sourceSize: CGSize
    ) -> Double? {
        guard let outputRatio else { return quad.naturalAspect(sourceSize: sourceSize) }
        return CropGeometry.sourceAspect(outputRatio: outputRatio, rotation: rotation)
    }

    /// Shared by export and the live previews. Passing thumbnail pixels keeps
    /// interactive updates cheap while applying exactly the same geometry.
    static func render(_ source: CGImage, for page: Page) -> CGImage? {
        if let composition = page.composition {
            return PartCompositor.render(source, composition: composition, rotation: page.rotation)
        }
        let size = CGSize(width: source.width, height: source.height)
        if let quad = page.quad {
            guard
                let aspect = straighteningAspect(
                    quad: quad, outputRatio: page.outputRatio,
                    rotation: page.rotation, sourceSize: size),
                let corrected = PerspectiveCorrector.straighten(source, quad: quad, targetAspect: aspect)
            else { return nil }
            return rotate(corrected, by: page.rotation)
        }
        if page.tilt != 0 {
            let crop = TiltGeometry.fitted(
                page.crop ?? .whole,
                tilt: page.tilt, sourceSize: size
            )
            let aspect = CropGeometry.exportedRatio(crop, sourceSize: size)
            guard aspect > 0,
                let corrected = PerspectiveCorrector.straighten(
                    source, quad: TiltGeometry.derivedQuad(crop: crop, tilt: page.tilt, sourceSize: size),
                    targetAspect: aspect
                )
            else { return nil }
            return rotate(corrected, by: page.rotation)
        }
        return rotate(crop(source, to: page.crop), by: page.rotation)
    }

    /// The page's scan at full resolution. A PDF page has none of its own, so
    /// it is rasterized at a size that keeps the print usable.
    private static func sourcePixels(for page: Page, at url: URL, in folder: URL) -> CGImage? {
        guard url.isPDF else { return fullResolutionImage(at: url) }
        return ThumbnailProvider.shared.renderedImage(for: page.source, in: folder, maxPixel: pdfRasterSize)
    }

    /// Full-size pixels with the EXIF orientation baked in, so crop rects —
    /// which the user drew on an upright preview — line up.
    static func fullResolutionImage(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func crop(_ image: CGImage, to crop: CropRect?) -> CGImage {
        guard let crop else { return image }
        let size = CGSize(width: image.width, height: image.height)
        let rect = CropGeometry.pixelRect(crop, sourceSize: size).integral
        if crop.extendsBeyondScan { return padded(image, to: rect) ?? image }
        let clamped = rect.intersection(CGRect(origin: .zero, size: size))
        guard clamped.width >= 1, clamped.height >= 1,
            let cropped = image.cropping(to: clamped)
        else { return image }
        return cropped
    }

    /// The scan laid on white paper the size of `rect`, which reaches past
    /// it: the margin a trimmed scan needs to make up its format.
    private static func padded(_ image: CGImage, to rect: CGRect) -> CGImage? {
        let width = Int(rect.width), height = Int(rect.height)
        guard width >= 1, height >= 1,
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: sRGB,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // CoreGraphics measures y from the bottom; the crop from the top.
        context.draw(
            image,
            in: CGRect(
                x: -rect.minX,
                y: rect.maxY - CGFloat(image.height),
                width: CGFloat(image.width),
                height: CGFloat(image.height)
            ))
        return context.makeImage()
    }

    static func rotate(_ image: CGImage, by degrees: Int) -> CGImage {
        let normalized = QuarterTurn.normalized(degrees)
        guard normalized != 0 else { return image }

        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let size = CGSize(width: width, height: height).turned(by: normalized)

        guard
            let context = CGContext(
                data: nil,
                width: Int(size.width),
                height: Int(size.height),
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: workingSpace(for: image),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
            )
        else { return image }

        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.rotate(by: -CGFloat(normalized) * .pi / 180)
        context.draw(image, in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))
        return context.makeImage() ?? image
    }

    /// The colour space to redraw `image` in. A context with alpha can only
    /// be made in RGB: one asked for in a grayscale scan's own space is never
    /// created, and the scan came back unturned — drawn stretched into the
    /// frame of the turned page.
    static func workingSpace(for image: CGImage) -> CGColorSpace {
        if let space = image.colorSpace, space.model == .rgb { return space }
        return sRGB
    }

    /// The colour space of every canvas the app makes itself.
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
}
