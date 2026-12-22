import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import IdFit

/// ⌘⌫ marks; the apply deletes. What the apply takes — a scan to the Trash, a
/// page out of its PDF, or only a page out of the document — depends on what
/// else stands on the file, and that is worth being exact about.
///
/// Files that really go to the Trash carry a name unique to the run and are
/// taken back out of it afterwards.
@MainActor
@Suite struct DeletionTests {
    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("id-fit-delete-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func scanName(_ label: String, ext: String = "png") -> String {
        "id-fit-delete-test-\(label)-\(UUID().uuidString.prefix(8)).\(ext)"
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

    private func widths(ofPDF url: URL) throws -> [Int] {
        let document = try #require(PDFDocument(url: url))
        return (0..<document.pageCount).map { Int(document.page(at: $0)!.bounds(for: .cropBox).width) }
    }

    private func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { !$0.hasPrefix(".") }.sorted()
    }

    private func inTrash(_ name: String) throws -> Bool {
        let trash = try FileManager.default.url(
            for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: false
        )
        return FileManager.default.fileExists(atPath: trash.appendingPathComponent(name).path)
    }

    private func emptyFromTrash(_ names: [String]) {
        guard
            let trash = try? FileManager.default.url(
                for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: false
            )
        else { return }
        for name in names { try? FileManager.default.removeItem(at: trash.appendingPathComponent(name)) }
    }

    // MARK: - Marking

    @Test func markingTouchesNothingAndCanBeTakenBack() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        writePNG("a.png", in: folder)
        writePNG("b.png", in: folder)

        let store = DocumentStore()
        await store.openFolder(folder)
        let id = store.state.pages[0].id
        #expect(store.deletionTitle(for: [id]) == "Delete Page")

        #expect(store.toggleDeletion(pageIDs: [id]))
        #expect(store.state.pages[0].isDeleted)
        #expect(store.hasEditsToApply)
        #expect(store.deletionTitle(for: [id]) == "Restore Page")
        #expect(try names(in: folder) == ["a.png", "b.png"])

        #expect(!store.toggleDeletion(pageIDs: [id]))
        #expect(!store.state.pages[0].isDeleted)
        #expect(!store.hasEditsToApply)
    }

    /// A mixed selection is marked as a whole rather than flipped page by page.
    @Test func aMixedSelectionIsMarkedNotFlipped() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        writePNG("a.png", in: folder)
        writePNG("b.png", in: folder)

        let store = DocumentStore()
        await store.openFolder(folder)
        let ids = store.state.pages.map(\.id)
        store.toggleDeletion(pageIDs: [ids[0]])
        #expect(store.deletionTitle(for: ids) == "Delete 2 Pages")
        #expect(store.toggleDeletion(pageIDs: ids))
        #expect(store.state.pages.allSatisfy { $0.isDeleted })
    }

    @Test func theMarkSurvivesSavingAndReopening() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        writePNG("a.png", in: folder)

        let store = DocumentStore()
        await store.openFolder(folder)
        store.toggleDeletion(pageIDs: [store.state.pages[0].id])
        store.saveDocument()

        let reopened = DocumentStore()
        await reopened.openFolder(folder)
        #expect(reopened.state.pages.map(\.isDeleted) == [true])
    }

    @Test func aMarkedPageIsLeftOutOfTheExport() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        writePNG("a.png", in: folder)
        writePNG("b.png", in: folder)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("id-fit-delete-\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: output) }

        let store = DocumentStore()
        await store.openFolder(folder)
        store.toggleDeletion(pageIDs: [store.state.pages[0].id])
        await store.exportPDF(to: output, paper: .fitContent)

        #expect(store.lastError == nil)
        #expect(try #require(PDFDocument(url: output)).pageCount == 1)
    }

    // MARK: - Applying

    @Test func aPageAloneOnItsScanSendsTheScanToTheTrash() async throws {
        let gone = scanName("alone")
        let folder = try makeFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            emptyFromTrash([gone])
        }
        writePNG("kept.png", in: folder)
        writePNG(gone, in: folder)

        let store = DocumentStore()
        await store.openFolder(folder)
        let page = try #require(store.state.pages.first { $0.source.file == gone })
        store.toggleDeletion(pageIDs: [page.id])
        await store.applyToOriginals(makeBackup: true)

        #expect(store.lastError == nil)
        #expect(try names(in: folder) == ["kept.png"])
        #expect(try inTrash(gone))
        #expect(store.state.pages.map(\.source.file) == ["kept.png"])
        #expect(store.lastApplyResult?.trashedFiles == [gone])
    }

    /// The case that used to take both: deleting one of two pages on a scan
    /// now only takes that page, and the scan stays for the other.
    @Test func deletingADuplicateLeavesTheScanForTheOther() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        writePNG("cover.png", in: folder)

        let store = DocumentStore()
        await store.openFolder(folder)
        let original = store.state.pages[0].id
        let copy = try #require(store.duplicatePages(ids: [original]).first)
        let before = try Data(contentsOf: folder.appendingPathComponent("cover.png"))

        store.toggleDeletion(pageIDs: [copy])
        await store.applyToOriginals(makeBackup: false)

        #expect(store.lastError == nil)
        #expect(store.state.pages.map(\.id) == [original])
        #expect(try Data(contentsOf: folder.appendingPathComponent("cover.png")) == before)
    }

    /// Deleting the original and keeping the framed duplicate: the duplicate
    /// is the scan's only page now, so its crop goes into the scan itself.
    @Test func deletingTheOriginalHandsTheScanToTheDuplicate() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        writePNG("cover.png", in: folder)

        let store = DocumentStore()
        await store.openFolder(folder)
        let original = store.state.pages[0].id
        let copy = try #require(store.duplicatePages(ids: [original]).first)
        store.setCrop(CropRect(x: 0, y: 0, width: 1, height: 0.5), forPageID: copy)

        store.toggleDeletion(pageIDs: [original])
        await store.applyToOriginals(makeBackup: false)

        #expect(store.lastError == nil)
        #expect(store.state.pages.map(\.id) == [copy])
        #expect(store.state.pages[0].source.file == "cover.png")
        #expect(store.state.pages[0].crop == nil)
        #expect(try names(in: folder) == ["cover.png"])
        #expect(store.sourceSizes[store.state.pages[0].source] == CGSize(width: 400, height: 300))
    }

    @Test func aPDFPageIsCutOutAndTheRestFollowTheirPages() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        writePDF("doc.pdf", pages: 3, in: folder)

        let store = DocumentStore()
        await store.openFolder(folder)
        #expect(store.state.pages.map(\.source.pdfPage) == [0, 1, 2])
        let ids = store.state.pages.map(\.id)

        store.toggleDeletion(pageIDs: [ids[1]])
        await store.applyToOriginals(makeBackup: true)

        #expect(store.lastError == nil)
        #expect(try widths(ofPDF: folder.appendingPathComponent("doc.pdf")) == [300, 320])
        // The third page is the PDF's second now, and the document says so.
        #expect(store.state.pages.map(\.id) == [ids[0], ids[2]])
        #expect(store.state.pages.map(\.source.pdfPage) == [0, 1])
        #expect(store.lastApplyResult?.cutPages == 1)
        // The untouched PDF is kept, as it is for any other rewrite.
        let backup = folder.appendingPathComponent("\(OriginalsWriter.backupFolderName)/doc.pdf")
        #expect(try widths(ofPDF: backup) == [300, 310, 320])
    }

    /// Edits and a cut in the same PDF: the edit lands on the page it was
    /// made on, not on whichever page slid into its place.
    @Test func anEditAndACutInOnePDFBothLandWhereTheyShould() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        writePDF("doc.pdf", pages: 3, in: folder)

        let store = DocumentStore()
        await store.openFolder(folder)
        let ids = store.state.pages.map(\.id)
        store.toggleDeletion(pageIDs: [ids[0]])
        store.setCrop(CropRect(x: 0, y: 0, width: 0.5, height: 1), forPageID: ids[2])
        await store.applyToOriginals(makeBackup: false)

        #expect(store.lastError == nil)
        // 310 untouched; 320 narrowed to half.
        #expect(try widths(ofPDF: folder.appendingPathComponent("doc.pdf")) == [310, 160])
        #expect(store.state.pages.map(\.source.pdfPage) == [0, 1])
    }

    @Test func aPDFLeftWithNoPagesGoesToTheTrash() async throws {
        let gone = scanName("all-pages", ext: "pdf")
        let folder = try makeFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            emptyFromTrash([gone])
        }
        writePDF(gone, pages: 2, in: folder)
        writePNG("kept.png", in: folder)

        let store = DocumentStore()
        await store.openFolder(folder)
        let pdfPages = store.state.pages.filter { $0.source.file == gone }.map(\.id)
        store.toggleDeletion(pageIDs: pdfPages)
        await store.applyToOriginals(makeBackup: true)

        #expect(store.lastError == nil)
        #expect(try names(in: folder) == ["kept.png"])
        #expect(try inTrash(gone))
        #expect(store.state.pages.map(\.source.file) == ["kept.png"])
    }

    /// Applying a selection deletes only what was selected; a mark elsewhere
    /// waits for its own apply.
    @Test func applyingASelectionLeavesOtherMarksWaiting() async throws {
        let gone = scanName("selected")
        let folder = try makeFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            emptyFromTrash([gone])
        }
        writePNG(gone, in: folder)
        writePNG("waiting.png", in: folder)

        let store = DocumentStore()
        await store.openFolder(folder)
        let ids = store.state.pages.map(\.id)
        store.toggleDeletion(pageIDs: ids)
        let selected = try #require(store.state.pages.first { $0.source.file == gone }).id
        await store.applyToOriginals(pageIDs: [selected], makeBackup: false)

        #expect(try names(in: folder) == ["waiting.png"])
        #expect(store.state.pages.map(\.source.file) == ["waiting.png"])
        #expect(store.state.pages[0].isDeleted)
    }

    /// The file went missing while the folder was open — whoever asked for it
    /// to be deleted has got what they asked for.
    @Test func aPageWhoseFileIsAlreadyGoneJustGoes() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        writePNG("vanished.png", in: folder)

        let store = DocumentStore()
        await store.openFolder(folder)
        store.toggleDeletion(pageIDs: [store.state.pages[0].id])
        try FileManager.default.removeItem(at: folder.appendingPathComponent("vanished.png"))
        await store.applyToOriginals(makeBackup: false)

        #expect(store.state.pages.isEmpty)
        #expect(store.lastError == nil)
    }
}
