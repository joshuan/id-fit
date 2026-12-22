import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers

@testable import IdFit

/// A temporary folder of scans, gone again when the test lets go of it.
///
/// Every suite used to carry its own way of making one. New tests start here.
final class ScanFolder: Sendable {
    let url: URL

    init(_ label: String = "folder") throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("id-fit-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    /// The names in the folder, hidden ones included.
    var names: [String] {
        get throws { try FileManager.default.contentsOfDirectory(atPath: url.path).sorted() }
    }

    func file(_ name: String) -> URL { url.appendingPathComponent(name) }

    func contents(of name: String) throws -> Data { try Data(contentsOf: file(name)) }

    /// A plain image of one colour.
    func addImage(_ name: String, width: Int = 400, height: Int = 600, gray: CGFloat = 0.5) throws {
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ))
        context.setFillColor(CGColor(red: gray, green: gray, blue: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let type = try #require(ImageWriter.contentType(forExtension: (name as NSString).pathExtension))
        try ImageWriter.write(image, to: file(name), type: type, inheritingMetadataFrom: nil)
    }

    /// A PDF whose pages differ in width — 200, 210, 220 … — so that each one
    /// can be told from the next.
    func addPDF(_ name: String, pages: Int) throws {
        let context = try #require(CGContext(file(name) as CFURL, mediaBox: nil, nil))
        for index in 0..<pages {
            var box = CGRect(x: 0, y: 0, width: 200 + 10 * index, height: 300)
            context.beginPage(mediaBox: &box)
            context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1))
            context.fill(box)
            context.endPage()
        }
        context.closePDF()
    }

    func pageCount(ofPDF name: String) -> Int? { PDFDocument(url: file(name))?.pageCount }

    @MainActor
    func open() async -> DocumentStore {
        let store = DocumentStore()
        await store.openFolder(url)
        return store
    }
}
