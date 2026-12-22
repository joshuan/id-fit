import CoreGraphics
import Foundation
import Testing

@testable import IdFit

/// The promise the app stands on: a scan changes only when an apply was asked
/// for, and nothing the user marked, framed or owns goes missing on the way.
@MainActor
@Suite struct OriginalsSafetyTests {
    private let half = CropRect(x: 0, y: 0, width: 0.5, height: 0.5)

    /// A folder named after the PDF inside it is offered that very name to
    /// export under, and the panel only asks whether to replace "a file".
    @Test func anExportNeverReplacesAScanOfTheDocument() async throws {
        let folder = try ScanFolder()
        try folder.addPDF("passport.pdf", pages: 3)
        let original = try folder.contents(of: "passport.pdf")
        let store = await folder.open()

        await store.exportPDF(to: folder.file("passport.pdf"), paper: .fitContent)

        #expect(try folder.contents(of: "passport.pdf") == original)
        #expect(store.lastError != nil)
        #expect(store.lastExport == nil)
    }

    /// The same file under another spelling: the disk does not tell the two
    /// apart, so neither may the check.
    @Test func aDifferentSpellingOfAScanIsStillThatScan() async throws {
        let folder = try ScanFolder()
        try folder.addPDF("Passport.pdf", pages: 2)
        let original = try folder.contents(of: "Passport.pdf")
        let store = await folder.open()

        await store.exportPDF(to: folder.file("passport.PDF"), paper: .fitContent)

        #expect(try folder.contents(of: "Passport.pdf") == original)
        #expect(store.lastError != nil)
    }

    /// An export that cannot be made leaves the file it was to replace alone.
    @Test func aFailedExportKeepsTheFileItWasToReplace() async throws {
        let folder = try ScanFolder()
        let elsewhere = try ScanFolder("elsewhere")
        try folder.addImage("a.png")
        try Data("not mine to lose".utf8).write(to: elsewhere.file("out.pdf"))
        let store = await folder.open()
        try FileManager.default.removeItem(at: folder.file("a.png"))

        await store.exportPDF(to: elsewhere.file("out.pdf"), paper: .fitContent)

        #expect(store.lastError != nil)
        #expect(try elsewhere.contents(of: "out.pdf") == Data("not mine to lose".utf8))
        #expect(try elsewhere.names == ["out.pdf"])
    }

    /// `scan-2.png` is taken when the folder holds `SCAN-2.PNG`: most Macs
    /// keep the two as one file, and the copy would be written over it.
    @Test func aCopyNeverLandsOnAFileSpelledInOtherCase() async throws {
        let folder = try ScanFolder()
        try folder.addImage("scan.png")
        try folder.addImage("SCAN-2.PNG", gray: 0.9)
        let bystander = try folder.contents(of: "SCAN-2.PNG")
        let store = await folder.open()
        let id = try #require(store.state.pages.first { $0.source.file == "scan.png" }?.id)
        let copy = try #require(store.duplicatePages(ids: [id]).first)
        store.setCrop(half, forPageID: id)
        store.setCrop(CropRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5), forPageID: copy)

        await store.applyToOriginals(makeBackup: false)

        #expect(try folder.contents(of: "SCAN-2.PNG") == bystander)
        #expect(try folder.names == ["SCAN-2.PNG", "scan-3.png", "scan.png"].sorted())
    }

    /// A PDF that came back from the cloud with fewer pages: the page that is
    /// not there cannot be cropped, and must keep the crop it was given.
    @Test func aPageThePDFNoLongerHasKeepsItsCrop() async throws {
        let folder = try ScanFolder()
        try folder.addPDF("scan.pdf", pages: 3)
        let store = await folder.open()
        let ids = store.state.pages.map(\.id)
        store.setCrop(half, forPageID: ids[0])
        store.setCrop(half, forPageID: ids[2])
        try folder.addPDF("scan.pdf", pages: 2)

        await store.applyToOriginals(makeBackup: false)

        #expect(store.state.pages[0].crop == nil)
        #expect(store.state.pages[2].crop == half)
        #expect(store.lastError != nil)
    }

    /// Menu shortcuts reach the document however disabled the window looks. An
    /// edit landing while the files are being rewritten belongs to scans that
    /// are about to stop existing.
    @Test func nothingIsEditedWhileTheFilesAreBeingRewritten() async throws {
        let folder = try ScanFolder()
        for index in 0..<6 { try folder.addImage("scan-\(index).png", width: 1200, height: 1600) }
        let store = await folder.open()
        let ids = store.state.pages.map(\.id)
        for id in ids { store.setCrop(half, forPageID: id) }

        var wasApplying = false
        once({ store.isApplying }) {
            wasApplying = store.isApplying
            store.duplicatePages(ids: [ids[0]])
            store.rotatePage(id: ids[1], by: 90)
        }
        await store.applyToOriginals(makeBackup: false)

        #expect(wasApplying)
        // A copy made meanwhile would carry its crop onto the cropped file.
        #expect(store.state.pages.count == ids.count)
        #expect(!store.hasEditsToApply)
    }

    /// A PDF made by combining may take a name an export once had. It is pages
    /// now, and must not be passed over as an export on the next open.
    @Test func aCombinedPDFUnderAnOldExportsNameIsStillPages() async throws {
        let folder = try ScanFolder()
        try folder.addImage("a.png")
        try folder.addImage("b.png")
        let store = await folder.open()
        await store.exportPDF(to: folder.file("a.pdf"), paper: .fitContent)
        try FileManager.default.removeItem(at: folder.file("a.pdf"))
        store.toggleMerge(pageIDs: store.state.pages.map(\.id))
        await store.applyToOriginals(makeBackup: false)
        try #require(store.lastApplyResult?.merged.map(\.file) == ["a.pdf"])
        store.saveDocument()

        let reopened = await folder.open()
        #expect(reopened.missingSources.isEmpty)
        #expect(reopened.state.pages.count == 2)
    }

    /// Separate files go into a folder that may hold others under the same
    /// names. Nobody has agreed to lose those until they were asked.
    @Test func separateFilesReplaceNothingWithoutBeingTold() async throws {
        let folder = try ScanFolder()
        let elsewhere = try ScanFolder("elsewhere")
        try folder.addImage("a.png")
        try folder.addImage("b.png")
        try Data("not mine to lose".utf8).write(to: elsewhere.file("002.png"))
        let store = await folder.open()
        store.exportOptions.format = .originalFormat

        #expect(store.filesInTheWay(ofExportTo: elsewhere.url) == ["002.png"])
        await store.exportFiles(to: elsewhere.url)

        #expect(store.lastError != nil)
        #expect(try elsewhere.names == ["002.png"])
        #expect(try elsewhere.contents(of: "002.png") == Data("not mine to lose".utf8))

        await store.exportFiles(to: elsewhere.url, replacing: true)

        #expect(store.lastError == nil)
        #expect(try elsewhere.names == ["001.png", "002.png"])
        #expect(try elsewhere.contents(of: "002.png") != Data("not mine to lose".utf8))
    }

    /// Nothing is asked about a file that would stay as it is: one that belongs
    /// to a page being skipped, or one in a folder the export refuses anyway.
    @Test func onlyFilesReallyReplacedAreAskedAbout() async throws {
        let folder = try ScanFolder()
        let elsewhere = try ScanFolder("elsewhere")
        try folder.addImage("a.png")
        try folder.addImage("b.png")
        try elsewhere.addImage("b.png")
        let store = await folder.open()
        store.exportOptions.format = .originalFormat
        store.exportOptions.naming = .original
        try FileManager.default.removeItem(at: folder.file("b.png"))

        #expect(store.filesInTheWay(ofExportTo: elsewhere.url).isEmpty)
        #expect(store.filesInTheWay(ofExportTo: folder.url).isEmpty)
    }

    // MARK: - Backups

    private func backups(in folder: ScanFolder) throws -> [String] {
        try FileManager.default.contentsOfDirectory(
            atPath: folder.file(OriginalsWriter.backupFolderName).path
        ).filter { $0 != "index.json" }.sorted()
    }

    /// Another scan saved under a name that was used before is an original as
    /// much as the first one was.
    @Test(arguments: ["scan.png", "scan.pdf"])
    func aNewScanUnderAnOldNameGetsABackupOfItsOwn(_ name: String) async throws {
        let folder = try ScanFolder()
        func add(_ size: Int) throws {
            if name.hasSuffix("pdf") {
                try folder.addPDF(name, pages: size)
            } else {
                try folder.addImage(name, width: 100 * size)
            }
        }
        let second = name.replacingOccurrences(of: ".", with: " (2).")
        let kept = "\(OriginalsWriter.backupFolderName)/"

        try add(2)
        let first = try folder.contents(of: name)
        var store = await folder.open()
        store.setCrop(half, forPageID: store.state.pages[0].id)
        await store.applyToOriginals(makeBackup: true)

        try add(3)
        let other = try folder.contents(of: name)
        store = await folder.open()
        store.setCrop(half, forPageID: store.state.pages[0].id)
        await store.applyToOriginals(makeBackup: true)

        #expect(try backups(in: folder) == [second, name].sorted())
        #expect(try folder.contents(of: kept + name) == first)
        #expect(try folder.contents(of: kept + second) == other)
    }

    /// What an apply wrote is no original. Neither is the original again, once
    /// it was put back from its copy.
    @Test func theAppsOwnWorkIsNotBackedUp() async throws {
        let folder = try ScanFolder()
        try folder.addImage("scan.png")
        let original = try folder.contents(of: "scan.png")
        let store = await folder.open()
        let id = store.state.pages[0].id

        for _ in 0..<3 {
            store.setCrop(half, forPageID: id)
            await store.applyToOriginals(makeBackup: true)
        }
        try original.write(to: folder.file("scan.png"))
        store.setCrop(half, forPageID: id)
        await store.applyToOriginals(makeBackup: true)

        #expect(try backups(in: folder) == ["scan.png"])
        #expect(try folder.contents(of: "\(OriginalsWriter.backupFolderName)/scan.png") == original)
    }

    // MARK: - Marks

    @Test(arguments: ["parts", "reset"])
    func reframingAPageKeepsWhatItIsMarkedFor(_ action: String) async throws {
        let folder = try ScanFolder()
        try folder.addImage("a.png")
        try folder.addImage("b.png")
        let store = await folder.open()
        let ids = store.state.pages.map(\.id)
        store.toggleMerge(pageIDs: ids)
        store.toggleDeletion(pageIDs: [ids[0]])
        let group = store.state.pages[0].mergeGroup

        if action == "parts" {
            store.setPartCount(2, forPageID: ids[0])
        } else {
            store.setCrop(half, forPageID: ids[0])
            store.resetPage(forPageID: ids[0])
        }

        #expect(store.state.pages[0].isDeleted)
        #expect(store.state.pages[0].mergeGroup == group)
    }

    // MARK: - Leaving

    /// An error still on screen from earlier says nothing about the save that
    /// was just made.
    @Test func anOldErrorDoesNotTurnASaveIntoAFailure() async throws {
        let folder = try ScanFolder()
        try folder.addImage("a.png")
        let store = await folder.open()
        store.report(error: "Something unrelated")
        store.confirmDiscard = { _, _, _ in .save }

        #expect(store.confirmDiscardingChanges())
        #expect(store.hasDocument)
    }

    /// Applying on the way out waives the question about saving — for that
    /// closing. When it does not come to pass, later work is asked about again.
    @Test func workDoneAfterAnInterruptedClosingIsAskedAbout() async throws {
        let folder = try ScanFolder()
        try folder.addImage("a.png")
        let store = await folder.open()
        let id = store.state.pages[0].id
        store.setCrop(half, forPageID: id)
        #expect(await store.applyBeforeClosing())

        var asked = false
        store.confirmDiscard = { _, _, _ in
            asked = true
            return .cancel
        }
        #expect(store.confirmDiscardingChanges())
        #expect(!asked)

        store.setCrop(half, forPageID: id)
        #expect(!store.confirmDiscardingChanges())
        #expect(asked)
    }

    // MARK: - Turning before choosing a format

    /// A scan lying on its side is turned upright first and given its format
    /// second. The format has to come out upright, as the page is seen.
    @Test func aFormatGivenToATurnedPageStandsUpright() async throws {
        let folder = try ScanFolder()
        try folder.addImage("a.png", width: 600, height: 400)
        let store = await folder.open()
        let id = store.state.pages[0].id
        store.rotatePage(id: id, by: 90)
        store.setAspectRatio(AspectRatio(width: 210, height: 297), forPageIDs: [id])

        #expect(try #require(store.state.pages[0].outputRatio) < 1)
    }
}
