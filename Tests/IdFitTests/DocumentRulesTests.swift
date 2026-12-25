import CoreGraphics
import Foundation
import Testing

@testable import IdFit

/// Rules about the document as a whole that no single feature owns.
@MainActor
@Suite struct DocumentRulesTests {
    /// Read for what this version knows of it, the next save would write away
    /// whatever the newer one had added.
    @Test func aDocumentFromANewerVersionIsRefusedAndLeftAlone() async throws {
        let folder = try ScanFolder()
        try folder.addImage("a.png", width: 40, height: 40)
        let document = folder.file("Document.idfit")
        let newer = Data(#"{"version": 99, "pages": [], "somethingNew": true}"#.utf8)
        try newer.write(to: document)

        let store = await folder.open()

        #expect(store.folderURL == nil)
        #expect(store.lastError?.contains("newer version") == true)
        #expect(try Data(contentsOf: document) == newer)
    }

    @Test func recentFoldersAreOneListForEveryWindow() throws {
        let suite = "recent-folders-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let list = RecentFolderList(defaults: defaults)
        list.add(URL(fileURLWithPath: "/Users/someone/One", isDirectory: true))
        list.add(URL(fileURLWithPath: "/Users/someone/Two", isDirectory: true))
        #expect(list.folders.map(\.lastPathComponent) == ["Two", "One"])

        list.forget(URL(fileURLWithPath: "/Users/someone/Two", isDirectory: true))
        let relaunched = RecentFolderList(defaults: defaults)
        #expect(relaunched.folders.map(\.lastPathComponent) == ["One"])
    }

    /// What the panel announces is what gets written.
    @Test func pagesMarkedForDeletionAreNotCountedForExport() async throws {
        let folder = try ScanFolder()
        for name in ["a.png", "b.png", "c.png"] { try folder.addImage(name, width: 40, height: 40) }
        let store = await folder.open()
        store.toggleDeletion(pageIDs: [store.state.pages[0].id])

        #expect(store.pagesToExport.count == 2)
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: destination) }
        await store.exportPDF(to: destination, paper: .fitContent)
        #expect(store.lastExport?.exportedPages == 2)
        #expect(store.lastExport?.summary.hasPrefix("2 pages written") == true)
    }

    @Test func nothingIsWrittenByAnEditThatChangesNothing() async throws {
        let folder = try ScanFolder()
        try folder.addImage("a.png", width: 40, height: 40)
        let store = await folder.open()
        store.saveDocument()

        let id = store.state.pages[0].id
        #expect(!store.edit { $0.movePage(id: id, toIndex: 0) })
        #expect(!store.hasUnsavedChanges)
    }

    @Test func adviceIsAboutTheGestureThePageIsWaitingFor() {
        var page = Page(source: SourceRef(file: "a.png", pdfPage: nil))
        #expect(EditorHint.next(for: page, read: []) == .drawCrop)
        page.crop = .whole
        #expect(EditorHint.next(for: page, read: []) == .perspective)
        #expect(EditorHint.next(for: page, read: [.perspective]) == .result)
        #expect(EditorHint.next(for: page, read: [.perspective, .result]) == nil)
        page.aspectRatio = AspectRatio(width: 210, height: 297)
        #expect(EditorHint.next(for: page, read: [.perspective]) == .margins)
        page.quad = DocumentQuad(.whole)
        #expect(EditorHint.next(for: page, read: []) == .straighten)
        #expect(EditorHint.next(for: page, read: [.straighten]) == .result)
    }

    @Test func thingsAreCountedInWords() {
        #expect(1.counted("page") == "1 page")
        #expect(0.counted("page") == "0 pages")
        #expect(3.counted("page") == "3 pages")
    }
}
