import SwiftUI

/// Everything shown for an open folder: the grid of pages, or — once a page is
/// opened — the crop editor in its place.
///
/// Framing happens in the window rather than in a sheet: the document stays
/// visible while a page is being framed, and the toolbar's controls (the format
/// menu above all) stay reachable instead of being blocked by a modal.
struct WorkspaceView: View {
    @Bindable var store: DocumentStore

    @State private var selection = PageSelection()
    /// Whether the editor is up. The page in it is the selection's cursor, so
    /// that moving the one and moving the other are the same thing.
    @State private var isEditing = false
    @State private var isEditingCustomRatio = false
    @State private var applyRequest: ApplyRequest?
    /// Steps into `PagesGridView.zoomScales`; kept across windows and launches,
    /// since how large one likes the pages is not about any one folder.
    @AppStorage("gridZoomStep") private var gridZoomStep = PagesGridView.usualZoomStep
    /// Every page opens fitted.
    @State private var editorZoom: CGFloat = 1

    private struct ApplyRequest: Identifiable {
        let id = UUID()
        let pageIDs: Set<UUID>?
    }

    private var order: [UUID] { store.state.pages.map(\.id) }

    /// The page being framed, if it is still part of the document — a page can
    /// disappear underneath the editor when an apply takes it away.
    private var editedPage: Page? {
        guard isEditing, let id = selection.cursor else { return nil }
        return store.state.page(id)
    }

    /// What a menu command, a shortcut or the toolbar means by "this page": the
    /// ones picked out, or in the editor the page being framed when it is not
    /// among them.
    private var targets: [UUID] {
        if let editedPage { return selection.targets(for: editedPage.id, in: order) }
        return order.filter(selection.contains)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !store.missingSources.isEmpty {
                MissingPagesBanner(store: store)
                Divider()
            }
            if let editedPage {
                PageEditorView(
                    store: store, page: editedPage, targets: targets,
                    selection: $selection, zoom: $editorZoom, onClose: close
                )
                .transition(.opacity)
            } else {
                PagesGridView(
                    store: store, selection: $selection,
                    onOpen: open, onToggleDeletion: toggleDeletion, onApply: { confirmApply(pageIDs: $0) },
                    zoom: PagesGridView.zoomScales[gridStep]
                )
                .transition(.opacity)
            }
        }
        .onChange(of: order) { _, order in
            selection.keep(only: order)
            // The page in the editor went with an apply: back to the grid, for
            // good, or the next page clicked there would open by itself.
            if selection.cursor == nil { isEditing = false }
        }
        .navigationTitle(store.folderName)
        .toolbar {
            WorkspaceToolbar(
                store: store, targets: targets,
                isEditingCustomRatio: $isEditingCustomRatio, onApply: { confirmApply() }
            )
        }
        // What the Page menu acts on while this window is in front. Scene-
        // scoped for the same reason the store is: a grid of pages may never
        // give anything inside it keyboard focus.
        .focusedSceneValue(\.pageActions, pageActions)
        .sheet(isPresented: $isEditingCustomRatio) {
            CustomRatioSheet(current: commonFormat) { store.setAspectRatio($0, forPageIDs: targets) }
        }
        .sheet(item: $applyRequest) { request in
            ApplyToOriginalsSheet(store: store, pageIDs: request.pageIDs)
        }
        .sheet(isPresented: $store.isPresentingExport) {
            ExportSheet(store: store)
        }
        .overlay {
            if let result = store.lastApplyResult, !store.isBusy {
                AppliedBadge(result: result) {
                    withAnimation(.easeOut(duration: 0.3)) { store.clearLastApplyResult() }
                }
                .transition(.opacity)
            }
        }
    }

    /// The format the target pages share, to start the custom sheet from.
    private var commonFormat: AspectRatio? {
        store.state.pages.first { targets.contains($0.id) && $0.aspectRatio != nil }?.aspectRatio
    }

    // MARK: - Moving between the grid and the editor

    private func open(_ id: UUID) {
        editorZoom = 1
        selection.show(id)
        withAnimation(.snappy(duration: 0.18)) { isEditing = true }
    }

    private func close() {
        withAnimation(.snappy(duration: 0.18)) { isEditing = false }
    }

    // MARK: - Zoom

    /// The stored step, whatever a past version left there.
    private var gridStep: Int { min(max(gridZoomStep, 0), PagesGridView.zoomScales.count - 1) }

    /// ⌘+ and ⌘− mean the pages in the grid and the page in the editor: a
    /// step through the grid's sizes, or half as large again in the editor.
    /// Nil goes back to the usual size (⌘0).
    private func zoom(by step: Int?) {
        if editedPage == nil {
            let last = PagesGridView.zoomScales.count - 1
            withAnimation(.snappy(duration: 0.2)) {
                gridZoomStep = step.map { min(max(gridStep + $0, 0), last) } ?? PagesGridView.usualZoomStep
            }
        } else {
            let range = PageEditorView.zoomRange
            let next: CGFloat = if let step { editorZoom * pow(1.5, CGFloat(step)) } else { 1 }
            // Close enough to fitted is fitted, or ⌘− would stop a hair short.
            editorZoom = next < 1.05 ? 1 : min(max(next, range.lowerBound), range.upperBound)
        }
    }

    // MARK: - Acting on pages

    private var pageActions: PageActions {
        let targets = targets
        let page = editedPage
        let zoomRange = PageEditorView.zoomRange
        return PageActions(
            hasTargets: !targets.isEmpty,
            deleteTitle: store.deletionTitle(for: targets),
            rotate: { store.rotatePages(ids: targets, by: $0) },
            toggleDeletion: { toggleDeletion(targets) },
            partCount: page.map { $0.composition?.partCount ?? 1 },
            setPartCount: { count in
                if let page { store.setPartCount(count, forPageID: page.id) }
            },
            canCycleParts: (page?.composition?.regions.count ?? 0) > 1,
            cyclePartOrder: {
                if let page { store.cyclePartOrder(forPageID: page.id) }
            },
            selectAllTitle: page == nil ? "Select All Pages" : "Frame Whole Page",
            canSelectAll: page.map { $0.composition == nil } ?? !order.isEmpty,
            selectAll: {
                if let page {
                    store.frameWholePage(forPageID: page.id)
                } else {
                    selection.selectAll(of: order)
                }
            },
            duplicateTitle: targets.count > 1 ? "Duplicate \(targets.count) Pages" : "Duplicate Page",
            // The copies take over: the editor moves on to the copy, which is
            // the page about to be framed differently, and the grid selects
            // them.
            duplicate: { selection.select(store.duplicatePages(ids: targets)) },
            canLevel: store.canLevel(pageIDs: targets),
            level: { Task { await store.levelByText(forPageIDs: targets) } },
            canZoomIn: page == nil
                ? gridStep < PagesGridView.zoomScales.count - 1
                : editorZoom < zoomRange.upperBound,
            canZoomOut: page == nil ? gridStep > 0 : editorZoom > zoomRange.lowerBound,
            zoom: zoom(by:),
            mergeTitle: store.mergeTitle(for: targets),
            merge: { store.toggleMerge(pageIDs: targets) }
        )
    }

    private func confirmApply(pageIDs: Set<UUID>? = nil) {
        applyRequest = ApplyRequest(pageIDs: pageIDs)
    }

    /// Marking the page being framed moves the editor on to the next page,
    /// the way deleting one would: a run of unwanted scans is gone through
    /// with ⌘⌫ alone. Taking a mark back stays where it is.
    private func toggleDeletion(_ ids: [UUID]) {
        let marked = store.toggleDeletion(pageIDs: ids)
        guard marked, editedPage != nil else { return }
        // On past the last of the pages just marked, or back before the first
        // when they ran to the end.
        let order = order
        let indices = order.indices.filter { ids.contains(order[$0]) }
        guard let first = indices.first, let last = indices.last else { return }
        let next = last + 1 < order.count ? last + 1 : first - 1
        guard order.indices.contains(next) else { return }
        selection.select(order[next])
    }
}

/// Says that some pages have lost their files, and offers to let them go.
private struct MissingPagesBanner: View {
    let store: DocumentStore

    private var count: Int {
        store.state.pages.filter { store.missingSources.contains($0.source) }.count
    }

    var body: some View {
        HStack {
            Label(
                "\(count.counted("page")) can't find the scan behind \(count == 1 ? "it" : "them"). "
                    + "The edits are kept in case the folder is still syncing.",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.callout)
            Spacer()
            Button(count == 1 ? "Remove It" : "Remove Them") { store.forgetMissingPages() }
                .help("Forget the pages whose files are gone")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.orange.opacity(0.15))
    }
}
