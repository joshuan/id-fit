import CoreGraphics
import Testing
@testable import IdFit

/// Scanners often save documents as grayscale JPEGs, which are drawn through
/// the same paths as colour scans.
@Suite struct GrayscaleScanTests {
    /// 300×200 gray, black on the left third, white elsewhere.
    private static func grayScan() -> CGImage {
        let context = CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceGray(),
                                bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 200))
        return context.makeImage()!
    }

    private func brightness(_ image: CGImage, x: Int, y: Int) -> Int {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        bytes.withUnsafeMutableBytes {
            let context = CGContext(data: $0.baseAddress, width: image.width, height: image.height,
                                    bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        // Rows in memory run from the top.
        return Int(bytes[(y * image.width + x) * 4])
    }

    @Test func aGrayscaleScanTurnsAQuarter() {
        let turned = PageRenderer.rotate(Self.grayScan(), by: 90)
        #expect(turned.width == 200)
        #expect(turned.height == 300)
        // Turned clockwise, the black left third becomes the top third.
        #expect(brightness(turned, x: 100, y: 20) < 30)
        #expect(brightness(turned, x: 100, y: 280) > 225)
    }
}
