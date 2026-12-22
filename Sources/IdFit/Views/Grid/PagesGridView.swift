import SwiftUI

/// The board of pages: reorder by dragging, pick pages for batch actions, and
/// open one to frame it. Framing itself happens in `PageEditorView`, which
/// takes this view's place in the window.
struct PagesGridView: View {
    let store: DocumentStore
    @Binding var selection: PageSelection
    /// Opens a page in the editor.
    let onOpen: (UUID) -> Void
    /// Marks these pages for deletion, or takes the mark back.
    let onToggleDeletion: ([UUID]) -> Void
    let onApply: (Set<UUID>) -> Void
    /// How large the pages are drawn, one of `zoomScales`.
    let zoom: CGFloat

    @State private var drag: DragState?
    @State private var cellFrames: [UUID: CGRect] = [:]
    @State private var gridWidth: CGFloat = 0
    @FocusState private var isFocused: Bool

    nonisolated private static let boardSpace = "board"
    private static let spacing: CGFloat = 16
    /// The sizes ⌘+ and ⌘− step through.
    static let zoomScales: [CGFloat] = [0.6, 0.8, 1, 1.3, 1.7, 2.2]
    /// The step at which pages are their usual size.
    static let usualZoomStep = 2

    private var cellMinimum: CGFloat { 160 * zoom }
    private var order: [UUID] { store.state.pages.map(\.id) }

    var body: some View {
        VStack(spacing: 0) {
            if !selection.isEmpty {
                GridSelectionBar(store: store, selection: $selection, onApply: onApply)
                Divider()
            }
            ZStack {
                grid
                floatingCard
            }
        }
        .coordinateSpace(.named(Self.boardSpace))
        // The grid takes the keyboard the way a Finder window does: arrows
        // walk the pages, Shift stretches the selection, Space opens.
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow], phases: [.down, .repeat]) { press in
            move(press.key, extending: press.modifiers.contains(.shift)) ? .handled : .ignored
        }
        .onKeyPress(.space) {
            guard let page = cursorPage else { return .ignored }
            onOpen(page)
            return .handled
        }
        .onAppear { isFocused = true }
        // A folder that has just been read starts with its first page under
        // the cursor, and the window being re-enabled after reading is when
        // the grid can take focus at all.
        .onChange(of: order.first, initial: true) { _, first in
            guard let first, selection.isEmpty, selection.cursor == nil else { return }
            selection.select(first)
        }
        .onChange(of: store.isLoading) { _, loading in
            if !loading { isFocused = true }
        }
        .overlay {
            if store.state.pages.isEmpty, !store.isLoading {
                ContentUnavailableView(
                    "No scans found",
                    systemImage: "doc.questionmark",
                    description: Text("This folder has no supported files (JPEG, PNG, TIFF, HEIC, PDF).")
                )
            }
        }
    }

    private var grid: some View {
        let mergeNumbers = store.state.mergeNumbers
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(
                    columns: [
                        GridItem(.adaptive(minimum: cellMinimum, maximum: cellMinimum * 1.5), spacing: Self.spacing)
                    ],
                    spacing: Self.spacing
                ) {
                    ForEach(Array(store.state.pages.enumerated()), id: \.element.id) { index, page in
                        cell(page, number: index + 1, mergeNumber: page.mergeGroup.flatMap { mergeNumbers[$0] })
                    }
                }
                .padding(Self.spacing)
                // Only the slots animate; the dragged card tracks the cursor
                // directly, so it must not be part of this animation.
                .animation(.snappy(duration: 0.25), value: order)
                .frame(maxWidth: .infinity, minHeight: 400, alignment: .top)
                .background(
                    // Clicking past the pages clears the selection.
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { selection.clear() }
                )
            }
            .onAppear {
                // Coming back from the editor, land on the page that was being
                // framed rather than at the top of a long folder.
                guard let page = selection.cursor else { return }
                proxy.scrollTo(page, anchor: .center)
            }
            // A new size moves every page; the one under the cursor stays in
            // view.
            .onChange(of: zoom) {
                guard let page = cursorPage else { return }
                proxy.scrollTo(page, anchor: .center)
            }
            .onChange(of: selection.cursor) { _, cursor in
                guard let cursor else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(cursor) }
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                gridWidth = $0
            }
        }
    }

    private func cell(_ page: Page, number: Int, mergeNumber: Int?) -> some View {
        PageCell(page, in: store, number: number, mergeNumber: mergeNumber, scale: zoom)
            // The slot left behind stays visible as an outline, so it is
            // obvious where the page will land.
            .opacity(drag?.pageID == page.id ? 0 : 1)
            .overlay {
                if drag?.pageID == page.id {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                }
            }
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(Self.boardSpace))
            } action: { frame in
                cellFrames[page.id] = frame
            }
            .overlay {
                if selection.contains(page.id) {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.accentColor, lineWidth: 3)
                }
            }
            // The double click is recognised alongside the single one rather
            // than instead of it: otherwise every plain click would wait out
            // the double-click interval before selecting anything.
            .onTapGesture(count: 2) { onOpen(page.id) }
            .simultaneousGesture(TapGesture().onEnded { click(page.id) })
            .contextMenu {
                PageContextMenu(
                    store: store, page: page, targets: selection.targets(for: page.id, in: order),
                    onOpen: onOpen, onToggleDeletion: onToggleDeletion, onApply: onApply
                )
            }
            .gesture(dragGesture(for: page.id))
    }

    // MARK: - Selecting

    /// A click selects, the way it does in Finder; a double click opens the
    /// page for framing. Command and Shift build a selection for the batch
    /// actions.
    private func click(_ id: UUID) {
        isFocused = true
        let modifiers = NSEvent.modifierFlags
        if modifiers.contains(.command) {
            selection.toggle(id)
        } else if modifiers.contains(.shift) {
            selection.add(upTo: id, in: order)
        } else {
            selection.select(id)
        }
    }

    // MARK: - Keyboard

    private var cursorPage: UUID? { selection.cursor ?? order.first }

    /// How many cells a row holds, worked out the way an adaptive grid item
    /// lays them out — the frames of cells scrolled out of view are stale.
    private var columnCount: Int {
        let available = gridWidth - 2 * Self.spacing
        return max(1, Int((available + Self.spacing) / (cellMinimum + Self.spacing)))
    }

    /// Moves the cursor one page, or one row. Without Shift the page under it
    /// becomes the selection; with Shift the selection is the run from the
    /// anchor to it.
    private func move(_ key: KeyEquivalent, extending: Bool) -> Bool {
        let order = order
        guard let current = cursorPage, let index = order.firstIndex(of: current) else { return false }
        let target: Int
        switch key {
        case .leftArrow: target = index - 1
        case .rightArrow: target = index + 1
        case .upArrow: target = index - columnCount
        case .downArrow:
            // Off the end of a short last row lands on the last page, as long
            // as there is a row below to land in.
            let lastRow = (order.count - 1) / columnCount
            target = index / columnCount < lastRow ? min(index + columnCount, order.count - 1) : index
        default: return false
        }
        guard order.indices.contains(target) else { return true }
        if extending {
            selection.stretch(to: order[target], in: order)
        } else {
            selection.select(order[target])
        }
        return true
    }

    // MARK: - Dragging

    private struct DragState {
        let pageID: UUID
        /// Where the pointer grabbed the card, relative to its center.
        let grabOffset: CGSize
        let size: CGSize
        var center: CGPoint
    }

    @ViewBuilder
    private var floatingCard: some View {
        if let drag, let index = order.firstIndex(of: drag.pageID) {
            PageCell(store.state.pages[index], in: store, number: index + 1, scale: zoom)
                .frame(width: drag.size.width, height: drag.size.height)
                .scaleEffect(1.04)
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                .position(drag.center)
                .allowsHitTesting(false)
        }
    }

    private func dragGesture(for id: UUID) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.boardSpace))
            .onChanged { value in
                guard var current = drag?.pageID == id ? drag : pickUp(id, at: value.startLocation) else { return }
                current.center = CGPoint(
                    x: value.location.x - current.grabOffset.width,
                    y: value.location.y - current.grabOffset.height
                )
                drag = current
                // The page moves into the slot its card hovers over, which
                // makes the neighbours slide aside to open a gap.
                if let slot = nearestSlot(to: current.center) { store.movePage(id: id, toIndex: slot) }
            }
            .onEnded { _ in drag = nil }
    }

    private func pickUp(_ id: UUID, at point: CGPoint) -> DragState? {
        guard let frame = cellFrames[id] else { return nil }
        return DragState(
            pageID: id,
            grabOffset: CGSize(width: point.x - frame.midX, height: point.y - frame.midY),
            size: frame.size,
            center: CGPoint(x: frame.midX, y: frame.midY)
        )
    }

    private func nearestSlot(to point: CGPoint) -> Int? {
        order.enumerated()
            .compactMap { index, id in
                cellFrames[id].map { (index: index, distance: hypot($0.midX - point.x, $0.midY - point.y)) }
            }
            .min { $0.distance < $1.distance }?
            .index
    }
}
