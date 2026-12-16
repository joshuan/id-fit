import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Testing
@testable import IdFit

/// A scan trimmed narrower than the sheet it was printed on is made up to its
/// format with white paper, rather than having its height cut to fit.
@Suite struct WhiteMarginTests {
    private let a4 = AspectRatio(width: 210, height: 297)

    /// 400×600 black: narrower than A4 would be at that height (424×600).
    private static func narrowScan() -> CGImage {
        let context = CGContext(data: nil, width: 400, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
        return context.makeImage()!
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) -> Int {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        bytes.withUnsafeMutableBytes {
            let context = CGContext(data: $0.baseAddress, width: image.width, height: image.height,
                                    bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return Int(bytes[(y * image.width + x) * 4])
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("id-fit-margins-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func writePNG(_ image: CGImage, to url: URL) throws {
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    @Test func theWholeScanFitsItsFormatWithMarginsSplitEvenly() {
        let size = CGSize(width: 400, height: 600)
        let crop = CropGeometry.wholeScanWithMargins(outputRatio: a4.ratio, sourceSize: size)
        #expect(crop.extendsBeyondScan)
        #expect(abs(crop.height - 1) < 0.0001)
        #expect(abs(CropGeometry.exportedRatio(crop, sourceSize: size) - a4.ratio) < 0.0001)
        #expect(abs(crop.x + crop.width / 2 - 0.5) < 0.0001)
    }

    @Test func aCornerDraggedPastTheScanKeepsTheFormatOnlyWhenAllowed() {
        let size = CGSize(width: 400, height: 600)
        let crop = CropGeometry.centeredCrop(outputRatio: a4.ratio, sourceSize: size)
        let past = CGPoint(x: -60, y: 640)
        let clamped = CropGeometry.resized(crop, corner: .bottomLeft, toPixelPoint: past,
                                           outputRatio: a4.ratio, sourceSize: size)
        #expect(!clamped.extendsBeyondScan)

        let free = CropGeometry.resized(crop, corner: .bottomLeft, toPixelPoint: past,
                                        outputRatio: a4.ratio, sourceSize: size,
                                        within: CropGeometry.marginArea(sourceSize: size))
        #expect(free.extendsBeyondScan)
        #expect(free.x < 0)
        #expect(abs(CropGeometry.exportedRatio(free, sourceSize: size) - a4.ratio) < 0.0001)
    }

    @Test func theMarginRendersWhiteAndTheScanStaysWhereItWas() {
        let crop = CropRect(x: -0.25, y: 0, width: 1.25, height: 1)
        let image = PageRenderer.crop(Self.narrowScan(), to: crop)
        #expect(image.width == 500)
        #expect(image.height == 600)
        #expect(pixel(image, x: 20, y: 300) == 255)
        #expect(pixel(image, x: 300, y: 300) == 0)
    }

    @MainActor
    @Test func applyingGivesTheImageItsPaper() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("scan.png")
        try writePNG(Self.narrowScan(), to: file)

        let store = DocumentStore()
        await store.openFolder(folder)
        let ids = store.state.pages.map(\.id)
        store.setAspectRatio(a4, forPageIDs: ids)
        store.fitWholeScanWithMargins(forPageIDs: ids)
        #expect(store.state.pages[0].crop?.extendsBeyondScan == true)

        await store.applyToOriginals(makeBackup: false)
        #expect(store.lastError == nil)
        let written = try #require(PageRenderer.fullResolutionImage(at: file))
        #expect(written.height == 600)
        #expect(abs(Double(written.width) / Double(written.height) - a4.ratio) < 0.01)
        #expect(pixel(written, x: 2, y: 300) == 255)
        #expect(pixel(written, x: written.width / 2, y: 300) == 0)
    }

    @MainActor
    @Test func aPDFPageWithMarginsIsReplacedByItsPixels() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("scan.pdf")
        var box = CGRect(x: 0, y: 0, width: 400, height: 600)
        let context = try #require(CGContext(file as CFURL, mediaBox: &box, nil))
        context.beginPage(mediaBox: &box)
        context.draw(Self.narrowScan(), in: box)
        context.endPage()
        context.closePDF()

        let store = DocumentStore()
        await store.openFolder(folder)
        let ids = store.state.pages.map(\.id)
        store.setAspectRatio(a4, forPageIDs: ids)
        store.fitWholeScanWithMargins(forPageIDs: ids)
        await store.applyToOriginals(makeBackup: false)
        #expect(store.lastError == nil)

        let page = try #require(PDFDocument(url: file)?.page(at: 0))
        let bounds = page.bounds(for: .cropBox)
        // A crop box can only narrow a page; this one grew to A4.
        #expect(abs(bounds.width / bounds.height - a4.ratio) < 0.01)
        #expect(bounds.height >= 599)
    }
}
