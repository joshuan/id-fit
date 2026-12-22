import SwiftUI

/// What the Page menu can do to the pages of the frontmost window.
///
/// Rotating and deleting act on "this page", and only the window knows which
/// that is — the one being framed, or the ones picked out in the grid. So the
/// window hands the menu a way to ask rather than the menu reaching in.
struct PageActions {
    var hasTargets: Bool
    /// "Delete" or "Restore", and how many pages.
    var deleteTitle: String
    var rotate: (Int) -> Void
    var toggleDeletion: () -> Void
    /// How many parts the page in the editor is made of; nil in the grid.
    var partCount: Int?
    var setPartCount: (Int) -> Void
    var canCycleParts: Bool
    var cyclePartOrder: () -> Void
    /// ⌘A means whatever "all" is where the user stands: every page in the
    /// grid, the whole of the page in the editor.
    var selectAllTitle: String
    var canSelectAll: Bool
    var selectAll: () -> Void
    var duplicateTitle: String
    var duplicate: () -> Void
    /// Any page that is neither straightened nor composed can be levelled.
    var canLevel: Bool
    var level: () -> Void
    var canZoomIn: Bool
    var canZoomOut: Bool
    /// One step in (+1) or out (−1) — the grid's pages or the editor's page;
    /// nil is the usual size.
    var zoom: (Int?) -> Void
    var mergeTitle: String
    var merge: () -> Void
}

extension FocusedValues {
    @Entry var pageActions: PageActions?
}
