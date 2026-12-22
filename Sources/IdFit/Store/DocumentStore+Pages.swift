import CoreGraphics
import Foundation

/// The edits a window can ask for. Each is a rule of the model's put through
/// the store's one door.
extension DocumentStore {
    // MARK: - Order and marks

    func movePage(id: UUID, toIndex index: Int) {
        edit { $0.movePage(id: id, toIndex: index) }
    }

    /// Puts a copy of each page right after it, and answers with the copies in
    /// document order.
    @discardableResult
    func duplicatePages(ids: [UUID]) -> [UUID] {
        var copies: [(original: UUID, copy: UUID)] = []
        guard edit({ copies = $0.duplicatePages(ids: ids) }) else { return [] }
        // The copy starts from the same suggestion, and is not re-analysed.
        for (original, copy) in copies { detection.remember(detection.quad(for: original), for: copy) }
        return copies.map(\.copy)
    }

    /// Marks pages for deletion on the next apply, or takes the mark back when
    /// every one of them carries it — ⌘⌫ both ways. Answers whether they are
    /// marked now.
    @discardableResult
    func toggleDeletion(pageIDs ids: [UUID]) -> Bool {
        edit { $0.toggleDeletion(of: ids) }
        return state.areDeleted(ids)
    }

    /// Puts pages together into one PDF on the next apply or, when they already
    /// are one, takes them back out of it. Answers whether they are combined
    /// now.
    @discardableResult
    func toggleMerge(pageIDs ids: [UUID]) -> Bool {
        edit { $0.toggleMerge(of: ids) }
        return state.areMerged(ids)
    }

    /// What ⌘⌫ would do to these pages, for its menu item.
    func deletionTitle(for ids: [UUID]) -> String {
        let verb = state.areDeleted(ids) ? "Restore" : "Delete"
        return ids.count > 1 ? "\(verb) \(ids.count) Pages" : "\(verb) Page"
    }

    /// What ⌘P would do to these pages, for its menu item.
    func mergeTitle(for ids: [UUID]) -> String {
        if state.areMerged(ids) {
            return ids.count > 1 ? "Don’t Combine \(ids.count) Pages" : "Don’t Combine Page"
        }
        return ids.count > 1 ? "Combine \(ids.count) Pages into PDF" : "Convert Page to PDF"
    }

    // MARK: - Framing

    /// Gives these pages a format, or frees them of one.
    func setAspectRatio(_ format: AspectRatio?, forPageIDs ids: some Collection<UUID>) {
        editPages(ids) { page, size in page.setFormat(format, sourceSize: size) }
    }

    /// Takes the shape one page is framed with and makes it the format of these
    /// pages — the way pages that match no preset get one. The page itself is
    /// among them, holding the shape the right way up and keeping exactly the
    /// framing that defined it.
    func useFramingAsFormat(fromPageID id: UUID, forPageIDs ids: some Collection<UUID>) {
        guard let page = state.page(id), let size = sourceSizes[page.source],
            let format = page.framingAsFormat(sourceSize: size)
        else { return }
        editPages(Set(ids).union([id])) { page, size in
            if page.id == id {
                page.adoptFramingAsFormat(format)
            } else {
                page.setFormat(format, sourceSize: size)
            }
        }
    }

    func toggleCropOrientation(forPageID id: UUID) {
        editPages([id]) { page, size in page.flipFormat(sourceSize: size) }
    }

    func setCrop(_ crop: CropRect, forPageID id: UUID) {
        editPages([id]) { page, size in page.frame(crop, sourceSize: size) }
    }

    /// Frames one page with the rectangle just drawn on it, given as the user
    /// sees the page, and nothing else.
    func drawCrop(_ crop: CropRect, onPageID id: UUID) {
        editPages([id]) { page, size in page.draw(crop, sourceSize: size) }
    }

    /// ⌘A in the editor.
    func frameWholePage(forPageID id: UUID) {
        editPages([id]) { page, size in page.frameWhole(sourceSize: size) }
    }

    func fitWholeScanWithMargins(forPageIDs ids: some Collection<UUID>) {
        editPages(ids) { page, size in page.fitWholeScanWithMargins(sourceSize: size) }
    }

    /// Copies one page's framing onto these pages — handy when scans are
    /// aligned the same way.
    func applyCrop(fromPageID id: UUID, toPageIDs ids: some Collection<UUID>) {
        guard let template = state.page(id)?.crop else { return }
        // The page the framing came from is already framed as asked; running
        // it through the fit again could only nudge it.
        editPages(ids.filter { $0 != id }) { page, size in page.copyFraming(template, sourceSize: size) }
    }

    func resetCrop(forPageID id: UUID) {
        editPages([id]) { page, size in page.resetCrop(sourceSize: size) }
    }

    /// Rejects all framing for this page, including a result still being
    /// computed.
    func resetPage(forPageID id: UUID) {
        detection.dismiss(id)
        editPages([id]) { page, _ in page.reset() }
    }

    // MARK: - Turning

    func rotatePage(id: UUID, by degrees: Int) { rotatePages(ids: [id], by: degrees) }

    /// Turns pages by a right angle, several at once — a batch of scans is
    /// usually off by the same one.
    func rotatePages(ids: some Collection<UUID>, by degrees: Int) {
        editPages(ids) { page, size in page.rotate(by: degrees, sourceSize: size) }
    }

    func setTilt(_ degrees: Double, forPageID id: UUID) {
        editPages([id]) { page, size in page.setTilt(degrees, sourceSize: size) }
    }

    // MARK: - Straightening

    func setQuad(_ quad: DocumentQuad, forPageID id: UUID) {
        editPages([id]) { page, size in page.straighten(along: quad, sourceSize: size) }
    }

    /// Turns straightening on or off for one scan — a flatbed page that is
    /// already square gains nothing from being warped.
    func toggleStraightening(forPageID id: UUID) {
        let detected = detection.quad(for: id)
        editPages([id]) { page, size in
            if page.quad == nil {
                page.straighten(along: page.startingQuad(detected: detected, sourceSize: size), sourceSize: size)
            } else {
                page.flatten(sourceSize: size)
            }
        }
    }

    /// Whether pages analysed from now on are straightened. Flipping it also
    /// applies to the pages already detected, since that is plainly what a
    /// document-wide switch is expected to do.
    func setStraightenByDefault(_ enabled: Bool) {
        edit { state in
            state.straightenByDefault = enabled
            for index in state.pages.indices {
                let size = sourceSizes[state.pages[index].source]
                if !enabled {
                    state.pages[index].flatten(sourceSize: size)
                } else if state.pages[index].quad == nil, let quad = detection.quad(for: state.pages[index].id) {
                    state.pages[index].straighten(along: quad, sourceSize: size)
                }
            }
        }
    }

    // MARK: - Parts

    func setPartCount(_ count: Int, forPageID id: UUID) {
        guard let page = state.page(id), count != page.composition?.partCount ?? 1 else { return }
        detection.dismiss(id)
        editPages([id]) { page, _ in page.setPartCount(count) }
    }

    func addPart(_ region: DocumentQuad, forPageID id: UUID) {
        editPages([id]) { page, _ in page.composition?.add(region) }
    }

    func setPart(_ region: DocumentQuad, at part: Int, forPageID id: UUID) {
        editPages([id]) { page, _ in page.composition?.replacePart(at: part, with: region) }
    }

    func setPartLayout(_ layout: PartComposition.Layout, forPageID id: UUID) {
        editPages([id]) { page, _ in page.composition?.layout = layout }
    }

    func redrawParts(forPageID id: UUID) {
        editPages([id]) { page, _ in page.composition?.regions.removeAll() }
    }

    func cyclePartOrder(forPageID id: UUID) {
        editPages([id]) { page, _ in page.composition?.cycleOrder() }
    }

    func movePart(at part: Int, to slot: Int, forPageID id: UUID) {
        editPages([id]) { page, _ in page.composition?.movePart(at: part, to: slot) }
    }
}
