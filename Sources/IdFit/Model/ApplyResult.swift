import Foundation

/// What an apply did to the files — what the document has to follow, and what the
/// window has to say about it.
struct ApplyResult: Sendable {
    var changedFiles: [String] = []
    var appliedPageIDs: Set<UUID> = []
    var failures: [String] = []
    var backupFolder: URL?
    /// Files written for pages that shared a scan with another page, in
    /// the order they were made.
    var createdFiles: [String] = []
    /// Where those pages point now. The document has to follow them, or it
    /// would still be two pages on one file with one framing between them.
    var newSources: [UUID: SourceRef] = [:]
    /// Pages marked for deletion that are gone now, from the document as
    /// well as — where nothing else stood on it — from the folder.
    var removedPageIDs: Set<UUID> = []
    /// Files sent to the Trash, in the order they went.
    var trashedFiles: [String] = []
    /// How many pages were cut out of PDFs that kept other pages.
    var cutPages = 0
    /// Pages of a PDF that had pages cut out of it sit at new indexes; the
    /// document follows them here.
    var movedSources: [SourceRef: SourceRef] = [:]
    /// PDFs made by combining pages, in the order they were made.
    var merged: [Merged] = []

    var changedAnything: Bool {
        !changedFiles.isEmpty || !createdFiles.isEmpty || !removedPageIDs.isEmpty || !merged.isEmpty
    }

    struct Merged: Sendable, Equatable {
        var group: UUID
        var file: String
        var pageCount: Int
    }
}
