import Foundation

/// What applying the document would do to the files, worked out without
/// touching any of them.
///
/// The writer carries it out, and the confirmation sheet and the menus ask the
/// same plan what is coming, so what is announced is what happens.
struct ApplyPlan: Sendable {
    /// Pages whose edits go into the file they already point at.
    private(set) var applied: [Page] = []
    /// Pages that need a file of their own.
    ///
    /// One scan often holds two pages of the finished document, framed
    /// differently. A single file cannot answer both, so the first page
    /// standing on a source keeps it and the others are given copies —
    /// otherwise one framing would quietly win.
    private(set) var spilled: [Page] = []
    /// What the pages leaving the document take with them.
    private(set) var removal = Removal()
    /// Groups of pages to combine into one PDF each, every group in document
    /// order and the groups in the order they first appear.
    private(set) var merges: [[Page]] = []

    /// Deleting a page means different things to its file, depending on what
    /// else stands on it once the page is gone.
    struct Removal: Sendable {
        /// Pages whose source another page keeps: they only leave the document.
        var forgotten: [Page] = []
        /// Image files nobody stands on any more, with the pages leaving with
        /// them.
        var trashed: [String: [Page]] = [:]
        /// PDF pages nobody stands on any more, by file. A PDF that would be
        /// left with no pages at all goes to the Trash instead.
        var cut: [String: [Page]] = [:]

        var isEmpty: Bool { pageCount == 0 }
        var pageCount: Int {
            forgotten.count + trashed.values.joined().count + cut.values.joined().count
        }
    }

    var isEmpty: Bool { applied.isEmpty && spilled.isEmpty && removal.isEmpty && merges.isEmpty }

    /// The files rewritten where they stand.
    var rewrittenFiles: Set<String> { Set(applied.map(\.source.file)) }

    /// Whether an original is altered rather than only copied or sent to the
    /// Trash, which is when a backup means something.
    var altersOriginals: Bool { !applied.isEmpty || !removal.cut.isEmpty }

    /// How many things would happen — files rewritten or created, pages
    /// deleted — for asking about it. A combined PDF is one thing, however many
    /// pages leave for it.
    var changeCount: Int {
        rewrittenFiles.count + spilled.count + removal.pageCount
            - merges.joined().count + merges.count
    }

    /// - Parameter chosen: the pages being applied, nil for all of them.
    init(_ allPages: [Page], applying chosen: Set<UUID>? = nil) {
        let selected = chosen ?? Set(allPages.map(\.id))
        merges = Self.wholeGroups(in: allPages, within: selected)

        // Combined pages leave their files the way deleted ones do: the PDF is
        // what remains of them. A page that is leaving takes no part in
        // deciding who keeps a file, so the duplicate it leaves behind becomes
        // the file's only page.
        let leaving = allPages.filter { $0.isDeleted && selected.contains($0.id) } + merges.joined()
        let leavingIDs = Set(leaving.map(\.id))
        let staying = allPages.filter { !leavingIDs.contains($0.id) }

        // Unselected pages keep both their source and their pending edits, a
        // page explicitly reset with Esc keeps its untouched source, and an
        // unfinished composition is not ready to give its up. A framing sharing
        // a source with any of them gets a file of its own instead.
        let reserved = Set(
            staying.filter {
                !selected.contains($0.id) || ($0.isReset && !$0.isEdited) || $0.isUnfinished
            }.map(\.source))

        let candidates = staying.filter { selected.contains($0.id) && !$0.isUnfinished }
        var owners: [SourceRef: Page] = [:]
        for page in candidates where owners[page.source] == nil { owners[page.source] = page }

        for page in candidates {
            if reserved.contains(page.source) {
                if page.isEdited { spilled.append(page) }
            } else if let owner = owners[page.source], owner.id != page.id {
                // Framed or not: once the file underneath is rewritten to suit
                // the page that kept it, this one is no longer looking at what
                // it was looking at.
                if page.isEdited || owner.isEdited { spilled.append(page) }
            } else if page.isEdited {
                applied.append(page)
            }
        }
        removal = Self.removal(of: leaving, keeping: Set(staying.map(\.source)))
    }

    /// A group is combined only when the whole of it is being applied: half a
    /// PDF now and the other half later would be two PDFs.
    private static func wholeGroups(in pages: [Page], within selected: Set<UUID>) -> [[Page]] {
        var groups: [UUID: [Page]] = [:]
        var order: [UUID] = []
        for page in pages where !page.isDeleted {
            guard let group = page.mergeGroup else { continue }
            if groups[group] == nil { order.append(group) }
            groups[group, default: []].append(page)
        }
        return order.compactMap { groups[$0] }
            .filter { $0.allSatisfy { selected.contains($0.id) } }
    }

    private static func removal(of leaving: [Page], keeping kept: Set<SourceRef>) -> Removal {
        var removal = Removal()
        for page in leaving {
            if kept.contains(page.source) {
                removal.forgotten.append(page)
            } else if page.source.pdfPage == nil {
                removal.trashed[page.source.file, default: []].append(page)
            } else {
                removal.cut[page.source.file, default: []].append(page)
            }
        }
        return removal
    }
}
