import SwiftUI

/// Everything shown for an open folder: the grid of pages, or — once a page is
/// picked — the crop editor in its place.
///
/// Framing used to happen in a sheet. Keeping it in the window means the
/// document stays visible while a page is being framed, and the toolbar's
/// controls (the format menu above all) stay reachable instead
/// of being blocked by a modal.
struct WorkspaceView: View {
    @Bindable var store: DocumentStore

    @State private var editingPageID: UUID?
    @State private var selection: Set<UUID> = []
    @State private var selectionAnchor: UUID?
    @State private var isEditingCustomRatio = false
    @State private var applyRequest: ApplyRequest?
    /// Steps into `PagesGridView.zoomScales`; kept across windows and launches,
    /// since how large one likes the pages is not about any one folder.
    @AppStorage("gridZoomStep") private var gridZoomStep = 2
    /// Every page opens fitted.
    @State private var editorZoom: CGFloat = 1
    /// The page the editor was showing when it closed, where the grid's
    /// keyboard cursor picks up.
    @State private var lastEditedPage: UUID?

    private struct ApplyRequest: Identifiable {
        let id = UUID()
        let pageIDs: Set<UUID>?
    }

    /// The page being framed, if it is still part of the document — a page can
    /// disappear underneath the editor when its file turns out to be gone.
    private var editedPage: UUID? {
        guard let editingPageID,
              store.state.pages.contains(where: { $0.id == editingPageID }) else { return nil }
        return editingPageID
    }

    var body: some View {
        VStack(spacing: 0) {
            if !store.missingSources.isEmpty {
                missingBanner
                Divider()
            }
            if editedPage != nil {
                // The state itself is handed over, not a binding wrapping the
                // unwrapped copy: a keyboard shortcut fires the action it was
                // registered with, and a captured page id would keep sending
                // the arrows back to whichever page the editor opened on.
                PageEditorView(
                    store: store, pageID: $editingPageID, onClose: { close() },
                    zoom: $editorZoom,
                    selection: $selection,
                    selectionAnchor: $selectionAnchor,
                    targets: actionTargets
                )
                    .transition(.opacity)
            } else {
                PagesGridView(
                    store: store,
                    selection: $selection,
                    selectionAnchor: $selectionAnchor,
                    onOpen: { open($0) },
                    onToggleDeletion: { toggleDeletion($0) },
                    onApply: { confirmApply(pageIDs: $0) },
                    returningFrom: lastEditedPage,
                    zoom: PagesGridView.zoomScales[min(max(gridZoomStep, 0), PagesGridView.zoomScales.count - 1)]
                )
                .transition(.opacity)
            }
        }
        .disabled(store.isExporting || store.isLoading)
        // However the editor got to a page, a page outside the selection
        // becomes it: shortcuts must never act on pages nobody can see picked.
        .onChange(of: editingPageID) { _, id in
            guard let id, !selection.contains(id) else { return }
            selection = [id]
            selectionAnchor = id
        }
        .navigationTitle(store.folderName)
        .toolbar { toolbarContent }
        // What the Page menu acts on while this window is in front. Scene-
        // scoped for the same reason the store is: a grid of pages may never
        // give anything inside it keyboard focus.
        .focusedSceneValue(\.pageActions, PageActions(
            hasTargets: !actionTargets.isEmpty,
            deleteTitle: store.deletionTitle(for: actionTargets),
            rotate: { store.rotatePages(ids: actionTargets, by: $0) },
            toggleDeletion: { toggleDeletion(actionTargets) },
            partCount: editedPage.flatMap { id in
                store.state.pages.first(where: { $0.id == id }).map { $0.composition?.partCount ?? 1 }
            },
            setPartCount: { count in
                if let editedPage { store.setPartCount(count, forPageID: editedPage) }
            },
            canCycleParts: editedPage.flatMap { id in
                store.state.pages.first(where: { $0.id == id })?.composition?.regions.count
            }.map { $0 > 1 } ?? false,
            cyclePartOrder: {
                if let editedPage { store.cyclePartOrder(forPageID: editedPage) }
            },
            selectAllTitle: editedPage == nil ? "Select All Pages" : "Frame Whole Page",
            canSelectAll: editedPage.map { id in
                store.state.pages.first(where: { $0.id == id })?.composition == nil
            } ?? !store.state.pages.isEmpty,
            selectAll: {
                if let editedPage {
                    store.frameWholePage(forPageID: editedPage)
                } else {
                    selection = Set(store.state.pages.map(\.id))
                }
            },
            duplicateTitle: actionTargets.count > 1 ? "Duplicate \(actionTargets.count) Pages" : "Duplicate Page",
            duplicate: { duplicate(actionTargets) },
            canLevel: !store.isLevelling && store.canLevel(pageIDs: actionTargets),
            level: {
                let ids = actionTargets
                Task { await store.levelByText(forPageIDs: ids) }
            },
            canZoomIn: editedPage == nil
                ? gridZoomStep < PagesGridView.zoomScales.count - 1
                : editorZoom < PageEditorView.zoomRange.upperBound,
            canZoomOut: editedPage == nil ? gridZoomStep > 0 : editorZoom > PageEditorView.zoomRange.lowerBound,
            zoom: { zoom(by: $0) },
            mergeTitle: store.mergeTitle(for: actionTargets),
            merge: { store.toggleMerge(pageIDs: actionTargets) }
        ))
        .sheet(isPresented: $isEditingCustomRatio) {
            CustomRatioSheet(current: commonFormat) { ratio in
                store.setAspectRatio(ratio, forPageIDs: actionTargets)
            }
        }
        .sheet(item: $applyRequest) { request in
            ApplyToOriginalsSheet(store: store, pageIDs: request.pageIDs)
        }
        .sheet(isPresented: $store.isPresentingExport) {
            ExportSheet(store: store)
        }
        .overlay {
            if store.isExporting {
                ProgressView(store.isApplying ? "Applying…" : "Exporting…")
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            } else if let result = store.lastApplyResult {
                AppliedBadge(result: result) {
                    withAnimation(.easeOut(duration: 0.3)) { store.clearLastApplyResult() }
                }
                .transition(.opacity)
            }
        }
    }

    /// The copies take over: the editor moves on to the copy, which is the
    /// page about to be framed differently, and the grid selects them.
    private func duplicate(_ ids: [UUID]) {
        let copies = store.duplicatePages(ids: ids)
        if editingPageID != nil {
            editingPageID = copies.first
            selection = Set(copies)
            selectionAnchor = copies.first
        } else if !copies.isEmpty {
            selection = Set(copies)
            selectionAnchor = copies.last
        }
    }

    /// A page opened from inside a selection keeps the selection, so what
    /// was picked in the grid can be gone through and acted on in the
    /// editor; any other page becomes the selection.
    private func open(_ id: UUID) {
        editorZoom = 1
        if !(selection.count > 1 && selection.contains(id)) {
            selection = [id]
            selectionAnchor = id
        }
        withAnimation(.snappy(duration: 0.18)) { editingPageID = id }
    }

    // MARK: - Zoom

    /// ⌘+ and ⌘− mean the pages in the grid and the page in the editor: a
    /// step through the grid's sizes, or half as large again in the editor.
    /// Nil goes back to the usual size (⌘0).
    private func zoom(by step: Int?) {
        if editedPage == nil {
            let last = PagesGridView.zoomScales.count - 1
            withAnimation(.snappy(duration: 0.2)) {
                gridZoomStep = step.map { min(max(gridZoomStep + $0, 0), last) } ?? 2
            }
        } else {
            let range = PageEditorView.zoomRange
            let next: CGFloat = if let step { editorZoom * pow(1.5, CGFloat(step)) } else { 1 }
            // Close enough to fitted is fitted, or ⌘− would stop a hair short.
            editorZoom = next < 1.05 ? 1 : min(max(next, range.lowerBound), range.upperBound)
        }
    }

    private func close() {
        if let editingPageID {
            lastEditedPage = editingPageID
            if !(selection.count > 1 && selection.contains(editingPageID)) {
                selection = [editingPageID]
                selectionAnchor = editingPageID
            }
        }
        withAnimation(.snappy(duration: 0.18)) { editingPageID = nil }
    }

    private func confirmApply(pageIDs: Set<UUID>? = nil) {
        applyRequest = ApplyRequest(pageIDs: pageIDs)
    }

    // MARK: - Acting on pages

    /// What a keyboard shortcut means by "this page": the ones picked out —
    /// in the grid, or with Shift in the editor — or, in the editor, the page
    /// being framed when it is not among them.
    private var actionTargets: [UUID] {
        let selected = store.state.pages.map(\.id).filter(selection.contains)
        if let editedPage, !(selected.count > 1 && selected.contains(editedPage)) { return [editedPage] }
        return selected
    }

    /// The format the target pages share, to start the custom sheet from.
    private var commonFormat: AspectRatio? {
        let formats = store.state.pages.filter { actionTargets.contains($0.id) }.compactMap(\.aspectRatio)
        return formats.first
    }

    /// Marking the page being framed moves the editor on to the next page,
    /// the way deleting one would: a run of unwanted scans is gone through
    /// with ⌘⌫ alone. Taking a mark back stays where it is.
    private func toggleDeletion(_ ids: [UUID]) {
        let marked = store.toggleDeletion(pageIDs: ids)
        guard marked, editedPage != nil else { return }
        // On past the last of the pages just marked, or back before the first
        // when they ran to the end.
        let pages = store.state.pages.map(\.id)
        let indices = pages.indices.filter { ids.contains(pages[$0]) }
        guard let first = indices.first, let last = indices.last else { return }
        let next = last + 1 < pages.count ? last + 1 : first - 1
        guard pages.indices.contains(next) else { return }
        editingPageID = pages[next]
        selection = [pages[next]]
        selectionAnchor = pages[next]
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .status) {
            Group {
                if store.isDetectingEdges {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Finding edges…")
                    }
                } else {
                    Text(store.state.pages.count == 1 ? "1 page" : "\(store.state.pages.count) pages")
                        .monospacedDigit()
                }
            }
            // The toolbar draws its own capsule tight around the content;
            // without this the text sits flush against it.
            .padding(.horizontal, 8)
            .foregroundStyle(.secondary)
        }
        ToolbarItem {
            Button("Auto-Straighten All", systemImage: "wand.and.rays") {
                Task { await store.redetectEdgesOnAllPages() }
            }
            .disabled(store.state.pages.isEmpty || store.isDetectingEdges || store.isExporting || store.isLoading)
            .help("Find edges and straighten all pages; review before applying to originals")
        }
        ToolbarItem {
            AspectRatioMenu(store: store, targets: actionTargets, isEditingCustom: $isEditingCustomRatio)
                .disabled(store.isExporting)
        }
        ToolbarItem {
            Button("Save", systemImage: "square.and.arrow.down") {
                store.saveDocument()
            }
            .disabled(!store.canSave)
            .help(store.hasDocument
                ? "Save changes to the document (⌘S)"
                : "Write this folder's pages and crops to a document (⌘S)")
        }
        ToolbarItem {
            Button("Apply…", systemImage: "checkmark.circle") {
                confirmApply()
            }
            .labelStyle(.titleAndIcon)
            .disabled(!hasEdits || store.isDetectingEdges || store.isExporting || store.isLoading)
            .help("Apply all changes to the original files, including combined parts")
        }
        ToolbarItem {
            Button("Export…", systemImage: "square.and.arrow.up") {
                store.isPresentingExport = true
            }
            .disabled(store.state.pages.isEmpty || store.isExporting)
            .help("Export the pages to a PDF or to files (⌘E)")
        }
        ToolbarItem {
            Menu {
                Toggle("Straighten Photographed Documents", isOn: Binding(
                    get: { store.state.straightenByDefault },
                    set: { store.setStraightenByDefault($0) }
                ))
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            .disabled(store.state.pages.isEmpty || store.isExporting)
            .help("More options")
        }
        ToolbarItem {
            Button("Open Folder…", systemImage: "folder") {
                store.isPickingFolder = true
            }
            .disabled(store.isExporting)
            .help("Open another folder of scans (⌘O)")
        }
    }

    private var missingBanner: some View {
        HStack {
            Label(
                "\(missingPageCount) page(s) can't find their file. Their edits are kept in case the folder is still syncing.",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.callout)
            Spacer()
            Button("Remove Them") { store.removeMissingPages() }
                .help("Forget the pages whose files are gone")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.orange.opacity(0.15))
    }

    private var missingPageCount: Int {
        store.state.pages.filter { store.missingSources.contains($0.source) }.count
    }

    /// Whether applying would do anything — asked of the writer, which counts
    /// a fine turn and a set of corners as edits too, and knows that a page
    /// sharing a scan has work to do even when it was never framed itself.
    private var hasEdits: Bool { store.hasEditsToApply }
}

/// What the progress turns into once an apply has gone through: a checkmark
/// that says so and goes away by itself. An alert here had to be dismissed
/// after every apply, which is a click spent on being told what was asked for.
private struct AppliedBadge: View {
    let result: OriginalsWriter.Result
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 34))
                .foregroundStyle(.green)
            Text("Applied")
                .font(.headline)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
        }
        .padding(24)
        .frame(minWidth: 140, maxWidth: 360)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .allowsHitTesting(false)
        .task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            onDone()
        }
    }

    /// Only what the user did not ask for by name: files that appeared because
    /// two pages were framed on one scan, and where the untouched copies went.
    private var detail: String? {
        var lines: [String] = []
        if let files = Self.files(result.createdFiles, named: "New files", counted: "new files") {
            lines.append(files)
        }
        if let files = Self.files(result.merged.map(\.file), named: "New PDF", counted: "new PDFs") {
            lines.append(files)
        }
        if let files = Self.files(result.trashedFiles, named: "Moved to Trash", counted: "files moved to Trash") {
            lines.append(files)
        }
        if result.cutPages > 0 {
            lines.append(result.cutPages == 1 ? "1 page cut from its PDF" : "\(result.cutPages) pages cut from PDFs")
        }
        if result.backupFolder != nil {
            lines.append("Copies in \(OriginalsWriter.backupFolderName)")
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// A couple of files are named; more are counted — an apply over a whole
    /// folder would otherwise list it, and run the badge off the screen.
    private static func files(_ names: [String], named label: String, counted noun: String) -> String? {
        switch names.count {
        case 0: nil
        case 1, 2: "\(label): \(names.joined(separator: ", "))"
        default: "\(names.count) \(noun)"
        }
    }
}
