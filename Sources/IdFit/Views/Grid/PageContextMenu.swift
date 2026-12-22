import SwiftUI

/// The right-click menu of a page in the grid. It acts on the whole selection
/// when the page is part of one.
struct PageContextMenu: View {
    let store: DocumentStore
    let page: Page
    let targets: [UUID]
    let onOpen: (UUID) -> Void
    let onToggleDeletion: ([UUID]) -> Void
    let onApply: (Set<UUID>) -> Void

    private var isBatch: Bool { targets.count > 1 }
    private var isMissing: Bool { store.missingSources.contains(page.source) }

    var body: some View {
        Button("Crop…") { onOpen(page.id) }
        Divider()
        Button(title("Rotate Left")) { store.rotatePages(ids: targets, by: -90) }
        Button(title("Rotate Right")) { store.rotatePages(ids: targets, by: 90) }
        Divider()
        Button(isBatch ? "Auto-Straighten Selected" : "Auto-Straighten") {
            Task { await store.redetectEdges(forPageIDs: targets) }
        }
        .disabled(store.isDetectingEdges || isMissing)
        Button(isBatch ? "Apply Selected to Originals…" : "Apply to Original…") { onApply(Set(targets)) }
            .disabled(!store.hasEditsToApply(pageIDs: Set(targets)))
        Divider()
        Button(store.mergeTitle(for: targets)) { store.toggleMerge(pageIDs: targets) }
        Button(isBatch ? "Duplicate \(targets.count) Pages" : "Duplicate Page") {
            store.duplicatePages(ids: targets)
        }
        Divider()
        Button("Move to Front") { store.movePage(id: page.id, toIndex: 0) }
        Button("Move to Back") { store.movePage(id: page.id, toIndex: store.state.pages.count - 1) }
        Divider()
        if isMissing {
            // Nothing to send anywhere: the file is already gone, and this
            // only forgets the page that was pointing at it.
            Button("Remove Page", role: .destructive) { store.forgetMissingPages([page.id]) }
        } else {
            Button(store.deletionTitle(for: targets), role: .destructive) { onToggleDeletion(targets) }
        }
    }

    private func title(_ action: String) -> String {
        isBatch ? "\(action) (\(targets.count) pages)" : action
    }
}
