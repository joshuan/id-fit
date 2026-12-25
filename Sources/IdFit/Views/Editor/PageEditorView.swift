import SwiftUI

/// Framing one page, in the main window and in place of the grid: a bar of
/// controls on top, the page itself on a dark canvas, and the rest of the
/// document as a filmstrip along the bottom.
struct PageEditorView: View {
    let store: DocumentStore
    /// The page being framed.
    let page: Page
    /// What the rotate and level buttons act on — the selection when the page
    /// shown is part of it, otherwise that page.
    let targets: [UUID]
    /// The window's selection, shared with the grid. Its cursor is the page
    /// shown, so moving it is how the arrows and the filmstrip navigate, and
    /// Shift stretches it from the anchor as in the grid.
    @Binding var selection: PageSelection
    /// How far the page is blown up past fitting the canvas — ⌘+ and ⌘−,
    /// the mouse wheel, a pinch. Past 1 it scrolls.
    @Binding var zoom: CGFloat
    /// Back to the grid.
    let onClose: () -> Void

    static let zoomRange: ClosedRange<CGFloat> = 1...4

    @State private var ordering = PartOrdering()
    /// Space is held: the page is shown as it will come out.
    @State private var showsResult = false

    var body: some View {
        VStack(spacing: 0) {
            EditorControlBar(store: store, page: page, targets: targets, selection: $selection, onClose: onClose)
            Divider()
            if let composition = page.composition {
                CompositionBar(store: store, pageID: page.id, composition: composition, ordering: ordering)
                Divider()
            }
            EditorCanvas(
                store: store, page: page, targets: targets, zoom: $zoom, ordering: $ordering, showsResult: showsResult)
            Divider()
            if page.quad == nil, page.composition == nil {
                TiltBar(store: store, page: page, targets: targets)
                Divider()
            }
            PageFilmstrip(store: store, selection: $selection)
        }
        .background {
            HeldKeyMonitor(
                key: .c,
                enabled: page.composition != nil && !store.isBusy,
                onPress: { ordering.begin() },
                onRelease: { if ordering.end() { store.cyclePartOrder(forPageID: page.id) } },
                onCancel: { ordering = PartOrdering() }
            )
            HeldKeyMonitor(
                key: .space,
                enabled: !page.isUnfinished && !store.isBusy,
                onPress: { showsResult = true },
                onRelease: { showsResult = false },
                onCancel: { showsResult = false }
            )
        }
        // Another page, or other parts on it: slots given out so far mean
        // nothing any more.
        .onChange(of: OrderedParts(page)) { ordering = PartOrdering() }
    }

    private struct OrderedParts: Equatable {
        let pageID: UUID
        let partCount: Int?
        let drawn: Int?

        init(_ page: Page) {
            pageID = page.id
            partCount = page.composition?.partCount
            drawn = page.composition?.regions.count
        }
    }
}
