import Foundation

/// Reading the scans for how they want to be framed — by their edges, or by the
/// lines of text on them.
///
/// Both take their time while the user goes on working, so both are bound by
/// the same rule: a page touched meanwhile keeps what it was given, and the
/// answer worked out for how it used to be is dropped.
extension DocumentStore {
    var isDetectingEdges: Bool { detection.isRunning }

    func redetectEdgesOnAllPages() async {
        await redetectEdges(forPageIDs: state.pages.map(\.id))
    }

    /// Runs detection for the pages the user asks about, ignoring whether they
    /// were analysed before.
    func redetectEdges(forPageIDs ids: [UUID]) async {
        guard let folderURL, !isBusy else { return }
        let pages = state.pages.filter { ids.contains($0.id) && !missingSources.contains($0.source) }
        guard !pages.isEmpty,
            let findings = await detection.look(at: pages, in: folderURL),
            self.folderURL == folderURL
        else { return }

        // Every page still as it was counts as offered, found or not.
        let welcome = unchangedSince(pages).filter { !detection.isDismissed($0) }
        let found = Dictionary(findings.map { ($0.id, $0.detection) }) { first, _ in first }
        let straightening = state.straightenByDefault
        editPages(welcome) { page, size in
            page.autoDetected = true
            guard let result = found[page.id] else { return }
            page.adopt(result, straightening: straightening, sourceSize: size)
            // Kept even if straightening is off right now, so the switch can
            // be flipped later. Parts have corners of their own.
            detection.remember(page.composition == nil ? result.quad : nil, for: page.id)
        }
    }

    /// Whether any of these pages can be levelled by its text. Straightened and
    /// composed pages are left alone: corners already say their angle.
    func canLevel(pageIDs ids: [UUID]) -> Bool {
        activity == nil && state.pages.contains { ids.contains($0.id) && $0.quad == nil && $0.composition == nil }
    }

    /// Turns pages level by the lines of text on them (`TextLeveler`), rather
    /// than by their paper edges the way detection does. The framing it reads
    /// is each page's own, so a dark lid around the paper does not get a say.
    ///
    /// Pages are read side by side. One without lines to go by is left as it
    /// was, and only gets a word when nothing levelled at all.
    func levelByText(forPageIDs ids: [UUID]) async {
        guard let folderURL, activity == nil else { return }
        let pages = state.pages.filter {
            ids.contains($0.id) && $0.quad == nil && $0.composition == nil
        }
        guard !pages.isEmpty else { return }
        let regions = Dictionary(
            uniqueKeysWithValues: pages.compactMap { page in
                page.framedRegion(sourceSize: sourceSizes[page.source]).map { (page.id, $0) }
            })

        let tilts = await during(.levelling) {
            await withTaskGroup(of: (UUID, Double?).self) { group in
                for page in pages {
                    group.addTask(priority: .userInitiated) {
                        (page.id, TextLeveler.levelingTilt(for: page.source, in: folderURL, region: regions[page.id]))
                    }
                }
                var found: [UUID: Double] = [:]
                for await (id, tilt) in group { found[id] = tilt }
                return found
            }
        }
        guard !tilts.isEmpty else {
            report(
                error: pages.count == 1
                    ? "No lines of text were found on this page to level it by."
                    : "No lines of text were found on these pages to level them by.")
            return
        }
        editPages(unchangedSince(pages)) { page, size in
            if let tilt = tilts[page.id] { page.setTilt(tilt, sourceSize: size) }
        }
    }

    /// Which of these pages are still exactly as they were.
    private func unchangedSince(_ pages: [Page]) -> [UUID] {
        let before = Dictionary(pages.map { ($0.id, $0) }) { first, _ in first }
        return state.pages.filter { before[$0.id] == $0 }.map(\.id)
    }
}
