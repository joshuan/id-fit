import Foundation

/// What can be done to the pages of a document as a list: put in order,
/// copied, and marked for what the next apply will do with them.
extension ProjectState {
    func page(_ id: UUID) -> Page? { pages.first { $0.id == id } }

    /// Pages that are still part of the document, in order. The ones marked for
    /// deletion are only waiting for the apply that takes them out.
    var remainingPages: [Page] { pages.filter { !$0.isDeleted } }

    /// Moves the page with the given id so that it ends up at `targetIndex`.
    /// Out-of-range targets are clamped; unknown ids are ignored.
    mutating func movePage(id: UUID, toIndex targetIndex: Int) {
        guard let from = pages.firstIndex(where: { $0.id == id }) else { return }
        let target = min(max(targetIndex, 0), pages.count - 1)
        guard from != target else { return }
        let page = pages.remove(at: from)
        pages.insert(page, at: target)
    }

    /// Puts a second copy of each page right after it, and answers with each
    /// original and its copy, in document order.
    ///
    /// One scan often holds two pages of the finished document — a passport
    /// cover is both its front and its back — so the same file has to appear
    /// twice, each copy framed on its own half.
    mutating func duplicatePages(ids: some Collection<UUID>) -> [(original: UUID, copy: UUID)] {
        let wanted = Set(ids)
        var copies: [(original: UUID, copy: UUID)] = []
        pages = pages.flatMap { page -> [Page] in
            guard wanted.contains(page.id) else { return [page] }
            var copy = page
            copy.id = UUID()
            copies.append((page.id, copy.id))
            return [page, copy]
        }
        return copies
    }

    // MARK: - Marked for deletion

    /// Whether these pages, all of them, carry the mark already.
    func areDeleted(_ ids: some Collection<UUID>) -> Bool {
        let chosen = pages.filter { ids.contains($0.id) }
        return !chosen.isEmpty && chosen.allSatisfy(\.isDeleted)
    }

    /// Marks pages for deletion, or takes the mark back when every one of them
    /// already carries it.
    mutating func toggleDeletion(of ids: some Collection<UUID>) {
        let mark = !areDeleted(ids)
        for index in pages.indices where ids.contains(pages[index].id) { pages[index].isDeleted = mark }
    }

    // MARK: - Combined into a PDF

    /// Whether these pages are, all of them, one group already.
    func areMerged(_ ids: some Collection<UUID>) -> Bool {
        let groups = Set(pages.filter { ids.contains($0.id) }.map(\.mergeGroup))
        return groups.count == 1 && !groups.contains(nil)
    }

    /// Puts pages together into one PDF-to-be or, when they already are one,
    /// takes them back out of it. A page is in one combination at a time:
    /// joining a new one leaves the old, which keeps the pages it has left.
    mutating func toggleMerge(of ids: some Collection<UUID>) {
        let group = areMerged(ids) ? nil : UUID()
        for index in pages.indices where ids.contains(pages[index].id) { pages[index].mergeGroup = group }
    }

    /// Each combination's number, counted in the order the groups first appear
    /// in the document — how the grid tells one PDF-to-be from the next.
    var mergeNumbers: [UUID: Int] {
        var numbers: [UUID: Int] = [:]
        for page in pages {
            guard let group = page.mergeGroup, numbers[group] == nil else { continue }
            numbers[group] = numbers.count + 1
        }
        return numbers
    }

    // MARK: - After an apply

    /// Brings the document in step with the files an apply has just written.
    ///
    /// All of it at once, because the parts lean on each other: a combined PDF
    /// goes where its first page stood, which has to be worked out before the
    /// pages it was made of leave, and the pages of a PDF that lost some move
    /// to where they sit now.
    mutating func follow(_ result: ApplyResult) {
        for index in pages.indices where result.appliedPageIDs.contains(pages[index].id) {
            pages[index].settleIntoFile(result.newSources[pages[index].id])
        }

        let slots = result.merged.compactMap { merged -> (slot: Int, merged: ApplyResult.Merged)? in
            guard let first = pages.firstIndex(where: { $0.mergeGroup == merged.group }) else { return nil }
            return (pages[..<first].count { !result.removedPageIDs.contains($0.id) }, merged)
        }
        pages.removeAll { result.removedPageIDs.contains($0.id) }
        // From the back, so that filling one slot does not move the next.
        for (slot, merged) in slots.reversed() {
            let combined = (0..<merged.pageCount).map { Page(source: SourceRef(file: merged.file, pdfPage: $0)) }
            pages.insert(contentsOf: combined, at: min(slot, pages.count))
        }

        for index in pages.indices {
            pages[index].source = result.movedSources[pages[index].source] ?? pages[index].source
        }
        retainedSources = retainedSources.map { result.movedSources[$0] ?? $0 }

        // A file written for a page may take the name an export once had. It
        // holds pages now, and must not be passed over as an export.
        let written = Set(result.merged.map(\.file) + result.createdFiles)
        exportedFiles.removeAll(where: written.contains)
    }
}
