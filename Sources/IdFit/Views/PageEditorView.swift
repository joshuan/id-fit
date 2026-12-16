import SwiftUI
import AppKit

/// Framing one page, in the main window and in place of the grid: a bar of
/// controls on top, the page itself on a dark canvas, and the rest of the
/// document as a filmstrip along the bottom.
///
/// Everything here works in the page's *rotated* space — what the export will
/// look like — and crops are converted back to source space on the way out.
struct PageEditorView: View {
    let store: DocumentStore
    /// The page being framed. Writing to it moves the editor along, which is
    /// how the arrows and the filmstrip navigate.
    @Binding var pageID: UUID?
    /// Back to the grid.
    let onClose: () -> Void
    /// How far the page is blown up past fitting the canvas — ⌘+ and ⌘−,
    /// the mouse wheel, a pinch. Past 1 it scrolls.
    @Binding var zoom: CGFloat
    /// The window's selection, shared with the grid: Shift with the arrows or
    /// a click in the filmstrip stretches it from the anchor, as in the grid.
    @Binding var selection: Set<UUID>
    @Binding var selectionAnchor: UUID?
    /// What the rotate and level buttons act on — the selection when the page
    /// shown is part of it, otherwise that page.
    let targets: [UUID]

    static let zoomRange: ClosedRange<CGFloat> = 1...4

    @State private var scrollPosition = ScrollPosition()
    @State private var scrollOffset: CGPoint = .zero
    @State private var viewport: CGSize = .zero
    /// Where the pointer was when the wheel or a pinch changed the zoom, so
    /// that spot stays under it; a zoom from the menu keeps the middle still.
    @State private var zoomAnchor: CGPoint?

    @State private var preview: CGImage?
    @State private var ordering = PartOrdering()
    /// Which pieces of guidance have already been said, kept where every window
    /// reads the same answer.
    @AppStorage(EditorHint.storageKey) private var readHints = ""

    private var index: Int? {
        guard let pageID else { return nil }
        return store.state.pages.firstIndex { $0.id == pageID }
    }

    private var page: Page? {
        index.map { store.state.pages[$0] }
    }

    /// Source size as seen after rotation.
    private var displayedSize: CGSize? {
        guard let page, let size = store.sourceSizes[page.source] else { return nil }
        return page.rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width)
    }

    private var hasRatio: Bool { page?.outputRatio != nil }
    private var isStraightened: Bool { page?.quad != nil }
    private var isComposed: Bool { page?.composition != nil }

    var body: some View {
        VStack(spacing: 0) {
            controlBar
            Divider()
            if isComposed {
                compositionBar
                Divider()
            }
            canvas
            Divider()
            if page != nil, !isStraightened, !isComposed {
                tiltBar
                Divider()
            }
            PageFilmstrip(store: store, currentID: $pageID, onSelect: { go(to: $0, extending: $1) }, selection: selection)
        }
        .task(id: page.map { PagePreviewKey($0, sourceRevision: store.sourceRevision) }) { await loadPreview() }
        .background {
            PartOrderKeyMonitor(
                enabled: isComposed && !store.isLoading && !store.isExporting,
                onPress: { ordering.begin() },
                onRelease: {
                    if ordering.end(), let page { store.cyclePartOrder(forPageID: page.id) }
                },
                onCancel: { ordering = PartOrdering() }
            )
        }
        .onChange(of: pageID) { ordering = PartOrdering() }
        .onChange(of: page?.composition?.partCount) { ordering = PartOrdering() }
        .onChange(of: page?.composition?.regions.count) { ordering = PartOrdering() }
    }

    // MARK: - Controls

    private var controlBar: some View {
        HStack(spacing: 12) {
            Button {
                onClose()
            } label: {
                Label("All Pages", systemImage: "square.grid.2x2")
            }
            .help("Back to all pages, keeping this page's edits")

            Divider().frame(height: 20)

            pageStepper

            Spacer(minLength: 12)

            Button {
                store.rotatePages(ids: targets, by: -90)
            } label: {
                Label("Rotate Left", systemImage: "rotate.left").labelStyle(.iconOnly)
            }
            .keyboardShortcut("[", modifiers: .command)
            .help(targets.count > 1 ? "Rotate the \(targets.count) selected pages left (⌘L or ⌘[)" : "Rotate left (⌘L or ⌘[)")

            Button {
                store.rotatePages(ids: targets, by: 90)
            } label: {
                Label("Rotate Right", systemImage: "rotate.right").labelStyle(.iconOnly)
            }
            .keyboardShortcut("]", modifiers: .command)
            .help(targets.count > 1 ? "Rotate the \(targets.count) selected pages right (⌘R or ⌘])" : "Rotate right (⌘R or ⌘])")

            Divider().frame(height: 20)

            Toggle(isOn: Binding(
                get: { isStraightened },
                set: { _ in if let page { store.toggleStraightening(forPageID: page.id) } }
            )) {
                Label("Straighten", systemImage: "skew")
            }
            .toggleStyle(.button)
            .disabled(isComposed)
            .help("Map the document's four corners onto a true rectangle")

            Button("Auto-Straighten", systemImage: "wand.and.rays") {
                if let page {
                    Task { await store.redetectEdges(forPageIDs: [page.id]) }
                }
            }
            .disabled(store.isDetectingEdges)
            .help("Find and straighten up to four parts in this scan")

            Button {
                if let page { store.resetPage(forPageID: page.id) }
            } label: {
                Label("Reset Page", systemImage: "arrow.uturn.backward").labelStyle(.iconOnly)
            }
            .keyboardShortcut(.cancelAction)
            .help("Clear this page's crop, straightening and rotation; keep the original untouched (Esc)")

            Menu {
                Picker("Number of Parts", selection: Binding(
                    get: { page?.composition?.partCount ?? 1 },
                    set: { count in
                        if let page { store.setPartCount(count, forPageID: page.id) }
                    }
                )) {
                    ForEach(1...4, id: \.self) { count in
                        Text(count == 1 ? "1 Part" : "\(count) Parts").tag(count)
                    }
                }
                Button("Cycle Part Order") {
                    if let page { store.cyclePartOrder(forPageID: page.id) }
                }
                .disabled((page?.composition?.regions.count ?? 0) < 2)

                Divider()

                Button("Reset Crop") {
                    if let page { store.resetCrop(forPageID: page.id) }
                }
                .disabled(isComposed || isStraightened || (!hasRatio && page?.crop == nil))

                Button(targets.count > 1 ? "Apply This Framing to \(targets.count - 1) Other Selected Pages" : "Apply This Framing to Selected Pages") {
                    if let page { store.applyCrop(fromPageID: page.id, toPageIDs: targets.filter { $0 != page.id }) }
                }
                .disabled(page?.crop == nil || isStraightened || targets.count < 2)
                .help("Frame the other selected pages the way this one is framed (select them with ⇧← ⇧→)")

                Button(targets.count > 1 ? "Use This Shape as Format for \(targets.count) Selected Pages" : "Use This Shape as Page Format") {
                    if let page { store.useFramingAsFormat(fromPageID: page.id, forPageIDs: targets) }
                }
                .disabled(page?.crop == nil || isStraightened)
                .help("Give the selected pages a format of the shape this page is framed with")

                Button(targets.count > 1 ? "Fit Whole Scans with White Margins" : "Fit Whole Scan with White Margins") {
                    store.fitWholeScanWithMargins(forPageIDs: targets)
                }
                .disabled(!hasRatio || isStraightened || isComposed || page?.tilt != 0)
                .help("Frame the whole scan in its format, adding white where the scan falls short. Drag the frame with ⌥ to move the margin to one side, or drag a corner or edge with ⌥ to reach past the scan.")

                Button(orientationButtonTitle) {
                    if let page { store.toggleCropOrientation(forPageID: page.id) }
                }
                .disabled(isComposed || !hasRatio || isStraightened)
                .help("Use this page's format the other way round")

                Divider()

                Button("Duplicate Page") {
                    if let page { pageID = store.duplicatePages(ids: [page.id]).first }
                }

                Divider()

                Button("Show Hints Again") { readHints = "" }
                    .disabled(readHints.isEmpty)
                    .help("Bring back the guidance shown under a page")
            } label: {
                Label("More", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More page options")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.bar)
    }

    private var compositionBar: some View {
        HStack(spacing: 12) {
            Text("\(page?.composition?.partCount ?? 2) Parts")
                .font(.callout.weight(.medium))
            Picker("Arrangement", selection: Binding(
                get: { page?.composition?.layout ?? .vertical },
                set: { layout in if let page { store.setPartLayout(layout, forPageID: page.id) } }
            )) {
                ForEach(PartComposition.Layout.allCases, id: \.self) { layout in
                    Text(layout.title).tag(layout)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 190)

            Text(compositionInstruction)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
            Button {
                if let page { store.cyclePartOrder(forPageID: page.id) }
            } label: {
                Label("Cycle Part Order", systemImage: "arrow.triangle.2.circlepath").labelStyle(.iconOnly)
            }
            .disabled((page?.composition?.regions.count ?? 0) < 2)
            .help("Cycle part order (C). Hold C and click parts to choose their order.")
            Button("Redraw Parts") {
                if let page { store.redrawParts(forPageID: page.id) }
            }
            .help("Clear the parts and draw them again")
            Button("Save JPG…", systemImage: "square.and.arrow.down") {
                if let page { Task { await store.runCombinedJPGExport(forPageID: page.id) } }
            }
            .disabled(page?.composition?.isComplete != true)
            .help("Save the combined parts as one JPG")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var compositionInstruction: String {
        guard let composition = page?.composition else { return "" }
        if ordering.isHeld {
            return ordering.nextSlot < composition.regions.count
                ? "Click part \(ordering.nextSlot + 1). Remaining numbers update automatically."
                : "Order set. Release C to finish."
        }
        if !composition.isComplete { return "Draw part \(composition.regions.count + 1) of \(composition.partCount)." }
        return "C: cycle order. Hold C and click parts to set their order."
    }

    private var pageStepper: some View {
        HStack(spacing: 10) {
            Button {
                step(by: -1)
            } label: {
                Label("Previous Page", systemImage: "chevron.left").labelStyle(.iconOnly)
            }
            .disabled((index ?? 0) <= 0)
            .keyboardShortcut(.leftArrow, modifiers: [])
            .help("Previous page (←, ⇧← to select it too)")

            VStack(spacing: 1) {
                Text("Page \((index ?? 0) + 1) of \(store.state.pages.count)")
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                if let page {
                    Text(page.source.displayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            // Fixed, so the arrows keep still as the file name changes.
            .frame(width: 190)

            Button {
                step(by: 1)
            } label: {
                Label("Next Page", systemImage: "chevron.right").labelStyle(.iconOnly)
            }
            .disabled((index ?? 0) >= store.state.pages.count - 1)
            .keyboardShortcut(.rightArrow, modifiers: [])
            .help("Next page (→, ⇧→ to select it too)")
        }
    }

    // MARK: - Tilt

    /// A strip of its own rather than another button in the bar above: this is
    /// a continuous adjustment, wants room to be dragged in, and should stay
    /// quiet until somebody looks for it.
    private var tiltBar: some View {
        HStack(spacing: 10) {
            Text("Tilt")
                .font(.caption)
                .foregroundStyle(.secondary)

            // The curve spends most of the travel near zero, where scans
            // actually lie, and the quantized angle is 0 across a small band
            // around the middle — which is the detent.
            Slider(value: tiltPosition, in: -1...1)
                .controlSize(.small)
                .frame(maxWidth: 420)

            TextField("Degrees", value: tiltDegrees, format: .number.precision(.fractionLength(1)))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 62)
            Text("°")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button {
                let ids = targets
                Task { await store.levelByText(forPageIDs: ids) }
            } label: {
                Label("Level by Text", systemImage: "text.alignleft").labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .disabled(store.isLevelling)
            .help(targets.count > 1
                ? "Turn the \(targets.count) selected pages so their lines of text run level (⌘T)"
                : "Turn the page so its lines of text run level (⌘T)")

            Button {
                if let page { store.setTilt(0, forPageID: page.id) }
            } label: {
                Label("Reset Tilt", systemImage: "arrow.counterclockwise").labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help("Straighten up (0°)")
            // Kept in the layout so the row does not twitch as the tilt
            // crosses zero.
            .opacity(page?.tilt == 0 ? 0 : 1)
            .disabled(page?.tilt == 0)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private var tiltPosition: Binding<Double> {
        Binding(
            get: { TiltGeometry.sliderPosition(forAngle: page?.tilt ?? 0) },
            set: { position in
                guard let page else { return }
                store.setTilt(TiltGeometry.angle(atSliderPosition: position), forPageID: page.id)
            }
        )
    }

    private var tiltDegrees: Binding<Double> {
        Binding(
            get: { page?.tilt ?? 0 },
            set: { degrees in
                guard let page else { return }
                store.setTilt(degrees, forPageID: page.id)
            }
        )
    }

    /// Names the shape the button would switch to, not the current one.
    private var orientationButtonTitle: String {
        guard let page, let ratio = page.outputRatio else {
            return "Flip Crop Orientation"
        }
        return ratio >= 1 ? "Make Crop Upright" : "Lay Crop Sideways"
    }

    /// The arrow buttons answer Shift-arrow as well — a menu key equivalent
    /// for an arrow does not tell them apart — so Shift is read off the event.
    private func step(by offset: Int) {
        let extending = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
        guard let index else { return }
        let target = index + offset
        guard store.state.pages.indices.contains(target) else { return }
        go(to: store.state.pages[target].id, extending: extending)
    }

    /// Shows a page. Without Shift it becomes the selection, as moving does
    /// in the grid; with Shift the selection runs from the anchor to it.
    private func go(to id: UUID, extending: Bool) {
        let ids = store.state.pages.map(\.id)
        if extending, let anchor = selectionAnchor ?? pageID,
           let from = ids.firstIndex(of: anchor), let to = ids.firstIndex(of: id) {
            selectionAnchor = anchor
            selection = Set(ids[min(from, to)...max(from, to)])
        } else {
            selection = [id]
            selectionAnchor = id
        }
        pageID = id
    }

    // MARK: - Canvas

    private var canvas: some View {
        ZStack {
            LinearGradient(
                colors: [Color(white: 0.18), Color(white: 0.10)],
                startPoint: .top,
                endPoint: .bottom
            )
            // The canvases fit the page to whatever room they are given, so
            // zooming is giving them more room — the crop, the corners and the
            // gestures all scale with it.
            GeometryReader { geometry in
                ScrollView([.horizontal, .vertical]) {
                    // The margins grow with the page, so zooming is a pure
                    // scale and the spot under the pointer stays put.
                    content
                        .padding(.trailing, 176 * zoom)
                        .padding(24 * zoom)
                        .frame(width: geometry.size.width * zoom, height: geometry.size.height * zoom)
                }
                .scrollPosition($scrollPosition)
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(zoom > 1 ? .automatic : .hidden)
                .onScrollGeometryChange(for: CGPoint.self) { $0.contentOffset } action: { _, offset in
                    scrollOffset = offset
                }
                .onAppear { viewport = geometry.size }
                .onChange(of: geometry.size) { _, size in viewport = size }
            }
            .background {
                CanvasZoomMonitor { factor, point in
                    zoomAnchor = point
                    zoom = min(max(zoom * factor, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
                }
            }
            .onChange(of: zoom) { old, new in keepAnchorStill(from: old, to: new) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) { hint }
        .overlay(alignment: .topTrailing) {
            if let page, let folder = store.folderURL {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Result")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    PageCell(page: page, number: 0, folder: folder,
                             outputRatio: page.outputRatio,
                             isMissing: store.missingSources.contains(page.source), layout: .result,
                             sourceRevision: store.sourceRevision)
                }
                .padding(10)
                .frame(width: 170)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .padding(12)
                .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .top) {
            VStack(spacing: 8) {
                if targets.count > 1 {
                    selectionCapsule
                }
                pageStatus
            }
            .padding(.top, 12)
            .allowsHitTesting(false)
        }
        .clipped()
        // The canvas is a dark surface whatever the system appearance, so
        // anything standing on it — the hint, a spinner, a missing-file
        // notice — has to be drawn for a dark background.
        .environment(\.colorScheme, .dark)
    }

    /// Several pages picked: the one shown is the one being framed, and this
    /// says which of it is everyone's — and how to get back to one page.
    private var selectionCapsule: some View {
        let position = targets.firstIndex(of: pageID ?? UUID()).map { $0 + 1 }
        return VStack(spacing: 2) {
            Label(
                position.map { "Page \($0) of \(targets.count) selected" } ?? "\(targets.count) pages selected",
                systemImage: "square.stack"
            )
            .font(.callout.weight(.medium))
            Text("⌘L ⌘R ⌘T ⌘D ⌘P ⌘⌫ act on all of them · framing is this page only · ← or → selects one")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1))
    }

    private var pageStatus: some View {
        Group {
            if page?.isDeleted == true {
                Label("Deleted when changes are applied — ⌘⌫ restores it", systemImage: "trash")
                    .font(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.red.opacity(0.85), in: Capsule())
                    .foregroundStyle(.white)
            } else if let group = page?.mergeGroup, let number = store.mergeNumbers[group] {
                Label("Combined into PDF \(number) when changes are applied — ⌘P takes it out", systemImage: "doc.on.doc")
                    .font(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(PageCell.mergeColor(number).opacity(0.9), in: Capsule())
                    .foregroundStyle(.white)
            }
        }
    }

    /// Scrolls so the spot under the pointer — or the middle — is where it
    /// was before the page grew or shrank around it.
    private func keepAnchorStill(from old: CGFloat, to new: CGFloat) {
        let anchor = zoomAnchor ?? CGPoint(x: viewport.width / 2, y: viewport.height / 2)
        zoomAnchor = nil
        guard old > 0 else { return }
        let ratio = new / old
        let x = (scrollOffset.x + anchor.x) * ratio - anchor.x
        let y = (scrollOffset.y + anchor.y) * ratio - anchor.y
        let target = CGPoint(
            x: min(max(x, 0), max(0, viewport.width * new - viewport.width)),
            y: min(max(y, 0), max(0, viewport.height * new - viewport.height))
        )
        scrollOffset = target
        // After the content has grown: scrolled now, the old size would clamp
        // the offset short of where it has to go.
        Task { @MainActor in scrollPosition.scrollTo(point: target) }
    }

    @ViewBuilder
    private var content: some View {
        if let page, let size = displayedSize, let preview {
            if let composition = page.composition {
                PartsCanvas(
                    image: preview, displayedSize: size,
                    regions: composition.regions.map { DocumentQuadGeometry.rotated($0, by: page.rotation) },
                    partCount: composition.partCount,
                    isChoosingOrder: ordering.isHeld,
                    onSelect: { part in
                        if let slot = ordering.select(part: part, count: composition.regions.count), let part {
                            store.movePart(at: part, to: slot, forPageID: page.id)
                        }
                    },
                    onAdd: { region in
                        store.addPart(DocumentQuadGeometry.rotated(region, by: -page.rotation), forPageID: page.id)
                    },
                    onChange: { index, region in
                        store.setPart(DocumentQuadGeometry.rotated(region, by: -page.rotation), at: index, forPageID: page.id)
                    }
                )
                .id(page.id)
            } else if let quad = page.quad {
                // Straightened: the four corners are what matters, and they
                // need not form a rectangle.
                QuadCanvas(
                    image: preview,
                    displayedSize: size,
                    quad: DocumentQuadGeometry.rotated(quad, by: page.rotation)
                ) { edited in
                    store.setQuad(
                        DocumentQuadGeometry.rotated(edited, by: -page.rotation),
                        forPageID: page.id
                    )
                }
            } else {
                CropCanvas(
                    image: preview,
                    displayedSize: size,
                    crop: page.crop.map { CropGeometry.rotated($0, by: page.rotation) },
                    // A quarter turn does not change which way a fine turn
                    // goes, so the same angle serves both spaces.
                    tilt: page.tilt,
                    outputRatio: page.outputRatio,
                    onChange: { edited in
                        store.setCrop(CropGeometry.rotated(edited, by: -page.rotation), forPageID: page.id)
                    },
                    onDraw: { drawn in
                        store.drawCrop(drawn, onPageID: page.id)
                    },
                    onDistort: { quad in
                        store.setQuad(
                            DocumentQuadGeometry.rotated(quad, by: -page.rotation),
                            forPageID: page.id
                        )
                    }
                )
            }
        } else if let page, store.missingSources.contains(page.source) {
            ContentUnavailableView(
                "File is missing",
                systemImage: "exclamationmark.triangle",
                description: Text("\(page.source.file) is not in the folder right now. Its crop is kept.")
            )
        } else {
            ProgressView()
        }
    }

    /// One line of guidance for whichever gesture this page is waiting for —
    /// until it has been read, which it only needs to be once.
    ///
    /// Nothing here answers to the pointer but the close button: the capsule
    /// stands over the middle of the bottom edge of the page, and a crop drawn
    /// from there must reach the canvas rather than the advice about drawing it.
    @ViewBuilder
    private var hint: some View {
        if let advice {
            HStack(spacing: 8) {
                Label(advice.text, systemImage: advice.icon)
                    .allowsHitTesting(false)

                Button {
                    markRead(advice)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Hide this hint for good")
            }
            .font(.callout)
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 8)
            .background { Capsule().fill(.regularMaterial).allowsHitTesting(false) }
            .padding(.bottom, 16)
            .transition(.opacity)
            // Long enough to be read, and then gone: guidance that returns on
            // every page is noise by the third one. It goes quiet on its own so
            // that dismissing it is not one more thing to do; *Show Hints
            // Again* is how it comes back.
            .task(id: advice) {
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled else { return }
                markRead(advice)
            }
        }
    }

    private var advice: EditorHint? {
        guard let page, preview != nil, !isComposed else { return nil }
        let read = EditorHint.read(from: readHints)
        if isStraightened { return read.contains(.straighten) ? nil : .straighten }
        if page.crop == nil { return read.contains(.drawCrop) ? nil : .drawCrop }
        // A framed page has two things to learn, one at a time; margins only
        // where there is a format for them to make up.
        let candidates: [EditorHint] = page.outputRatio != nil && page.tilt == 0
            ? [.perspective, .margins]
            : [.perspective]
        return candidates.first { !read.contains($0) }
    }

    private func markRead(_ hint: EditorHint) {
        withAnimation(.easeOut(duration: 0.2)) {
            readHints = EditorHint.marking(hint, readIn: readHints)
        }
    }

    private func loadPreview() async {
        preview = nil
        guard let page, let folder = store.folderURL else { return }
        guard let image = await ThumbnailProvider.shared.thumbnail(
            for: page.source, in: folder, maxPixel: 1600
        ) else { return }
        // Rotate once here rather than on every redraw.
        preview = page.rotation == 0 ? image : PageRenderer.rotate(image, by: page.rotation)
    }
}
