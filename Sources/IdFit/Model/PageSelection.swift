import Foundation

/// Which pages of a window are picked, the way Finder understands it.
///
/// The grid and the editor share one of these, so what is picked in either is
/// what a menu command acts on in both. Page order is handed in by the caller:
/// a selection only knows which pages, never where they are.
struct PageSelection: Equatable {
    private(set) var ids: Set<UUID> = []
    /// Where a run stretched with Shift starts.
    private(set) var anchor: UUID?
    /// Where the keyboard stands: the page the arrows move from, the far end of
    /// a run, and the page the editor shows.
    private(set) var cursor: UUID?

    var isEmpty: Bool { ids.isEmpty }
    var count: Int { ids.count }

    func contains(_ id: UUID) -> Bool { ids.contains(id) }

    /// The page alone, which is what a plain click or arrow means.
    mutating func select(_ id: UUID) {
        ids = [id]
        anchor = id
        cursor = id
    }

    /// These pages, standing on the first of them.
    mutating func select(_ pages: [UUID]) {
        guard let first = pages.first else { return }
        ids = Set(pages)
        anchor = first
        cursor = first
    }

    /// Every page, without losing one's place.
    mutating func selectAll(of order: [UUID]) { ids = Set(order) }

    mutating func clear() { ids.removeAll() }

    /// ⌘-click: one page in or out.
    mutating func toggle(_ id: UUID) {
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        anchor = id
        cursor = id
    }

    /// The run from the anchor to this page, and nothing else.
    mutating func stretch(to id: UUID, in order: [UUID]) {
        guard let run = run(to: id, in: order) else { return select(id) }
        ids = Set(run)
        cursor = id
    }

    /// Shift-click in the grid: the run on top of what is picked already.
    mutating func add(upTo id: UUID, in order: [UUID]) {
        guard let run = run(to: id, in: order) else { return select(id) }
        ids.formUnion(run)
        cursor = id
    }

    /// Moves on to a page. One inside a selection of several keeps it, so what
    /// was picked can be gone through and acted on page by page; any other
    /// becomes the selection — a shortcut must never act on pages nobody can
    /// see picked.
    mutating func show(_ id: UUID) {
        if belongs(id) { cursor = id } else { select(id) }
    }

    /// Lets go of pages that have left the document.
    mutating func keep(only order: [UUID]) {
        let present = Set(order)
        ids.formIntersection(present)
        if let page = anchor, !present.contains(page) { anchor = nil }
        if let page = cursor, !present.contains(page) { cursor = nil }
    }

    /// The pages an action asked for on this page is meant for, in document
    /// order: the selection when the page is part of one, or it alone.
    func targets(for id: UUID, in order: [UUID]) -> [UUID] {
        belongs(id) ? order.filter(ids.contains) : [id]
    }

    private func belongs(_ id: UUID) -> Bool { ids.count > 1 && ids.contains(id) }

    private func run(to id: UUID, in order: [UUID]) -> ArraySlice<UUID>? {
        guard let anchor, let from = order.firstIndex(of: anchor), let to = order.firstIndex(of: id) else {
            return nil
        }
        return order[min(from, to)...max(from, to)]
    }
}
