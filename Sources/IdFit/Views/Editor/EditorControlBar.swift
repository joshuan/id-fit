import AppKit
import SwiftUI

/// The bar over the page: the way back, the way along, and what can be done to
/// the page as a whole.
struct EditorControlBar: View {
    let store: DocumentStore
    let page: Page
    let targets: [UUID]
    @Binding var selection: PageSelection
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button("All Pages", systemImage: "square.grid.2x2", action: onClose)
                .help("Back to all pages, keeping this page's edits")

            Divider().frame(height: 20)

            pageStepper

            Spacer(minLength: 12)

            Button("Rotate Left", systemImage: "rotate.left") { store.rotatePages(ids: targets, by: -90) }
                .labelStyle(.iconOnly)
                .keyboardShortcut("[", modifiers: .command)
                .help(rotationHelp("left", keys: "⌘L or ⌘["))
            Button("Rotate Right", systemImage: "rotate.right") { store.rotatePages(ids: targets, by: 90) }
                .labelStyle(.iconOnly)
                .keyboardShortcut("]", modifiers: .command)
                .help(rotationHelp("right", keys: "⌘R or ⌘]"))

            Divider().frame(height: 20)

            Toggle(
                "Straighten", systemImage: "skew",
                isOn: Binding(
                    get: { page.quad != nil },
                    set: { _ in store.toggleStraightening(forPageID: page.id) }
                )
            )
            .toggleStyle(.button)
            .disabled(page.composition != nil)
            .help("Map the document's four corners onto a true rectangle")

            Button("Auto-Straighten", systemImage: "wand.and.rays") {
                Task { await store.redetectEdges(forPageIDs: [page.id]) }
            }
            .disabled(store.isDetectingEdges)
            .help("Find and straighten up to four parts in this scan")

            Button("Reset Page", systemImage: "arrow.uturn.backward") { store.resetPage(forPageID: page.id) }
                .labelStyle(.iconOnly)
                .keyboardShortcut(.cancelAction)
                .help("Clear this page's crop, straightening and rotation; keep the original untouched (Esc)")

            EditorMoreMenu(store: store, page: page, targets: targets, selection: $selection)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.bar)
    }

    private func rotationHelp(_ direction: String, keys: String) -> String {
        targets.count > 1
            ? "Rotate the \(targets.count) selected pages \(direction) (\(keys))"
            : "Rotate \(direction) (\(keys))"
    }

    // MARK: - Along the document

    private var order: [UUID] { store.state.pages.map(\.id) }
    private var index: Int { order.firstIndex(of: page.id) ?? 0 }

    private var pageStepper: some View {
        HStack(spacing: 10) {
            Button("Previous Page", systemImage: "chevron.left") { step(by: -1) }
                .labelStyle(.iconOnly)
                .disabled(index == 0)
                .keyboardShortcut(.leftArrow, modifiers: [])
                .help("Previous page (←, ⇧← to select it too)")

            VStack(spacing: 1) {
                Text("Page \(index + 1) of \(order.count)")
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                Text(page.source.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            // Fixed, so the arrows keep still as the file name changes.
            .frame(width: 190)

            Button("Next Page", systemImage: "chevron.right") { step(by: 1) }
                .labelStyle(.iconOnly)
                .disabled(index >= order.count - 1)
                .keyboardShortcut(.rightArrow, modifiers: [])
                .help("Next page (→, ⇧→ to select it too)")
        }
    }

    /// The arrow buttons answer Shift-arrow as well — a menu key equivalent
    /// for an arrow does not tell them apart — so Shift is read off the event.
    ///
    /// Where the editor stands is read off the binding, not off `page`: a key
    /// held down fires the action faster than the bar is drawn again.
    private func step(by offset: Int) {
        let order = order
        guard let current = order.firstIndex(of: selection.cursor ?? page.id),
            order.indices.contains(current + offset)
        else { return }
        let target = order[current + offset]
        if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
            selection.stretch(to: target, in: order)
        } else {
            selection.select(target)
        }
    }
}

/// Everything about a page that is wanted now and then.
private struct EditorMoreMenu: View {
    let store: DocumentStore
    let page: Page
    let targets: [UUID]
    @Binding var selection: PageSelection
    @AppStorage(EditorHint.storageKey) private var readHints = ""

    private var isBatch: Bool { targets.count > 1 }
    private var hasFormat: Bool { page.aspectRatio != nil }
    /// Framed by an upright crop, rather than by corners or parts.
    private var isPlain: Bool { page.quad == nil && page.composition == nil }

    var body: some View {
        Menu {
            Picker(
                "Number of Parts",
                selection: Binding(
                    get: { page.composition?.partCount ?? 1 },
                    set: { store.setPartCount($0, forPageID: page.id) }
                )
            ) {
                ForEach(1...4, id: \.self) { Text($0.counted("Part")).tag($0) }
            }
            Button("Cycle Part Order") { store.cyclePartOrder(forPageID: page.id) }
                .disabled((page.composition?.regions.count ?? 0) < 2)

            Divider()

            Button("Reset Crop") { store.resetCrop(forPageID: page.id) }
                .disabled(!isPlain || (!hasFormat && page.crop == nil))

            Button(
                isBatch
                    ? "Apply This Framing to \((targets.count - 1).counted("Other Selected Page"))"
                    : "Apply This Framing to Selected Pages"
            ) {
                store.applyCrop(fromPageID: page.id, toPageIDs: targets)
            }
            .disabled(page.crop == nil || !isPlain || !isBatch)
            .help("Frame the other selected pages the way this one is framed (select them with ⇧← ⇧→)")

            Button(
                isBatch
                    ? "Use This Shape as Format for \(targets.count) Selected Pages"
                    : "Use This Shape as Page Format"
            ) {
                store.useFramingAsFormat(fromPageID: page.id, forPageIDs: targets)
            }
            .disabled(page.crop == nil || !isPlain)
            .help("Give the selected pages a format of the shape this page is framed with")

            Button(isBatch ? "Fit Whole Scans with White Margins" : "Fit Whole Scan with White Margins") {
                store.fitWholeScanWithMargins(forPageIDs: targets)
            }
            .disabled(!hasFormat || !isPlain || page.tilt != 0)
            .help(
                "Frame the whole scan in its format, adding white where the scan falls short. "
                    + "Drag the frame with ⌥ to move the margin to one side, "
                    + "or drag a corner or edge with ⌥ to reach past the scan.")

            Button(orientationTitle) { store.toggleCropOrientation(forPageID: page.id) }
                .disabled(!hasFormat || !isPlain)
                .help("Use this page's format the other way round")

            Divider()

            Button("Duplicate Page") { selection.select(store.duplicatePages(ids: [page.id])) }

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

    /// Names the shape the button would switch to, not the current one.
    private var orientationTitle: String {
        guard let ratio = page.outputRatio else { return "Flip Crop Orientation" }
        return ratio >= 1 ? "Make Crop Upright" : "Lay Crop Sideways"
    }
}
