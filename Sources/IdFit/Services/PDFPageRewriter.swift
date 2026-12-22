import CoreGraphics
import Foundation
import PDFKit

/// Writes a page's edits into the pages of a PDF.
///
/// Cropping a PDF means narrowing its crop box — the page content stays
/// untouched and fully vector. What a crop box cannot express is replaced by
/// the corrected pixels, that page alone: the rest of the file keeps its own
/// content, and a page the document never mentions is not touched at all.
enum PDFPageRewriter {
    /// Applies these pages' edits to the file they stand on, leaving pages the
    /// file no longer has to the caller.
    ///
    /// - Returns: the pages written. One missing from the answer kept its
    ///   edits, because there was nothing to put them in.
    static func apply(_ pages: [Page], toFileAt url: URL, in folder: URL) throws -> [Page] {
        guard let document = PDFDocument(url: url) else {
            throw ImageWriter.WriteError.unsupportedFormat(url.lastPathComponent)
        }
        // The documents the replacement pages came out of. A page inserted from
        // elsewhere still reads its content through the document that made it,
        // so they have to outlive the write.
        var sources: [PDFDocument] = []
        var written: [Page] = []

        for page in pages {
            let index = page.source.pdfPage ?? 0
            guard index >= 0, index < document.pageCount, let pdfPage = document.page(at: index) else { continue }
            if needsPixels(page) {
                let (source, replacement) = try rasterized(page, in: folder, replacing: pdfPage)
                sources.append(source)
                document.removePage(at: index)
                document.insert(replacement, at: index)
            } else {
                narrow(pdfPage, to: page)
            }
            written.append(page)
        }

        if !written.isEmpty { try write(document, readingFrom: sources, to: url) }
        return written
    }

    /// One page of a shared PDF as this page frames it, as a PDF of its own —
    /// the rest of the file is somebody else's and stays where it is.
    static func writeCopy(of page: Page, from url: URL, to destination: URL, in folder: URL) throws {
        guard let document = PDFDocument(url: url),
            let original = document.page(at: page.source.pdfPage ?? 0)
        else { throw ImageWriter.WriteError.unsupportedFormat(url.lastPathComponent) }

        let copy = PDFDocument()
        if needsPixels(page) {
            let (source, replacement) = try rasterized(page, in: folder, replacing: original)
            copy.insert(replacement, at: 0)
            try write(copy, readingFrom: [source], to: destination)
        } else {
            guard let vector = original.copy() as? PDFPage else {
                throw ImageWriter.WriteError.unsupportedFormat(url.lastPathComponent)
            }
            narrow(vector, to: page)
            copy.insert(vector, at: 0)
            try write(copy, readingFrom: [document], to: destination)
        }
    }

    /// Takes pages out of a PDF.
    static func cut(_ indexes: Set<Int>, from document: PDFDocument, at url: URL) throws {
        for index in indexes.sorted(by: >) { document.removePage(at: index) }
        try write(document, readingFrom: [], to: url)
    }

    private static func write(
        _ document: PDFDocument, readingFrom sources: [PDFDocument], to url: URL
    ) throws {
        try withExtendedLifetime(sources) {
            try AtomicFile.write(to: url) { temporary in
                guard document.write(to: temporary) else {
                    throw ImageWriter.WriteError.encodingFailed(url.lastPathComponent)
                }
            }
        }
    }

    /// The page as corrected pixels, which already carry the crop and both
    /// turns — together with the document that has to outlive it.
    private static func rasterized(
        _ page: Page, in folder: URL, replacing original: PDFPage
    ) throws -> (source: PDFDocument, page: PDFPage) {
        guard let source = rasterizedPage(for: page, in: folder, replacing: original),
            let replacement = source.page(at: 0)
        else { throw ImageWriter.WriteError.encodingFailed(page.source.displayName) }
        return (source, replacement)
    }

    // MARK: - One page

    /// A page a crop box cannot say: a warp, a fine turn, parts, or white
    /// margin past the edge of the page — a crop box can only narrow a page,
    /// never add paper to it. Such a page is replaced by its pixels.
    private static func needsPixels(_ page: Page) -> Bool {
        page.isWarped || page.crop?.extendsBeyondScan == true
    }

    /// Narrows a PDF page's crop box to what the page is framed on and turns
    /// it — the whole of a crop, for a page that stays vector.
    private static func narrow(_ pdfPage: PDFPage, to page: Page) {
        let box = pdfPage.bounds(for: .cropBox)
        if let crop = page.crop, box.width > 0, box.height > 0 {
            // The stored crop is relative to the page as displayed, so it has
            // to be turned back into the page's own coordinates, and flipped
            // because PDF y grows upwards.
            let inPageSpace = CropGeometry.rotated(crop, by: -pdfPage.rotation)
            let newBox = CGRect(
                x: box.minX + inPageSpace.x * box.width,
                y: box.minY + box.height - (inPageSpace.y + inPageSpace.height) * box.height,
                width: inPageSpace.width * box.width,
                height: inPageSpace.height * box.height
            )
            pdfPage.setBounds(newBox, for: .cropBox)
        }
        if page.rotation != 0 {
            pdfPage.rotation = pdfPage.rotation + page.rotation
        }
    }

    /// A one-page PDF holding the warped page as corrected pixels.
    ///
    /// The correction resamples, so how many pixels it happens to land on says
    /// nothing about how big the page is; the part of the original it covers is
    /// what decides that, and keeping it means a page applied to its own file
    /// still prints at the size it always did.
    private static func rasterizedPage(
        for page: Page,
        in folder: URL,
        replacing pdfPage: PDFPage
    ) -> PDFDocument? {
        let box = pdfPage.bounds(for: .cropBox)
        guard box.width > 0, box.height > 0 else { return nil }

        guard let image = PageRenderer.image(for: page, in: folder) else { return nil }

        let displayed = displayedSize(of: pdfPage)
        let size: CGSize
        if page.composition != nil {
            // Keep the parts at their original physical scale, including the
            // combined margins and gaps. Using the output image's aspect also
            // avoids stretching it back to the source page's proportions.
            guard
                let source = ThumbnailProvider.shared.renderedImage(
                    for: page.source, in: folder, maxPixel: PageRenderer.pdfRasterSize
                )
            else { return nil }
            let pointsPerPixel = max(displayed.width, displayed.height) / CGFloat(max(source.width, source.height))
            size = CGSize(
                width: CGFloat(image.width) * pointsPerPixel,
                height: CGFloat(image.height) * pointsPerPixel)
        } else {
            guard let warped = warpedPageSize(for: page, displayed: displayed) else { return nil }
            size = warped
        }
        guard size.width >= 1, size.height >= 1 else { return nil }

        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: size)
        guard let consumer = CGDataConsumer(data: data),
            let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else { return nil }

        context.beginPage(mediaBox: &mediaBox)
        // As JPEG rather than as raw pixels: this replaces the user's own file,
        // and a scan that grew fivefold on the way through is not an original
        // anybody wants back.
        context.draw(ImageWriter.jpegBacked(image) ?? image, in: mediaBox)
        context.endPage()
        context.closePDF()

        return PDFDocument(data: data as Data)
    }

    /// The page as crops describe it: its crop box with its own rotation
    /// applied, which is what `SourceGeometry` reports and what normalized
    /// coordinates are measured against.
    private static func displayedSize(of pdfPage: PDFPage) -> CGSize {
        pdfPage.bounds(for: .cropBox).size.turned(by: pdfPage.rotation)
    }

    /// The size, in points, the corrected content is given: the region of the
    /// page it came from, held to the shape straightening maps it onto and
    /// never smaller than that region in either direction.
    private static func warpedPageSize(
        for page: Page,
        displayed: CGSize
    ) -> CGSize? {
        let region: CropRect
        let aspect: Double

        if let quad = page.quad {
            region = quad.boundingCrop
            guard
                let value = PageRenderer.straighteningAspect(
                    quad: quad, outputRatio: page.outputRatio, rotation: page.rotation, sourceSize: displayed
                )
            else { return nil }
            aspect = value
        } else {
            // The same fit the export makes: a turned rectangle needs more room
            // than the crop itself, and the crop gives up what it cannot have.
            let crop = page.crop ?? .whole
            // Untilted, the crop is the region as it stands — margins past the
            // page included, which is the paper the page is being given.
            region = page.tilt == 0 ? crop : TiltGeometry.fitted(crop, tilt: page.tilt, sourceSize: displayed)
            aspect = CropGeometry.exportedRatio(region, sourceSize: displayed)
        }
        guard aspect > 0 else { return nil }

        let width = max(region.width * displayed.width, region.height * displayed.height * aspect)
        // The shape above is the unrotated page's; the content has already been
        // turned, so the page turns with it.
        return CGSize(width: width, height: width / aspect).turned(by: page.rotation)
    }
}
