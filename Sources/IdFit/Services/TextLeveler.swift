import CoreGraphics
import Foundation

/// Finds the angle a page of text lies at, so it can be turned level by the
/// lines it is written in rather than by its paper edges.
///
/// This is the classic deskew of document scanners — a projection profile.
/// Ink is counted row by row; when the rows run along the lines of text, each
/// line lands in a few rows and the gaps between lines in empty ones, and that
/// is when the counts are most uneven. So the image is turned through a range
/// of candidate angles and the one whose profile has the largest sum of
/// squares wins. Columns are counted as well, which is what lets a page lying
/// on its side level just the same: there the lines of text run down the scan.
///
/// It reads ink rather than shapes, so it needs no model and no language, and a
/// dark page with light writing is read the other way round.
enum TextLeveler {
    /// Rendered no larger than this: a tenth of a degree across it is still a
    /// pixel and a half, which is all the profile needs to tell angles apart.
    static let analysisSize: CGFloat = 1400

    /// Scans lie a few degrees off at most; anything further is a page put in
    /// sideways, which is what the quarter turns are for.
    static let searchRange: Double = 15

    /// How much more structured the best angle has to be than the average one
    /// before it is believed. A page without lines — a photograph, a blank
    /// sheet — scores about the same at every angle.
    static let minimumContrast: Double = 1.08

    /// Blocking; call from a background task.
    ///
    /// - Parameter region: the part of the scan to read, normalized and
    ///   measured from the top-left — the page's framing, so that a dark
    ///   scanner lid around the paper does not vote for its own edges.
    /// - Returns: the tilt that levels the text, in the clockwise degrees
    ///   `Page.tilt` uses, or nil when there is no text to go by.
    static func levelingTilt(for ref: SourceRef, in folder: URL, region: CropRect?) -> Double? {
        guard
            let image = ThumbnailProvider.shared.renderedImage(
                for: ref, in: folder, maxPixel: analysisSize
            )
        else { return nil }
        return levelingTilt(in: image, region: region)
    }

    static func levelingTilt(in image: CGImage, region: CropRect? = nil) -> Double? {
        guard let ink = inkPoints(in: image, region: region), ink.count >= 200 else { return nil }

        var scores: [(angle: Double, score: Double)] = []
        var angle = -searchRange
        while angle <= searchRange + 1e-9 {
            scores.append((angle, score(ink, at: angle)))
            angle += 0.25
        }
        guard let coarse = scores.max(by: { $0.score < $1.score }) else { return nil }
        let average = scores.map(\.score).reduce(0, +) / Double(scores.count)
        guard average > 0, coarse.score / average >= minimumContrast else { return nil }

        var best = coarse
        var fine = coarse.angle - 0.25
        while fine <= coarse.angle + 0.25 + 1e-9 {
            let value = score(ink, at: fine)
            if value > best.score { best = (fine, value) }
            fine += 0.025
        }
        // The text leans by `best.angle` clockwise; turning the page back by
        // the same amount levels it.
        let tilt = -best.angle
        return abs(tilt) < 0.05 ? 0 : tilt
    }

    // MARK: - Profile

    /// Ink pixels relative to the centre of the analysed region, in pixels with
    /// y running down.
    private static func inkPoints(in image: CGImage, region: CropRect?) -> [SIMD2<Float>]? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        var gray = [UInt8](repeating: 255, count: width * height)
        let drawn = gray.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: width,
                    space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue
                )
            else { return false }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        // Without a framing the outermost few percent are left out: a scanner
        // lid or a table edge there is a long straight line of its own.
        let area = region ?? CropRect(x: 0.04, y: 0.04, width: 0.92, height: 0.92)
        let minX = max(0, Int((area.x * Double(width)).rounded()))
        let maxX = min(width, Int(((area.x + area.width) * Double(width)).rounded()))
        let minY = max(0, Int((area.y * Double(height)).rounded()))
        let maxY = min(height, Int(((area.y + area.height) * Double(height)).rounded()))
        guard maxX - minX > 16, maxY - minY > 16 else { return nil }

        var histogram = [Int](repeating: 0, count: 256)
        for y in minY..<maxY {
            let row = y * width
            for x in minX..<maxX { histogram[Int(gray[row + x])] += 1 }
        }
        let threshold = otsuThreshold(histogram)
        let total = (maxX - minX) * (maxY - minY)
        let dark = histogram[0...threshold].reduce(0, +)
        // Writing is the minority of a page. When the dark side is the larger,
        // the page is dark and the writing is the light side.
        let inkIsDark = dark * 2 <= total

        let centreX = Float(minX + maxX) / 2
        let centreY = Float(minY + maxY) / 2
        // Enough points for the profile and no more: every candidate angle
        // walks all of them.
        let inkCount = inkIsDark ? dark : total - dark
        let stride = max(1, Int(Double(inkCount / 150_000).squareRoot().rounded(.up)))

        var points: [SIMD2<Float>] = []
        points.reserveCapacity(min(inkCount, 160_000))
        var y = minY
        while y < maxY {
            let row = y * width
            var x = minX
            while x < maxX {
                let value = Int(gray[row + x])
                if (value <= threshold) == inkIsDark {
                    points.append(SIMD2(Float(x) - centreX, Float(y) - centreY))
                }
                x += stride
            }
            y += stride
        }
        return points
    }

    /// Sum of squares of the row and column counts once the ink is turned back
    /// by `degrees`.
    private static func score(_ points: [SIMD2<Float>], at degrees: Double) -> Double {
        let radians = Float(degrees * .pi / 180)
        let cosine = cos(radians)
        let sine = sin(radians)
        let extent = 4096
        var rows = [Int32](repeating: 0, count: extent)
        var columns = [Int32](repeating: 0, count: extent)
        let offset = Float(extent / 2)
        for point in points {
            // Rotating by −degrees: a line that leans clockwise by `degrees`
            // comes out level.
            let row = Int(point.y * cosine - point.x * sine + offset)
            let column = Int(point.x * cosine + point.y * sine + offset)
            if row >= 0, row < extent { rows[row] += 1 }
            if column >= 0, column < extent { columns[column] += 1 }
        }
        var total = 0.0
        for count in rows where count > 0 { total += Double(count) * Double(count) }
        for count in columns where count > 0 { total += Double(count) * Double(count) }
        return total
    }

    private static func otsuThreshold(_ histogram: [Int]) -> Int {
        let total = histogram.reduce(0, +)
        guard total > 0 else { return 127 }
        var sum = 0.0
        for (value, count) in histogram.enumerated() { sum += Double(value * count) }
        var backgroundSum = 0.0
        var backgroundWeight = 0
        var best = (threshold: 127, variance: -1.0)
        for value in 0..<256 {
            backgroundWeight += histogram[value]
            guard backgroundWeight > 0 else { continue }
            let foregroundWeight = total - backgroundWeight
            guard foregroundWeight > 0 else { break }
            backgroundSum += Double(value * histogram[value])
            let backgroundMean = backgroundSum / Double(backgroundWeight)
            let foregroundMean = (sum - backgroundSum) / Double(foregroundWeight)
            let difference = backgroundMean - foregroundMean
            let variance = Double(backgroundWeight) * Double(foregroundWeight) * difference * difference
            if variance > best.variance { best = (value, variance) }
        }
        return best.threshold
    }
}
