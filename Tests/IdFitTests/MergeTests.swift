import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import IdFit

/// ⌘P combines pages into one PDF on the next apply; the pages then leave
/// their own files the way deleted pages do.
@MainActor
@Suite struct MergeTests {
    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("id-fit-merge-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func unique(_ label: String, ext: String = "png") -> String {
        "id-fit-merge-test-\(label)-\(UUID().uuidString.prefix(8)).\(ext)"
    }

    private func writePNG(_ name: String, in folder: URL, width: Int = 400, height: Int = 600) {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let destination = CGImageDestinationCreateWithURL(
            folder.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil
        )!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
    }

    /// Pages told apart by their width: page i is 300 + 10·i points wide.
    private func writePDF(_ name: String, pages: Int, in folder: URL) {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 300, height: 400)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        for index in 0..<pages {
            var page = CGRect(x: 0, y: 0, width: 300 + 10 * index, height: 400)
            context.beginPage(mediaBox: &page)
            context.setFillColor(gray: 0.5, alpha: 1)
            context.fill(page)
            context.endPage()
        }
        context.closePDF()
        data.write(to: folder.appendingPathComponent(name), atomically: true)
    }

    private func sizes(ofPDF url: URL) throws -> [CGSize] {
        let document = try #require(PDFDocument(url: url))
        return (0..<document.pageCount).map { document.page(at: $0)!.bounds(for: .cropBox).size }
    }

    private func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { !$0.hasPrefix(".") }.sorted()
    }

    private func emptyFromTrash(_ names: [String]) {
        guard
            let trash = try? FileManager.default.url(
                for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: false
            )
        else { return }
        for name in names { try? FileManager.default.removeItem(at: trash.appendingPathComponent(name)) }
    }

    @Test func combiningIsAMarkUntilApplied() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        writePNG("a.png", in: folder)
        writePNG("b.png", in: folder)

        let store = DocumentStore()
        await store.openFolder(folder)
        let ids = store.state.pages.map(\.id)
        #expect(store.mergeTitle(for: ids) == "Combine 2 Pages into PDF")

        #expect(store.toggleMerge(pageIDs: ids))
        #expect(store.state.pages[0].mergeGroup != nil)
        #expect(store.state.pages[0].mergeGroup == store.state.pages[1].mergeGroup)
        #expect(store.state.mergeNumbers[try #require(store.state.pages[0].mergeGroup)] == 1)
        #expect(store.hasEditsToApply)
        #expect(try names(in: folder) == ["a.png", "b.png"])

        #expect(store.mergeTitle(for: ids) == "Don’t Combine 2 Pages")
        #expect(!store.toggleMerge(pageIDs: ids))
        #expect(store.state.pages.allSatisfy { $0.mergeGroup == nil })
        #expect(!store.hasEditsToApply)
    }

    @Test func imagesBecomeOnePDFInTheirPlaceAndGoToTheTrash() async throws {
        let first = unique("first")
        let second = unique("second")
        let folder = try makeFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            emptyFromTrash([first, second])
        }
        writePNG("0-before.png", in: folder)
        writePNG(first, in: folder)
        writePNG(second, in: folder, width: 600, height: 400)
        writePNG("z-after.png", in: folder)

        let store = DocumentStore()
        await store.openFolder(folder)
        let files = store.state.pages.map(\.source.file)
        #expect(files == ["0-before.png", first, second, "z-after.png"])
        let merged = [store.state.pages[1].id, store.state.pages[2].id]
        // Framing is baked in: the first page goes in as its top half.
        store.setCrop(CropRect(x: 0, y: 0, width: 1, height: 0.5), forPageID: merged[0])
        store.toggleMerge(pageIDs: merged)
        await store.applyToOriginals(makeBackup: true)

        let pdf = (first as NSString).deletingPathExtension + ".pdf"
        #expect(store.lastError == nil)
        #expect(try names(in: folder) == ["0-before.png", pdf, "z-after.png"].sorted())
        #expect(store.lastApplyResult?.merged.map(\.file) == [pdf])
        // In the place of the first page it was made of.
        #expect(
            store.state.pages.map(\.source) == [
                SourceRef(file: "0-before.png"),
                SourceRef(file: pdf, pdfPage: 0),
                SourceRef(file: pdf, pdfPage: 1),
                SourceRef(file: "z-after.png"),
            ])
        let pages = try sizes(ofPDF: folder.appendingPathComponent(pdf))
        #expect(pages.count == 2)
        // 400×300 against 600×400: the crop and each page's own shape.
        #expect(abs(pages[0].width / pages[0].height - 4.0 / 3.0) < 0.01)
        #expect(abs(pages[1].width / pages[1].height - 1.5) < 0.01)
    }

    /// Pages of a PDF are cut out of it into the new one, which is named
    /// beside it since its own name is taken.
    @Test func pdfPagesAreCutOutIntoTheNewPDF() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        writePDF("doc.pdf", pages: 3, in: folder)

        let store = DocumentStore()
        await store.openFolder(folder)
        let ids = store.state.pages.map(\.id)
        store.toggleMerge(pageIDs: [ids[0], ids[2]])
        await store.applyToOriginals(makeBackup: true)

        #expect(store.lastError == nil)
        #expect(try names(in: folder) == ["doc-2.pdf", "doc.pdf"])
        #expect(try sizes(ofPDF: folder.appendingPathComponent("doc-2.pdf")).map { Int($0.width) } == [300, 320])
        #expect(try sizes(ofPDF: folder.appendingPathComponent("doc.pdf")).map { Int($0.width) } == [310])
        #expect(
            store.state.pages.map(\.source) == [
                SourceRef(file: "doc-2.pdf", pdfPage: 0),
                SourceRef(file: "doc-2.pdf", pdfPage: 1),
                SourceRef(file: "doc.pdf", pdfPage: 0),
            ])
        #expect(store.state.pages[2].id == ids[1])
    }

    /// A scan that a page outside the combination still stands on stays.
    @Test func aScanSharedWithAPageLeftOutStays() async throws {
        let other = unique("other")
        let folder = try makeFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            emptyFromTrash([other])
        }
        writePNG("cover.png", in: folder)
        writePNG(other, in: folder)

        let store = DocumentStore()
        await store.openFolder(folder)
        let cover = try #require(store.state.pages.first { $0.source.file == "cover.png" }).id
        let copy = try #require(store.duplicatePages(ids: [cover]).first)
        let second = try #require(store.state.pages.first { $0.source.file == other }).id
        store.toggleMerge(pageIDs: [cover, second])
        await store.applyToOriginals(makeBackup: false)

        #expect(store.lastError == nil)
        #expect(try names(in: folder) == ["cover.pdf", "cover.png"])
        #expect(store.state.pages.contains { $0.id == copy && $0.source.file == "cover.png" })
    }

    @Test func aDeletedPageIsLeftOutOfItsCombination() async throws {
        let gone = unique("gone")
        let kept = unique("kept")
        let folder = try makeFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            emptyFromTrash([gone, kept])
        }
        writePNG(kept, in: folder)
        writePNG(gone, in: folder)

        let store = DocumentStore()
        await store.openFolder(folder)
        store.toggleMerge(pageIDs: store.state.pages.map(\.id))
        let deleted = try #require(store.state.pages.first { $0.source.file == gone }).id
        store.toggleDeletion(pageIDs: [deleted])
        await store.applyToOriginals(makeBackup: false)

        let pdf = (kept as NSString).deletingPathExtension + ".pdf"
        #expect(try names(in: folder) == [pdf])
        #expect(try sizes(ofPDF: folder.appendingPathComponent(pdf)).count == 1)
    }

    /// Half a combination now and half later would be two PDFs, so a group is
    /// only made when all of it is being applied.
    @Test func aCombinationOnlyPartlySelectedWaits() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        writePNG("a.png", in: folder)
        writePNG("b.png", in: folder)

        let store = DocumentStore()
        await store.openFolder(folder)
        let ids = store.state.pages.map(\.id)
        store.toggleMerge(pageIDs: ids)
        #expect(ApplyPlan(store.state.pages, applying: [ids[0]]).isEmpty)
        await store.applyToOriginals(pageIDs: [ids[0]], makeBackup: false)

        #expect(try names(in: folder) == ["a.png", "b.png"])
        #expect(store.state.pages.allSatisfy { $0.mergeGroup != nil })
    }

    @Test func theCombinationSurvivesSavingAndReopening() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        writePNG("a.png", in: folder)
        writePNG("b.png", in: folder)

        let store = DocumentStore()
        await store.openFolder(folder)
        store.toggleMerge(pageIDs: store.state.pages.map(\.id))
        store.saveDocument()

        let reopened = DocumentStore()
        await reopened.openFolder(folder)
        #expect(reopened.state.pages.map(\.mergeGroup) == store.state.pages.map(\.mergeGroup))
    }
}
