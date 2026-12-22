import CoreGraphics
import Foundation
import ImageIO

/// Composes the pages, in order and with their crops applied, into one PDF.
enum PDFExporter {
    struct Result: Sendable {
        var exportedPages: Int
        var skippedPages: [String]
    }

    enum ExportError: LocalizedError {
        case noPages
        case cannotCreateFile
        case unreadablePages([String])

        var errorDescription: String? {
            switch self {
            case .noPages: "There is nothing to export."
            case .cannotCreateFile: "The PDF file could not be created at that location."
            case .unreadablePages(let names): "Some pages could not be read: \(names.joined(separator: ", "))."
            }
        }
    }

    /// Writes the PDF. Pages whose source file is missing are skipped and
    /// reported rather than aborting the whole export — unless every page is
    /// required, as when the pages are about to be deleted on the strength of
    /// this file. A PDF that cannot be made leaves the destination as it was.
    static func export(
        pages: [Page],
        folder: URL,
        to destination: URL,
        paper: PaperSize,
        requiringEveryPage: Bool = false
    ) throws -> Result {
        guard !pages.isEmpty else { throw ExportError.noPages }
        var result = Result(exportedPages: 0, skippedPages: [])

        try AtomicFile.write(to: destination) { temporary in
            guard let context = CGContext(temporary as CFURL, mediaBox: nil, nil) else {
                throw ExportError.cannotCreateFile
            }
            for page in pages {
                // Full-size pixels of one page at a time: a folder of scans
                // does not fit in memory all at once.
                let drawn = autoreleasepool { draw(page, folder: folder, paper: paper, context: context) }
                if drawn {
                    result.exportedPages += 1
                } else {
                    result.skippedPages.append(page.source.displayName)
                }
            }
            context.closePDF()

            guard result.exportedPages > 0 else { throw ExportError.noPages }
            guard !requiringEveryPage || result.skippedPages.isEmpty else {
                throw ExportError.unreadablePages(result.skippedPages)
            }
        }
        return result
    }

    /// Adds one page to the PDF. Answers false for a page that cannot be drawn.
    private static func draw(_ page: Page, folder: URL, paper: PaperSize, context: CGContext) -> Bool {
        guard let content = PageRenderer.content(for: page, in: folder) else { return false }
        let size = content.size
        guard size.width > 0, size.height > 0 else { return false }

        let pageSize = pageSize(for: content, page: page, folder: folder, paper: paper)
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        context.beginPage(mediaBox: &mediaBox)
        draw(content, in: fittedRect(aspect: size.width / size.height, in: pageSize), context: context)
        context.endPage()
        return true
    }

    // MARK: - Layout

    private static func pageSize(
        for content: PageRenderer.Content,
        page: Page,
        folder: URL,
        paper: PaperSize
    ) -> CGSize {
        let contentSize = content.size

        guard let portrait = paper.portraitSize else {
            switch content {
            case .image:
                // Convert pixels to points using the scan's own resolution, so
                // the printed size matches the original document.
                let dpi = SourceGeometry.shared.dpi(for: page.source, in: folder)
                let scale = 72.0 / dpi
                return CGSize(width: contentSize.width * scale, height: contentSize.height * scale)
            case .pdfPage:
                return contentSize
            }
        }

        let isLandscape = contentSize.width > contentSize.height
        return isLandscape
            ? CGSize(width: portrait.height, height: portrait.width)
            : portrait
    }

    private static func fittedRect(aspect: CGFloat, in pageSize: CGSize) -> CGRect {
        var width = pageSize.width
        var height = width / aspect
        if height > pageSize.height {
            height = pageSize.height
            width = height * aspect
        }
        return CGRect(
            x: (pageSize.width - width) / 2,
            y: (pageSize.height - height) / 2,
            width: width,
            height: height
        )
    }

    // MARK: - Drawing

    private static func draw(_ content: PageRenderer.Content, in rect: CGRect, context: CGContext) {
        switch content {
        case .image(let image):
            // JPEG, not raw pixels: the export exists to be printed or emailed,
            // and a bitmap page costs ten times what the same page costs
            // compressed.
            context.draw(ImageWriter.jpegBacked(image) ?? image, in: rect)

        case .pdfPage(let pdfPage, let displayed, let crop, let rotation):
            // Work in the rotated view of the page, so the crop, the page and
            // `rect` all share one coordinate system.
            let turned = CropGeometry.rotated(crop, by: rotation)
            let fullTurned = displayed.turned(by: rotation)
            guard turned.width > 0, turned.height > 0 else { return }

            // Scale the whole page up so that just the cropped window fills
            // `rect`, then clip everything outside it away.
            let scale = rect.width / (turned.width * fullTurned.width)
            let fullSize = CGSize(width: fullTurned.width * scale, height: fullTurned.height * scale)

            // PDF space has its origin at the bottom-left, crop rects at the
            // top-left, hence the flipped y.
            let target = CGRect(
                x: rect.minX - turned.x * fullSize.width,
                y: rect.minY - (1 - turned.y - turned.height) * fullSize.height,
                width: fullSize.width,
                height: fullSize.height
            )

            context.saveGState()
            context.clip(to: rect)
            // A crop reaching past the page is made up with white paper.
            if crop.extendsBeyondScan {
                context.setFillColor(CGColor(gray: 1, alpha: 1))
                context.fill(rect)
            }
            context.concatenate(
                pdfPage.getDrawingTransform(.cropBox, rect: target, rotate: Int32(rotation), preserveAspectRatio: true)
            )
            context.drawPDFPage(pdfPage)
            context.restoreGState()
        }
    }
}
