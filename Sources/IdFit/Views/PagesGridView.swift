import SwiftUI

/// The board of pages: reorder by dragging, pick pages for batch actions, and
/// click one to frame it. Framing itself happens in `PageEditorView`, which
/// takes this view's place in the window.
struct PagesGridView: View {
    let store: DocumentStore
    @Binding var selection: Set<UUID>
    @Binding var selectionAnchor: UUID?
    /// Opens a page in the editor.
    let onOpen: (UUID) -> Void
    /// Sends these pages' files to the Trash.
    let onToggleDeletion: ([UUID]) -> Void
    let onApply: (Set<UUID>) -> Void
    /// The page the editor last showed, where the keyboard cursor resumes.
    var returningFrom: UUID? = nil
    /// How large the pages are drawn, one of `zoomScales`.
    var zoom: CGFloat = 1

    @State private var drag: DragState?
    @State private var cellFrames: [UUID: CGRect] = [:]
    /// The page the arrow keys move from — Finder's keyboard cursor. It is
    /// the far end of a Shift-extended range, whose near end is the anchor.
    @State private var cursor: UUID?
    @State private var gridWidth: CGFloat = 0
    @FocusState private var isFocused: Bool

    nonisolated private static let boardSpace = "board"
    private static let cellMinimum: CGFloat = 160
    private static let cellSpacing: CGFloat = 16
    private static let gridPadding: CGFloat = 16
    /// The sizes ⌘+ and ⌘− step through, 1 being the usual one.
    static let zoomScales: [CGFloat] = [0.6, 0.8, 1, 1.3, 1.7, 2.2]
    private var cellMinimum: CGFloat { Self.cellMinimum * zoom }
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: cellMinimum, maximum: cellMinimum * 1.5), spacing: Self.cellSpacing)]
    }

    var body: some View {
        VStack(spacing: 0) {
            if !selection.isEmpty {
                selectionBar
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
        .onAppear {
            cursor = returningFrom ?? selectionAnchor
            isFocused = true
        }
        // A folder that has just been read starts with its first page under
        // the cursor, and the window being re-enabled after reading is when
        // the grid can take focus at all.
        .onChange(of: store.state.pages.first?.id, initial: true) { _, first in
            guard let first, selection.isEmpty, cursor == nil else { return }
            selection = [first]
            selectionAnchor = first
            cursor = first
        }
        .onChange(of: store.isLoading) { _, loading in
            if !loading { isFocused = true }
        }
        .overlay {
            // Only while the folder itself is being read: once the pages are
            // known, each cell reports its own progress and a second spinner
            // on top of them says nothing.
            if store.isLoading && store.state.pages.isEmpty {
                ProgressView("Reading folder…")
            } else if !store.isLoading && store.state.pages.isEmpty {
                ContentUnavailableView(
                    "No scans found",
                    systemImage: "doc.questionmark",
                    description: Text("This folder has no supported files (JPEG, PNG, TIFF, HEIC, PDF).")
                )
            }
        }
    }

    /// Every batch action uses the same selection, including a single page.
    private var selectionBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("\(selection.count) of \(store.state.pages.count) pages selected")
                    .font(.callout)
                    .monospacedDigit()

                Button {
                    store.rotatePages(ids: orderedSelection, by: -90)
                } label: {
                    Label("Rotate Left", systemImage: "rotate.left").labelStyle(.iconOnly)
                }
                .help("Rotate selected pages left (⌘L)")
                Button {
                    store.rotatePages(ids: orderedSelection, by: 90)
                } label: {
                    Label("Rotate Right", systemImage: "rotate.right").labelStyle(.iconOnly)
                }
                .help("Rotate selected pages right (⌘R)")

                Button {
                    let ids = orderedSelection
                    Task { await store.levelByText(forPageIDs: ids) }
                } label: {
                    Label("Level by Text", systemImage: "text.alignleft").labelStyle(.iconOnly)
                }
                .disabled(store.isLevelling || !store.canLevel(pageIDs: orderedSelection))
                .help("Turn selected pages so their lines of text run level (⌘T)")

                Spacer()

                Button("Select All") { selection = Set(store.state.pages.map(\.id)) }
                    .help("Select every page (⌘A)")
                Button("Deselect") { selection.removeAll() }
                    .help("Clear the selection")
            }
            HStack(spacing: 12) {
                Button("Auto-Straighten Selected", systemImage: "wand.and.rays") {
                    let ids = orderedSelection
                    Task { await store.redetectEdges(forPageIDs: ids) }
                }
                .disabled(store.isDetectingEdges)
                .help("Find edges and straighten the selected pages")

                Button("Apply Selected to Originals…", systemImage: "doc.badge.arrow.up") {
                    onApply(selection)
                }
                .disabled(!canApply(selection))
                .help("Write the selected pages' changes into their original files")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.quaternary.opacity(0.4))
    }

    private var orderedSelection: [UUID] {
        store.state.pages.map(\.id).filter(selection.contains)
    }

    private var grid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(Array(store.state.pages.enumerated()), id: \.element.id) { index, page in
                        cell(page: page, index: index)
                    }
                }
                .padding(Self.gridPadding)
                // Only the slots animate; the dragged card tracks the cursor
                // directly, so it must not be part of this animation.
                .animation(.snappy(duration: 0.25), value: store.state.pages.map(\.id))
                .frame(maxWidth: .infinity, minHeight: 400, alignment: .top)
                .background(
                    // Clicking past the pages clears the selection.
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { selection.removeAll() }
                )
            }
            .onAppear {
                // Coming back from the editor, land on the page that was being
                // framed rather than at the top of a long folder.
                guard let page = returningFrom ?? selectionAnchor else { return }
                proxy.scrollTo(page, anchor: .center)
            }
            // A new size moves every page; the one under the cursor stays in
            // view.
            .onChange(of: zoom) {
                guard let page = cursorPage else { return }
                proxy.scrollTo(page, anchor: .center)
            }
            .onChange(of: cursor) { _, cursor in
                guard let cursor else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(cursor) }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
        }
    }

    private var mergeNumbers: [UUID: Int] { store.mergeNumbers }

    private func cell(page: Page, index: Int) -> some View {
        PageCell(
            page: page,
            number: index + 1,
            folder: store.folderURL!,
            outputRatio: store.state.outputRatio(for: page),
            isMissing: store.missingSources.contains(page.source),
            sourceRevision: store.sourceRevision,
            mergeNumber: page.mergeGroup.flatMap { mergeNumbers[$0] },
            scale: zoom
        )
        // The slot left behind stays visible as an outline, so it is obvious
        // where the page will land.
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
        // The double click is recognised alongside the single one rather than
        // instead of it: otherwise every plain click would wait out the
        // double-click interval before selecting anything.
        .onTapGesture(count: 2) { onOpen(page.id) }
        .simultaneousGesture(TapGesture().onEnded { click(page: page, at: index) })
        .contextMenu {
            Button(selectionApplies(to: page) ? "Crop First Selected…" : "Crop…") {
                onOpen(page.id)
            }
            Divider()
            Button(rotateTitle("Rotate Left", page: page)) {
                store.rotatePages(ids: targets(for: page), by: -90)
            }
            Button(rotateTitle("Rotate Right", page: page)) {
                store.rotatePages(ids: targets(for: page), by: 90)
            }
            Divider()
            Button(selectionApplies(to: page) ? "Auto-Straighten Selected" : "Auto-Straighten") {
                let ids = targets(for: page)
                Task { await store.redetectEdges(forPageIDs: ids) }
            }
            .disabled(store.isDetectingEdges || store.missingSources.contains(page.source))
            Button(selectionApplies(to: page) ? "Apply Selected to Originals…" : "Apply to Original…") {
                onApply(Set(targets(for: page)))
            }
            .disabled(!canApply(Set(targets(for: page))))
            Divider()
            Button(store.mergeTitle(for: targets(for: page))) {
                store.toggleMerge(pageIDs: targets(for: page))
            }
            Button(selectionApplies(to: page) ? "Duplicate \(selection.count) Pages" : "Duplicate Page") {
                store.duplicatePages(ids: targets(for: page))
            }
            Divider()
            Button("Move to Front") { store.movePage(id: page.id, toIndex: 0) }
            Button("Move to Back") {
                store.movePage(id: page.id, toIndex: store.state.pages.count - 1)
            }
            Divider()
            if store.missingSources.contains(page.source) {
                // Nothing to send anywhere: the file is already gone, and this
                // only forgets the page that was pointing at it.
                Button("Remove Page", role: .destructive) { store.removePage(id: page.id) }
            } else {
                Button(store.deletionTitle(for: targets(for: page)), role: .destructive) {
                    onToggleDeletion(targets(for: page))
                }
            }
        }
        .gesture(dragGesture(for: page))
    }

    // MARK: - Selecting

    /// Which pages an action should act on: the selection when the page
    /// belongs to it, otherwise just the page itself.
    private func targets(for page: Page) -> [UUID] {
        selectionApplies(to: page) ? store.state.pages.map(\.id).filter(selection.contains) : [page.id]
    }

    private func selectionApplies(to page: Page) -> Bool {
        selection.count > 1 && selection.contains(page.id)
    }

    private func canApply(_ ids: Set<UUID>) -> Bool {
        !OriginalsWriter.divide(store.state.pages, pageIDs: ids).isEmpty
    }

    private func rotateTitle(_ base: String, page: Page) -> String {
        selectionApplies(to: page) ? "\(base) (\(selection.count) pages)" : base
    }

    /// A click selects, the way it does in Finder; a double click opens the
    /// page for framing. Command and Shift build a selection for the batch
    /// actions.
    private func click(page: Page, at index: Int) {
        isFocused = true
        cursor = page.id
        let modifiers = NSEvent.modifierFlags
        if modifiers.contains(.command) {
            if selection.contains(page.id) { selection.remove(page.id) } else { selection.insert(page.id) }
            selectionAnchor = page.id
        } else if modifiers.contains(.shift), let anchor = selectionAnchor,
                  let from = store.state.pages.firstIndex(where: { $0.id == anchor }) {
            let range = from <= index ? from...index : index...from
            selection.formUnion(store.state.pages[range].map(\.id))
        } else {
            selection = [page.id]
            selectionAnchor = page.id
        }
    }

    // MARK: - Keyboard

    private var cursorPage: UUID? {
        let ids = store.state.pages.map(\.id)
        return [cursor, selectionAnchor].compactMap { $0 }.first(where: ids.contains) ?? ids.first
    }

    /// How many cells a row holds, worked out the way an adaptive grid item
    /// lays them out — the frames of cells scrolled out of view are stale.
    private var columnCount: Int {
        let available = gridWidth - 2 * Self.gridPadding
        return max(1, Int((available + Self.cellSpacing) / (cellMinimum + Self.cellSpacing)))
    }

    /// Moves the cursor one page, or one row. Without Shift the page under it
    /// becomes the selection and the new anchor; with Shift the selection is
    /// the run from the anchor to the cursor.
    private func move(_ key: KeyEquivalent, extending: Bool) -> Bool {
        let ids = store.state.pages.map(\.id)
        guard let current = cursorPage, let index = ids.firstIndex(of: current) else { return false }
        let target: Int
        switch key {
        case .leftArrow: target = index - 1
        case .rightArrow: target = index + 1
        case .upArrow: target = index - columnCount
        case .downArrow:
            // Off the end of a short last row lands on the last page, as long
            // as there is a row below to land in.
            let lastRow = (ids.count - 1) / columnCount
            target = index / columnCount < lastRow ? min(index + columnCount, ids.count - 1) : index
        default: return false
        }
        guard ids.indices.contains(target) else { return true }
        let page = ids[target]
        cursor = page
        if extending, let anchor = selectionAnchor, let from = ids.firstIndex(of: anchor) {
            selection = Set(ids[min(from, target)...max(from, target)])
        } else {
            selection = [page]
            selectionAnchor = page
        }
        return true
    }

    @ViewBuilder
    private var floatingCard: some View {
        if let drag,
           let index = store.state.pages.firstIndex(where: { $0.id == drag.pageID }) {
            PageCell(
                page: store.state.pages[index],
                number: index + 1,
                folder: store.folderURL!,
                outputRatio: store.state.outputRatio(for: store.state.pages[index]),
                isMissing: store.missingSources.contains(store.state.pages[index].source),
                sourceRevision: store.sourceRevision,
                scale: zoom
            )
            .frame(width: drag.size.width, height: drag.size.height)
            .scaleEffect(1.04)
            .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
            .position(drag.point)
            .allowsHitTesting(false)
        }
    }

    // MARK: - Dragging

    struct DragState {
        let pageID: UUID
        /// Where the pointer grabbed the card, relative to its center.
        let grabOffset: CGSize
        let size: CGSize
        var point: CGPoint
    }

    private func dragGesture(for page: Page) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.boardSpace))
            .onChanged { value in
                var current: DragState
                if let drag, drag.pageID == page.id {
                    current = drag
                } else {
                    guard let frame = cellFrames[page.id] else { return }
                    current = DragState(
                        pageID: page.id,
                        grabOffset: CGSize(
                            width: value.startLocation.x - frame.midX,
                            height: value.startLocation.y - frame.midY
                        ),
                        size: frame.size,
                        point: CGPoint(x: frame.midX, y: frame.midY)
                    )
                }
                current.point = CGPoint(
                    x: value.location.x - current.grabOffset.width,
                    y: value.location.y - current.grabOffset.height
                )
                drag = current
                reorderIfNeeded(for: current)
            }
            .onEnded { _ in
                drag = nil
            }
    }

    /// Moves the dragged page into the slot its card currently hovers over,
    /// which makes the neighbours slide aside to open a gap.
    private func reorderIfNeeded(for drag: DragState) {
        guard let currentIndex = store.state.pages.firstIndex(where: { $0.id == drag.pageID }),
              let target = nearestSlot(to: drag.point),
              target != currentIndex
        else { return }
        store.movePage(id: drag.pageID, toIndex: target)
    }

    private func nearestSlot(to point: CGPoint) -> Int? {
        var best: (index: Int, distance: CGFloat)?
        for (index, page) in store.state.pages.enumerated() {
            guard let frame = cellFrames[page.id] else { continue }
            let dx = frame.midX - point.x
            let dy = frame.midY - point.y
            let distance = dx * dx + dy * dy
            if best == nil || distance < best!.distance {
                best = (index, distance)
            }
        }
        return best?.index
    }
}
