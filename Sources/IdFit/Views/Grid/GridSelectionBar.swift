import SwiftUI

/// What can be done to the pages picked in the grid, a single one included.
struct GridSelectionBar: View {
    let store: DocumentStore
    @Binding var selection: PageSelection
    let onApply: (Set<UUID>) -> Void

    private var order: [UUID] { store.state.pages.map(\.id) }
    private var targets: [UUID] { order.filter(selection.contains) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("\(selection.count) of \(store.state.pages.count.counted("page")) selected")
                    .font(.callout)
                    .monospacedDigit()

                Button("Rotate Left", systemImage: "rotate.left") { store.rotatePages(ids: targets, by: -90) }
                    .labelStyle(.iconOnly)
                    .help("Rotate selected pages left (⌘L)")
                Button("Rotate Right", systemImage: "rotate.right") { store.rotatePages(ids: targets, by: 90) }
                    .labelStyle(.iconOnly)
                    .help("Rotate selected pages right (⌘R)")
                Button("Level by Text", systemImage: "text.alignleft") {
                    let ids = targets
                    Task { await store.levelByText(forPageIDs: ids) }
                }
                .labelStyle(.iconOnly)
                .disabled(!store.canLevel(pageIDs: targets))
                .help("Turn selected pages so their lines of text run level (⌘T)")

                Spacer()

                Button("Select All") { selection.selectAll(of: order) }
                    .help("Select every page (⌘A)")
                Button("Deselect") { selection.clear() }
                    .help("Clear the selection")
            }
            HStack(spacing: 12) {
                Button("Auto-Straighten Selected", systemImage: "wand.and.rays") {
                    let ids = targets
                    Task { await store.redetectEdges(forPageIDs: ids) }
                }
                .disabled(store.isDetectingEdges)
                .help("Find edges and straighten the selected pages")

                Button("Apply Selected to Originals…", systemImage: "doc.badge.arrow.up") {
                    onApply(selection.ids)
                }
                .disabled(!store.hasEditsToApply(pageIDs: selection.ids))
                .help("Write the selected pages' changes into their original files")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.quaternary.opacity(0.4))
    }
}
