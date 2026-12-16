import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import IdFit

/// Levelling by text is a projection profile: these pages are lines of
/// "words" drawn at a known lean, and the answer has to be the turn that
/// undoes it — in `Page.tilt`'s clockwise degrees, so the sign is checked as
/// carefully as the size.
@Suite struct TextLevelerTests {
    /// A page of text lines, turned clockwise by `lean` degrees about its
    /// centre, drawn y-down so that clockwise is what it looks like on screen.
    static func page(
        lean: Double,
        size: CGSize = CGSize(width: 1000, height: 1400),
        ink: CGFloat = 0,
        paper: CGFloat = 1,
        sideways: Bool = false
    ) -> CGImage {
        let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        )!
        context.setFillColor(gray: paper, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.rotate(by: lean * .pi / 180)
        if sideways { context.rotate(by: .pi / 2) }
        context.setFillColor(gray: ink, alpha: 1)
        var generator = SystemRandomNumberGenerator()
        let span = sideways ? size.height : size.width
        let depth = sideways ? size.width : size.height
        var y = -depth * 0.35
        while y < depth * 0.35 {
            var x = -span * 0.35
            while x < span * 0.35 {
                let word = CGFloat.random(in: 20...70, using: &generator)
                context.fill(CGRect(x: x, y: y, width: word, height: 12))
                x += word + 14
            }
            y += 34
        }
        return context.makeImage()!
    }

    @Test(arguments: [3.0, -5.0, 0.8, 11.0])
    func aLeaningPageIsTurnedBackByItsLean(lean: Double) throws {
        let tilt = try #require(TextLeveler.levelingTilt(in: Self.page(lean: lean)))
        #expect(abs(tilt + lean) < 0.15)
    }

    @Test func levelTextIsLeftAlone() throws {
        let tilt = try #require(TextLeveler.levelingTilt(in: Self.page(lean: 0)))
        #expect(abs(tilt) < 0.15)
    }

    @Test func lightWritingOnADarkPageReadsTheSame() throws {
        let tilt = try #require(TextLeveler.levelingTilt(in: Self.page(lean: 4, ink: 0.95, paper: 0.1)))
        #expect(abs(tilt + 4) < 0.15)
    }

    /// A page put in on its side has its lines running down the scan; the
    /// quarter turn is somebody else's job, the lean is this one's.
    @Test func linesRunningDownTheScanAreLevelledToo() throws {
        let tilt = try #require(TextLeveler.levelingTilt(in: Self.page(lean: 2, sideways: true)))
        #expect(abs(tilt + 2) < 0.15)
    }

    @Test func aBlankPageHasNothingToGoBy() {
        let context = CGContext(
            data: nil, width: 600, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        )!
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
        #expect(TextLeveler.levelingTilt(in: context.makeImage()!) == nil)
    }

    @MainActor
    @Test func theStoreTurnsThePageBySteps() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("id-fit-level-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let destination = CGImageDestinationCreateWithURL(
            folder.appendingPathComponent("letter.png") as CFURL, UTType.png.identifier as CFString, 1, nil
        )!
        CGImageDestinationAddImage(destination, Self.page(lean: 3), nil)
        #expect(CGImageDestinationFinalize(destination))

        let store = DocumentStore()
        await store.openFolder(folder)
        await store.levelByText(forPageIDs: [store.state.pages[0].id])

        #expect(store.lastError == nil)
        // The slider's own 0.2° step.
        #expect(abs(store.state.pages[0].tilt + 3) < 0.25)
        // A turned page is a framed page.
        #expect(store.state.pages[0].crop != nil)
    }

    @MainActor
    @Test func everySelectedPageIsLevelledAtOnce() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("id-fit-level-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, lean) in [("a.png", 3.0), ("b.png", -2.0)] {
            let destination = CGImageDestinationCreateWithURL(
                folder.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil
            )!
            CGImageDestinationAddImage(destination, Self.page(lean: lean), nil)
            #expect(CGImageDestinationFinalize(destination))
        }

        let store = DocumentStore()
        await store.openFolder(folder)
        await store.levelByText(forPageIDs: store.state.pages.map(\.id))

        #expect(store.lastError == nil)
        let tilts = Dictionary(uniqueKeysWithValues: store.state.pages.map { ($0.source.file, $0.tilt) })
        #expect(abs(tilts["a.png"]! + 3) < 0.25)
        #expect(abs(tilts["b.png"]! - 2) < 0.25)
    }
}
