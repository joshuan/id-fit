import AppKit
import CoreGraphics
import Foundation
import Observation

/// Central app state: the currently open working folder and its project
/// state. All mutations go through this object; it never touches source
/// files, only the folder's `.idfit` document.
@MainActor @Observable
final class DocumentStore {
    private(set) var folderURL: URL?
    private(set) var state = ProjectState()
    private(set) var missingSources: Set<SourceRef> = []
    /// Displayed pixel size of every readable source, prefetched on open so
    /// that crop math stays synchronous.
    private(set) var sourceSizes: [SourceRef: CGSize] = [:]
    private(set) var sourceRevision = 0
    private(set) var isLoading = false
    private(set) var lastError: String?
    private(set) var hasUnsavedChanges = false

    /// Drive the folder picker from menu commands as well as from the views.
    var isPickingFolder = false
    /// Remembered between exports in the same session.
    var preferredPaper: PDFExporter.Paper = .fitContent

    @ObservationIgnored private var saveTask: Task<Void, Never>?

    var folderName: String { folderURL?.lastPathComponent ?? "" }

    // MARK: - Opening

    private static let lastFolderKey = "lastFolderPath"
    private static let recentFoldersKey = "recentFolderPaths"

    /// Folders opened before, newest first, offered on the welcome screen.
    private(set) var recentFolders: [URL] = []

    init() {
        let defaults = UserDefaults.standard
        var paths = defaults.stringArray(forKey: Self.recentFoldersKey) ?? []
        // A session saved before this list existed still knows its one folder.
        if paths.isEmpty, let last = defaults.string(forKey: Self.lastFolderKey) {
            paths = [last]
        }
        recentFolders = paths
            .filter { !RecentFolders.isScratch($0) }
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// Opens whatever the URL points at: a folder directly, a file by way of
    /// the folder holding it. Used by the command line tool, the Services menu
    /// and Finder's "Open With".
    func openFolderOrParent(of url: URL) async {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            lastError = "There is nothing at \(url.path)."
            return
        }
        await openFolder(isDirectory.boolValue ? url : url.deletingLastPathComponent())
    }

    /// Opens run one at a time: requests can arrive from several places at
    /// once (a restored session and a folder passed on the command line), and
    /// interleaving them would mix one folder's pages with another's sizes.
    func openFolder(_ url: URL) async {
        let previous = openTask
        let task = Task { @MainActor [weak self] in
            await previous?.value
            await self?.performOpen(url)
        }
        openTask = task
        await task.value
    }

    @ObservationIgnored private var openTask: Task<Void, Never>?

    private func performOpen(_ url: URL) async {
        guard !isExporting else { return }
        // Work that was never saved would go with the folder being left, so
        // ask before leaving it.
        guard confirmDiscardingChanges() else { return }
        cancelDetection()
        saveImmediately()
        isLoading = true
        defer { isLoading = false }
        lastError = nil

        let discovered = await Task.detached(priority: .userInitiated) {
            FolderScanner.discoverSources(in: url)
        }.value

        do {
            let loaded = try StateStore.load(from: url) ?? ProjectState()
            // Our own exports live in the folder but are not pages of it.
            let generated = Set(loaded.exportedFiles)
            let discovered = discovered.filter { !generated.contains($0.file) }
            let reconciled = loaded.reconciled(with: discovered)
            folderURL = url
            state = reconciled
            sourceRevision += 1
            detectedQuads.removeAll()
            missingSources = reconciled.missingSources(given: discovered)
            hasDocument = StateStore.existingStateFile(in: url) != nil
            // A folder opened for the first time holds pages, none of which is on disk yet —
            // which is exactly what "unsaved" means.
            hasUnsavedChanges = !hasDocument
            rememberFolder(url)
            sourceSizes = await Task.detached(priority: .userInitiated) {
                var sizes: [SourceRef: CGSize] = [:]
                for ref in discovered {
                    sizes[ref] = SourceGeometry.shared.size(for: ref, in: url)
                }
                return sizes
            }.value
            state.version = ProjectState.currentVersion
            alignOrientationsWithCorners()
            normalizeCropsToFormats()
            refitTilts()
            // Opening a folder writes nothing into it. Only a folder that
            // already has a document gets kept up to date — including one
            // still kept by the old hidden dotfile, which is written out as a
            // visible document even when nothing else changed, or it would
            // keep its dotfile forever for want of an unrelated edit.
            if hasDocument, state != loaded || StateStore.usesLegacyDocument(in: url) {
                try StateStore.save(state, to: url)
            }
        } catch {
            // A corrupt state file must never be silently overwritten — the
            // user may have edits from another machine in it.
            lastError = "Could not open folder: \(error.localizedDescription)"
        }
    }

    /// Records the folder as the session to restore and at the head of the
    /// recent list.
    private func rememberFolder(_ url: URL) {
        let path = url.standardizedFileURL.path
        // Scratch folders are not the work to come back to: they are wiped by
        // the system, and the test suite opens dozens of them — which would
        // otherwise leave the app reopening a folder that no longer exists.
        guard !RecentFolders.isScratch(path) else { return }
        UserDefaults.standard.set(path, forKey: Self.lastFolderKey)

        let paths = RecentFolders.adding(path, to: recentFolders.map(\.path))
        guard paths != recentFolders.map(\.path) else { return }
        recentFolders = paths.map { URL(fileURLWithPath: $0, isDirectory: true) }
        UserDefaults.standard.set(paths, forKey: Self.recentFoldersKey)
    }

    /// Drops one folder from the recent list — the way out of a list filled
    /// with folders that were only ever opened once.
    func forgetRecentFolder(_ url: URL) {
        let paths = recentFolders.map(\.path).filter { $0 != url.path }
        guard paths.count != recentFolders.count else { return }
        recentFolders = paths.map { URL(fileURLWithPath: $0, isDirectory: true) }
        UserDefaults.standard.set(paths, forKey: Self.recentFoldersKey)
    }

    /// Points every straightened page whichever way its own corners lie.
    ///
    /// For a straightened page the orientation is not a preference but a
    /// consequence: straightening maps the corners onto whatever shape the
    /// page claims to be, so a page claiming the wrong one comes out
    /// stretched. Deriving it on every open rather than trusting a stored
    /// flag is what keeps the two from drifting apart.
    private func alignOrientationsWithCorners() {
        for index in state.pages.indices {
            guard let quad = state.pages[index].quad else { continue }
            alignOrientation(ofPageAt: index, with: quad)
        }
    }

    /// Points a page at whichever way round its document actually lies.
    private func alignOrientation(ofPageAt index: Int, with quad: DocumentQuad) {
        guard let ratio = state.pages[index].aspectRatio?.ratio, ratio > 0,
              let size = sourceSizes[state.pages[index].source] else { return }
        let document = quad.rectifiedSize(sourceSize: size)
        guard document.width > 0, document.height > 0 else { return }

        let found = state.pages[index].rotation % 180 == 0
            ? document.width / document.height
            : document.height / document.width
        let sideways = abs(found - 1 / ratio) < abs(found - ratio)
        guard state.pages[index].transposedRatio != sideways else { return }

        state.pages[index].transposedRatio = sideways
        if let crop = state.pages[index].crop,
           let target = state.pages[index].outputRatio {
            state.pages[index].crop = CropGeometry.refit(
                crop, outputRatio: target, sourceSize: size,
                rotation: state.pages[index].rotation
            )
        }
    }

    /// Makes sure every page with a format really does export at it.
    ///
    /// Two cases need it on open: a document from before formats were per
    /// page hands its old format to pages that may have no crop yet, and a
    /// page whose file was missing when its format changed still carries its
    /// old shape. Either one would export a page at a shape nobody chose.
    private func normalizeCropsToFormats() {
        for index in state.pages.indices {
            let page = state.pages[index]
            guard let size = sourceSizes[page.source],
                  let target = page.outputRatio else { continue }

            guard let crop = page.crop else {
                state.pages[index].crop = CropGeometry.centeredCrop(
                    outputRatio: target, sourceSize: size, rotation: page.rotation
                )
                continue
            }
            let actual = CropGeometry.exportedRatio(crop, sourceSize: size, rotation: page.rotation)
            guard abs(actual - target) > 0.001 else { continue }
            state.pages[index].crop = CropGeometry.refit(
                crop, outputRatio: target, sourceSize: size, rotation: page.rotation
            )
        }
    }

    // MARK: - Mutations

    func movePage(id: UUID, toIndex index: Int) {
        let before = state.pages.map(\.id)
        state.movePage(id: id, toIndex: index)
        guard state.pages.map(\.id) != before else { return }
        scheduleSave()
    }

    /// Puts a second copy of each page right after it, and answers with the
    /// copies in document order.
    ///
    /// One scan often holds two pages of the finished document — a passport
    /// cover is both its front and its back — so the same file has to appear
    /// twice, each copy framed on its own half.
    @discardableResult
    func duplicatePages(ids: [UUID]) -> [UUID] {
        let wanted = Set(ids)
        var copies: [UUID] = []
        var index = 0
        while index < state.pages.count {
            let original = state.pages[index]
            guard wanted.contains(original.id) else {
                index += 1
                continue
            }
            var copy = original
            copy.id = UUID()
            state.pages.insert(copy, at: index + 1)
            // The copy starts from the same suggestion, and is not re-analysed.
            if let quad = detectedQuads[original.id] {
                detectedQuads[copy.id] = quad
            }
            copies.append(copy.id)
            index += 2
        }
        if !copies.isEmpty { scheduleSave() }
        return copies
    }

    /// Drops a page from the document. Source files are never deleted — this
    /// only forgets pages whose file is gone.
    func removePage(id: UUID) {
        guard let index = state.pages.firstIndex(where: { $0.id == id }) else { return }
        let source = state.pages.remove(at: index).source
        if !state.pages.contains(where: { $0.source == source }) {
            missingSources.remove(source)
        }
        scheduleSave()
    }

    /// What ⌘P would do to these pages, for its menu item.
    func mergeTitle(for ids: [UUID]) -> String {
        if isMerged(ids) { return ids.count > 1 ? "Don’t Combine \(ids.count) Pages" : "Don’t Combine Page" }
        return ids.count > 1 ? "Combine \(ids.count) Pages into PDF" : "Convert Page to PDF"
    }

    /// Whether these pages are, all of them, one group already.
    private func isMerged(_ ids: [UUID]) -> Bool {
        let wanted = Set(ids)
        let groups = Set(state.pages.filter { wanted.contains($0.id) }.map(\.mergeGroup))
        return groups.count == 1 && groups.first.flatMap { $0 } != nil
    }

    /// Puts these pages together into one PDF-to-be, made on the next apply —
    /// or, when they already are one, takes them back out of it. Answers
    /// whether they are combined now.
    ///
    /// A page can be in one combination at a time: joining a new one leaves
    /// the old, which keeps whatever pages it has left.
    @discardableResult
    func toggleMerge(pageIDs ids: [UUID]) -> Bool {
        let wanted = Set(ids)
        let targets = state.pages.indices.filter { wanted.contains(state.pages[$0].id) }
        guard !targets.isEmpty else { return false }
        let group: UUID? = isMerged(ids) ? nil : UUID()
        for index in targets { state.pages[index].mergeGroup = group }
        scheduleSave()
        return group != nil
    }

    /// Each combination's number, counted in the order the groups first appear
    /// in the document — how the grid tells one PDF-to-be from the next.
    var mergeNumbers: [UUID: Int] {
        var numbers: [UUID: Int] = [:]
        for page in state.pages {
            guard let group = page.mergeGroup, numbers[group] == nil else { continue }
            numbers[group] = numbers.count + 1
        }
        return numbers
    }

    /// What ⌘⌫ would do to these pages, for its menu item.
    func deletionTitle(for ids: [UUID]) -> String {
        let wanted = Set(ids)
        let pages = state.pages.filter { wanted.contains($0.id) }
        let verb = !pages.isEmpty && pages.allSatisfy(\.isDeleted) ? "Restore" : "Delete"
        return pages.count > 1 ? "\(verb) \(pages.count) Pages" : "\(verb) Page"
    }

    /// Marks pages for deletion, or takes the mark back when every one of them
    /// already carries it — ⌘⌫ both ways. Answers whether they are marked now.
    ///
    /// Nothing leaves the folder here. Deleting is done by the next apply,
    /// which is the only place that knows what it means for the file: a
    /// duplicate just leaves the document, a page alone on its scan sends the
    /// scan to the Trash, and a page of a PDF is cut out of it.
    @discardableResult
    func toggleDeletion(pageIDs ids: [UUID]) -> Bool {
        let wanted = Set(ids)
        let targets = state.pages.indices.filter { wanted.contains(state.pages[$0].id) }
        guard !targets.isEmpty else { return false }
        let mark = !targets.allSatisfy { state.pages[$0].isDeleted }
        for index in targets { state.pages[index].isDeleted = mark }
        scheduleSave()
        return mark
    }

    func removeMissingPages() {
        let before = state.pages.count
        state.pages.removeAll { missingSources.contains($0.source) }
        guard state.pages.count != before else { return }
        missingSources = []
        scheduleSave()
    }

    // MARK: - Edge detection

    private(set) var isDetectingEdges = false
    private typealias EdgeDetection = (id: UUID, detection: DocumentEdgeDetector.Detection)
    @ObservationIgnored private var detectionTask: Task<[EdgeDetection], Never>?
    @ObservationIgnored private var detectionID: UUID?
    @ObservationIgnored private var dismissedDetections: Set<UUID> = []

    private func cancelDetection() {
        detectionTask?.cancel()
        detectionTask = nil
        detectionID = nil
        isDetectingEdges = false
    }

    /// Re-runs detection for pages the user asks about, ignoring whether they
    /// were analysed before.
    func redetectEdges(forPageIDs ids: [UUID]) async {
        guard !isLoading, !isExporting else { return }
        cancelDetection()
        await detectEdges(forPageIDs: ids)
    }

    func redetectEdgesOnAllPages() async {
        await redetectEdges(forPageIDs: state.pages.map(\.id))
    }

    private func detectEdges(forPageIDs ids: [UUID]) async {
        guard let folderURL, !ids.isEmpty else { return }
        let runID = UUID()
        detectionID = runID
        dismissedDetections.removeAll()
        isDetectingEdges = true
        defer {
            if detectionID == runID { cancelDetection() }
        }

        let selected = Set(ids)
        let targets = state.pages.filter {
            selected.contains($0.id) && !missingSources.contains($0.source)
        }
        // Remember the whole page: anything the user changes while
        // detection is running must win over the suggestion.
        let before = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, $0) })

        let task = Task.detached(priority: .utility) {
            var found: [EdgeDetection] = []
            for page in targets {
                if Task.isCancelled { break }
                if let detection = DocumentEdgeDetector.detect(for: page.source, in: folderURL) {
                    found.append((page.id, detection))
                }
            }
            return found
        }
        detectionTask = task
        let detections = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }

        guard !Task.isCancelled, detectionID == runID, self.folderURL == folderURL else { return }
        apply(detections, replacingUnchanged: before)
    }

    private func apply(
        _ detections: [(id: UUID, detection: DocumentEdgeDetector.Detection)],
        replacingUnchanged before: [UUID: Page]
    ) {
        let unchanged = Set(state.pages.filter {
            before[$0.id] == $0 && !dismissedDetections.contains($0.id)
        }.map(\.id))
        guard !unchanged.isEmpty else { return }
        // Every page that was looked at counts as offered, found or not.
        for index in state.pages.indices where unchanged.contains(state.pages[index].id) {
            state.pages[index].autoDetected = true
        }

        // Work out which suggestions are still welcome before touching any
        // crops: a page framed by hand while detection was running keeps the
        // framing it was given.
        let welcome = detections.filter { unchanged.contains($0.id) }

        // Keep the corners even if straightening is off right now, so the
        // switch can be flipped later without analysing everything again.
        for entry in welcome {
            detectedQuads[entry.id] = entry.detection.quad
        }

        for entry in welcome {
            guard let index = state.pages.firstIndex(where: { $0.id == entry.id }) else { continue }
            if entry.detection.regions.count > 1 {
                let page = state.pages[index]
                let regions = entry.detection.regions
                state.pages[index] = Page(
                    id: page.id, source: page.source, rotation: page.rotation, autoDetected: true,
                    isReset: true,
                    composition: PartComposition(regions: regions,
                                                 layout: page.composition?.layout ?? .vertical,
                                                 partCount: regions.count)
                )
                detectedQuads[entry.id] = nil
                continue
            }
            state.pages[index].composition = nil
            state.pages[index].isReset = false
            let sourceSize = sourceSizes[state.pages[index].source]

            // A page that is not photographed from an angle but simply lying
            // askew is offered the turn that puts it upright, and framed by
            // the document rather than by the box around it.
            //
            // Asked before straightening, not after: the two describe the same
            // rectangle — a quad subsumes a tilt — but a sheet that only needs
            // turning is turned with one slider instead of four corners, and
            // with straightening on for every document the angle would
            // otherwise never be offered again. What no single turn can put
            // right still goes to the corners.
            let proposal = sourceSize.flatMap {
                DocumentEdgeDetector.tiltProposal(for: entry.detection.quad, sourceSize: $0)
            }

            // Only warp a document that is actually askew: nudging an
            // already-square scan through a resample gains nothing.
            let straightening = proposal == nil
                && state.straightenByDefault
                && entry.detection.quad.skew > PerspectiveCorrector.negligibleSkew

            // Detection measured the scan as it lies, so the only turn that
            // survives it is the one it proposed itself; a tilt left over from
            // the framing before would put the new crop askew.
            state.pages[index].tilt = proposal?.tilt ?? 0
            var crop = proposal?.crop ?? entry.detection.crop

            if let ratio = state.pages[index].aspectRatio?.ratio {
                guard let size = sourceSize else { continue }

                // A page shot sideways is framed by the same shape turned on
                // its side, rather than being squeezed into the upright one.
                //
                // The document's own edge lengths decide this, not the upright
                // box around it: that box tends towards square as the page
                // tilts, and would happily call a portrait document landscape.
                let document = entry.detection.quad.rectifiedSize(sourceSize: size)
                guard document.width > 0, document.height > 0 else { continue }
                let found = state.pages[index].rotation % 180 == 0
                    ? document.width / document.height
                    : document.height / document.width
                state.pages[index].transposedRatio =
                    abs(found - 1 / ratio) < abs(found - ratio)

                guard let target = state.pages[index].outputRatio else { continue }
                crop = CropGeometry.refit(
                    crop,
                    outputRatio: target,
                    sourceSize: size,
                    rotation: state.pages[index].rotation
                )
            }
            // Without a format the crop stands as detection left it,
            // whatever shape that came out: one scan says nothing about how
            // the next one should be framed.
            state.pages[index].crop = crop
            state.pages[index].quad = straightening ? entry.detection.quad : nil
            // A turned rectangle needs more room than the crop itself, so the
            // proposed angle has its say before the crop is believed.
            refitTilt(pageAt: index)
        }
        scheduleSave()
    }

    // MARK: - Cropping

    /// Gives these pages a format, or frees them of one.
    ///
    /// A format reshapes each page it is given to: a page already cropped
    /// keeps its framing refitted to the shape, one without gets the largest
    /// centred crop, each holding it the way round it already does. Passing
    /// nil frees the pages: their crops stay, simply no longer
    /// held to a shape. A page made of parts has no one frame to shape.
    func setAspectRatio(_ ratio: AspectRatio?, forPageIDs ids: some Collection<UUID>) {
        for index in state.pages.indices where ids.contains(state.pages[index].id) {
            guard state.pages[index].composition == nil else { continue }
            state.pages[index].aspectRatio = ratio
            guard let ratio, ratio.ratio > 0 else { continue }
            state.pages[index].isReset = false
            let page = state.pages[index]
            guard let size = sourceSizes[page.source] else { continue }
            guard let target = state.pages[index].outputRatio else { continue }
            if let existing = state.pages[index].crop {
                state.pages[index].crop = CropGeometry.refit(
                    existing, outputRatio: target, sourceSize: size, rotation: page.rotation
                )
            } else {
                state.pages[index].crop = CropGeometry.centeredCrop(
                    outputRatio: target, sourceSize: size, rotation: page.rotation
                )
            }
        }
        refitTilts()
        scheduleSave()
    }

    /// Turns several pages at once — a batch of scans is usually off by the
    /// same quarter turn.
    func rotatePages(ids: some Collection<UUID>, by degrees: Int) {
        for id in ids { rotatePage(id: id, by: degrees) }
    }

    /// Turning a page turns its crop with it: the same corner of the document
    /// stays framed, and since the framed region now comes out the other way
    /// round, the page switches to the sideways form of its format.
    func rotatePage(id: UUID, by degrees: Int) {
        guard let index = state.pages.firstIndex(where: { $0.id == id }) else { return }
        state.pages[index].rotation = (((state.pages[index].rotation + degrees) % 360) + 360) % 360

        if let quad = state.pages[index].quad {
            // Straightened: the corners say which way round the page must be,
            // so read it off them instead of flipping a flag that could drift.
            alignOrientation(ofPageAt: index, with: quad)
        } else if (((degrees % 360) + 360) % 360) % 180 != 0 {
            // A quarter turn swaps the exported proportions; a half turn does
            // not.
            state.pages[index].transposedRatio.toggle()
        }
        scheduleSave()
    }

    // MARK: - Tilt

    /// Turns one page by a fine angle — a degree or two of a scan lying askew
    /// on the glass, which no quarter turn can put right.
    ///
    /// A straightened page has no use for it: its corners already say how the
    /// document lies. Live drags call this on every step, which is what
    /// debouncing the save is for.
    func setTilt(_ degrees: Double, forPageID id: UUID) {
        guard let index = state.pages.firstIndex(where: { $0.id == id }),
              state.pages[index].quad == nil else { return }
        let tilt = TiltGeometry.quantized(degrees)
        let before = state.pages[index]
        guard before.tilt != tilt else { return }
        state.pages[index].tilt = tilt

        // A page nobody has framed follows the slider: the frame is the
        // largest upright rectangle the turn leaves inside the scan, so the
        // page comes out square and whole at every angle instead of the user
        // having to draw a rectangle that misses the corners. A framing that
        // *was* chosen is never overruled — it only slides and shrinks as far
        // as the turn demands.
        if let size = sourceSizes[before.source], framingFollowsTilt(before, sourceSize: size) {
            state.pages[index].crop = autoFrame(for: state.pages[index], sourceSize: size)
        } else {
            refitTilt(pageAt: index)
        }
        scheduleSave()
    }

    /// Set while a page is being read for the lean of its text.
    private(set) var isLevelling = false

    /// Turns pages level by the lines of text on them (`TextLeveler`), rather
    /// than by their paper edges the way detection does. The framing it reads
    /// is each page's own, so a dark lid around the paper does not get a say.
    ///
    /// Pages are read side by side. Straightened and composed pages are left
    /// alone — corners already say their angle — and so is a page without
    /// lines to go by, which only gets a word when nothing levelled at all.
    func levelByText(forPageIDs ids: [UUID]) async {
        guard let folderURL, !isLevelling else { return }
        let jobs: [(id: UUID, source: SourceRef, region: CropRect?)] = state.pages
            .filter { ids.contains($0.id) && $0.quad == nil && $0.composition == nil }
            .map { page in
                let region = page.crop.flatMap { crop in
                    sourceSizes[page.source].map {
                        TiltGeometry.derivedQuad(crop: crop, tilt: page.tilt, sourceSize: $0).boundingCrop
                    }
                }
                return (page.id, page.source, region)
            }
        guard !jobs.isEmpty else { return }
        isLevelling = true
        defer { isLevelling = false }
        let tilts = await withTaskGroup(of: (UUID, Double?).self) { group in
            for job in jobs {
                group.addTask(priority: .userInitiated) {
                    (job.id, TextLeveler.levelingTilt(for: job.source, in: folderURL, region: job.region))
                }
            }
            var found: [UUID: Double] = [:]
            for await (id, tilt) in group { found[id] = tilt }
            return found
        }
        guard !tilts.isEmpty else {
            lastError = jobs.count == 1
                ? "No lines of text were found on this page to level it by."
                : "No lines of text were found on these pages to level them by."
            return
        }
        for (id, tilt) in tilts { setTilt(tilt, forPageID: id) }
    }

    /// Whether any of these pages can be levelled by its text.
    func canLevel(pageIDs ids: [UUID]) -> Bool {
        state.pages.contains { ids.contains($0.id) && $0.quad == nil && $0.composition == nil }
    }

    /// Whether a page's crop is the app's own answer to its tilt rather than
    /// a framing somebody chose. Asked of the tilt the page had *before* the
    /// slider moved, which is the one its crop was made for.
    private func framingFollowsTilt(_ page: Page, sourceSize: CGSize) -> Bool {
        guard let crop = page.crop else { return true }
        return crop.isClose(to: TiltGeometry.inscribed(
            outputRatio: page.outputRatio,
            rotation: page.rotation,
            tilt: page.tilt,
            sourceSize: sourceSize
        ))
    }

    /// The frame a page gets for nothing. Nil when there is neither a turn nor
    /// a format to hold it to: a crop covering the whole scan says
    /// exactly what no crop says, and no crop is what hands the page back its
    /// draw gesture.
    private func autoFrame(for page: Page, sourceSize: CGSize) -> CropRect? {
        let ratio = page.outputRatio
        guard page.tilt != 0 || ratio != nil else { return nil }
        return TiltGeometry.inscribed(
            outputRatio: ratio, rotation: page.rotation, tilt: page.tilt, sourceSize: sourceSize
        )
    }

    /// Keeps every crop within reach of its page's tilt.
    ///
    /// A tilted crop covers a turned rectangle of the scan, which needs more
    /// room than the crop itself — so anything that hands a page a new crop has
    /// to let the tilt have its say before the crop is believed.
    private func refitTilts() {
        for index in state.pages.indices { refitTilt(pageAt: index) }
    }

    private func refitTilt(pageAt index: Int) {
        let page = state.pages[index]
        guard page.tilt != 0, let size = sourceSizes[page.source] else { return }
        guard let crop = page.crop else {
            // A turned page is a framed page: without a frame the export would
            // have to invent one anyway, and the editor would show a turned
            // scan with nothing said about where it ends.
            state.pages[index].crop = autoFrame(for: page, sourceSize: size)
            return
        }
        state.pages[index].crop = TiltGeometry.fitted(crop, tilt: page.tilt, sourceSize: size)
    }

    // MARK: - Straightening

    /// Whether pages analysed from now on are straightened. Flipping it also
    /// applies to the pages already detected, since that is plainly what a
    /// document-wide switch is expected to do.
    func setStraightenByDefault(_ enabled: Bool) {
        state.straightenByDefault = enabled
        for index in state.pages.indices {
            if enabled {
                guard state.pages[index].quad == nil,
                      let detected = detectedQuads[state.pages[index].id] else { continue }
                straighten(pageAt: index, using: detected)
            } else if state.pages[index].quad != nil {
                flatten(pageAt: index)
            }
        }
        scheduleSave()
    }

    func setQuad(_ quad: DocumentQuad, forPageID id: UUID) {
        guard let index = state.pages.firstIndex(where: { $0.id == id }),
              state.pages[index].quad != quad else { return }
        let wasFlat = state.pages[index].quad == nil
        state.pages[index].quad = quad.clampedToUnitSquare()
        // The corners carry any tilt the page had, so keeping it as well would
        // turn the page twice.
        state.pages[index].tilt = 0
        // Starting to straighten: point the page whichever way its document
        // actually lies, or it would be stretched onto the wrong shape.
        if wasFlat {
            alignOrientation(ofPageAt: index, with: state.pages[index].quad!)
        }
        scheduleSave()
    }

    /// Turns straightening on or off for one scan — a flatbed page that is
    /// already square gains nothing from being warped.
    func toggleStraightening(forPageID id: UUID) {
        guard let index = state.pages.firstIndex(where: { $0.id == id }) else { return }
        if state.pages[index].quad != nil {
            flatten(pageAt: index)
        } else {
            straighten(pageAt: index, using: startingQuad(forPageAt: index))
        }
        scheduleSave()
    }

    /// Where the corners start from when a page is first straightened.
    ///
    /// A tilt on the page wins over the corners detection found: the ones it
    /// implies are the framing on screen right now, and taking a stored guess
    /// instead would throw that away. Where the tilt is detection's own
    /// proposal the two describe the same rectangle anyway.
    private func startingQuad(forPageAt index: Int) -> DocumentQuad {
        let page = state.pages[index]
        let crop = page.crop ?? CropRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
        if page.tilt != 0, let size = sourceSizes[page.source] {
            return TiltGeometry.derivedQuad(crop: crop, tilt: page.tilt, sourceSize: size)
        }
        return detectedQuads[page.id] ?? DocumentQuad(crop)
    }

    private func straighten(pageAt index: Int, using quad: DocumentQuad) {
        state.pages[index].quad = quad.clampedToUnitSquare()
        // The corners carry the tilt now, and applying both would turn the
        // page twice.
        state.pages[index].tilt = 0
        alignOrientation(ofPageAt: index, with: state.pages[index].quad!)
    }

    private func flatten(pageAt index: Int) {
        let page = state.pages[index]
        // Fall back to the upright box around the corners, so turning
        // straightening off still leaves the document framed.
        if let quad = page.quad {
            if let size = sourceSizes[page.source], let target = page.outputRatio {
                state.pages[index].crop = CropGeometry.refit(
                    quad.boundingCrop, outputRatio: target, sourceSize: size, rotation: page.rotation
                )
            } else {
                // Nothing to hold the crop to: the box around the corners is
                // already the shape this page wants.
                state.pages[index].crop = quad.boundingCrop
            }
        }
        state.pages[index].quad = nil
    }

    /// Corners found by detection, kept even when straightening is off so the
    /// switch can be flipped without analysing everything again.
    @ObservationIgnored private var detectedQuads: [UUID: DocumentQuad] = [:]

    /// Lays this page's crop on its side, for a scan whose document sits the
    /// other way round from the rest.
    func toggleCropOrientation(forPageID id: UUID) {
        guard let index = state.pages.firstIndex(where: { $0.id == id }) else { return }
        state.pages[index].transposedRatio.toggle()

        if let crop = state.pages[index].crop,
           let size = sourceSizes[state.pages[index].source],
           let target = state.pages[index].outputRatio {
            state.pages[index].crop = CropGeometry.refit(
                crop, outputRatio: target, sourceSize: size, rotation: state.pages[index].rotation
            )
        }
        refitTilt(pageAt: index)
        scheduleSave()
    }

    /// Frames one page with the rectangle just drawn on it, and nothing else.
    ///
    /// Drawing is how a page that has no crop yet gets one, and it says
    /// nothing about the rest of the document: a folder without a common
    /// format is a folder where every scan is framed on its own. The
    /// rectangle is given in the page's rotated space.
    func drawCrop(_ crop: CropRect, onPageID id: UUID) {
        guard let index = state.pages.firstIndex(where: { $0.id == id }),
              crop.width > 0, crop.height > 0 else { return }
        state.pages[index].crop = CropGeometry.rotated(crop, by: -state.pages[index].rotation)
        refitTilt(pageAt: index)
        scheduleSave()
    }

    /// Frames as much of the page as it can give — ⌘A in the editor.
    ///
    /// The whole scan where nothing constrains it; otherwise the largest frame
    /// the page's format and tilt allow, which is the same answer
    /// a turned page is framed with on its own. A straightened page takes the
    /// scan's four corners, and a page made of parts has no one frame to give.
    func frameWholePage(forPageID id: UUID) {
        guard let index = state.pages.firstIndex(where: { $0.id == id }),
              state.pages[index].composition == nil else { return }
        let page = state.pages[index]
        let whole = CropRect(x: 0, y: 0, width: 1, height: 1)
        if page.quad != nil {
            setQuad(DocumentQuad(whole), forPageID: id)
            return
        }
        guard let size = sourceSizes[page.source] else { return }
        let crop = TiltGeometry.inscribed(
            outputRatio: page.outputRatio,
            rotation: page.rotation,
            tilt: page.tilt,
            sourceSize: size
        )
        guard page.crop != crop else { return }
        state.pages[index].crop = crop
        scheduleSave()
    }

    /// Frames the whole of each page's scan in its format, making up the
    /// difference with white margin — for a scan trimmed narrower (or
    /// shorter) than the sheet it was printed on. The margin is split evenly;
    /// dragging the frame with Option held moves it to one side. Pages with
    /// no format have no shape to make up, and a turned, straightened or
    /// composed page keeps its own framing.
    func fitWholeScanWithMargins(forPageIDs ids: some Collection<UUID>) {
        for index in state.pages.indices where ids.contains(state.pages[index].id) {
            let page = state.pages[index]
            guard page.quad == nil, page.composition == nil, page.tilt == 0,
                  let ratio = page.outputRatio,
                  let size = sourceSizes[page.source] else { continue }
            state.pages[index].crop = CropGeometry.wholeScanWithMargins(
                outputRatio: ratio, sourceSize: size, rotation: page.rotation
            )
            state.pages[index].isReset = false
        }
        scheduleSave()
    }

    /// Takes the shape one page is framed with and makes it the format of
    /// these pages — the way pages that match no preset get one. The page
    /// itself is among them, holding the shape the right way up and keeping
    /// exactly the framing that defined it.
    func useFramingAsFormat(fromPageID id: UUID, forPageIDs ids: some Collection<UUID>) {
        guard let index = state.pages.firstIndex(where: { $0.id == id }),
              let crop = state.pages[index].crop,
              let size = sourceSizes[state.pages[index].source] else { return }
        let rotation = state.pages[index].rotation
        let displayed = rotation % 180 == 0
            ? size
            : CGSize(width: size.height, height: size.width)

        // The format is the shape of the exported pixels, which is the crop as
        // the user sees it — after the page's own turn.
        let shown = CropGeometry.rotated(crop, by: rotation)
        let width = (shown.width * displayed.width).rounded()
        let height = (shown.height * displayed.height).rounded()
        guard width > 0, height > 0 else { return }

        let format = AspectRatio(width: width, height: height)
        setAspectRatio(format, forPageIDs: Set(ids).subtracting([id]))
        state.pages[index].aspectRatio = format
        state.pages[index].transposedRatio = false
        state.pages[index].isReset = false
        state.pages[index].crop = crop
        scheduleSave()
    }

    func setCrop(_ crop: CropRect, forPageID id: UUID) {
        guard let index = state.pages.firstIndex(where: { $0.id == id }),
              state.pages[index].crop != crop else { return }
        state.pages[index].crop = crop
        refitTilt(pageAt: index)
        scheduleSave()
    }

    func resetCrop(forPageID id: UUID) {
        guard let index = state.pages.firstIndex(where: { $0.id == id }) else { return }

        // Without a format there is no shape to recentre onto, so
        // resetting means no crop at all — which is also what hands the page
        // back its draw gesture.
        guard let target = state.pages[index].outputRatio else {
            guard state.pages[index].crop != nil else { return }
            state.pages[index].crop = nil
            // A turned page has no "no crop" to go back to — the whole of it
            // is the largest rectangle the turn leaves standing.
            refitTilt(pageAt: index)
            scheduleSave()
            return
        }

        guard let size = sourceSizes[state.pages[index].source] else { return }
        state.pages[index].crop = CropGeometry.centeredCrop(
            outputRatio: target, sourceSize: size, rotation: state.pages[index].rotation
        )
        refitTilt(pageAt: index)
        scheduleSave()
    }

    /// Rejects all framing for this page, including a result still being computed.
    /// Its format goes too: reopening must not put back a crop the user rejected.
    func resetPage(forPageID id: UUID) {
        guard let index = state.pages.firstIndex(where: { $0.id == id }) else { return }
        dismissedDetections.insert(id)
        detectedQuads[id] = nil
        let page = state.pages[index]
        let reset = Page(id: page.id, source: page.source, autoDetected: true, isReset: true)
        guard page != reset else { return }
        state.pages[index] = reset
        scheduleSave()
    }

    /// Copies one page's framing onto these pages — handy when scans are
    /// aligned the same way. A page with a format is refitted to it, so
    /// sources of different pixel sizes still export uniformly; one without
    /// simply shares the same region of its scan.
    func applyCrop(fromPageID id: UUID, toPageIDs ids: some Collection<UUID>) {
        guard let template = state.pages.first(where: { $0.id == id })?.crop else { return }
        for index in state.pages.indices where ids.contains(state.pages[index].id) {
            // The page the framing came from is already framed as asked;
            // running it through the fit again could only nudge it.
            guard state.pages[index].id != id else { continue }
            guard state.pages[index].composition == nil else { continue }
            state.pages[index].isReset = false
            guard let target = state.pages[index].outputRatio else {
                // Nothing to fit it to: the same region of the scan is as
                // close to the same framing as this can get.
                state.pages[index].crop = template
                continue
            }
            guard let size = sourceSizes[state.pages[index].source] else { continue }
            state.pages[index].crop = CropGeometry.refit(
                template, outputRatio: target, sourceSize: size, rotation: state.pages[index].rotation
            )
        }
        refitTilts()
        scheduleSave()
    }

    // MARK: - Composed pages

    func setPartCount(_ count: Int, forPageID id: UUID) {
        guard (1...4).contains(count) else { return }
        guard let index = state.pages.firstIndex(where: { $0.id == id }),
              (state.pages[index].composition?.partCount ?? 1) != count else { return }
        let page = state.pages[index]
        dismissedDetections.insert(id)
        detectedQuads[id] = nil
        if count == 1 {
            let first = page.composition?.regions.first
            state.pages[index] = Page(
                id: id, source: page.source, rotation: page.rotation, crop: first?.boundingCrop,
                autoDetected: true, quad: first, isReset: true
            )
        } else {
            let regions = page.composition?.regions ?? []
            state.pages[index] = Page(
                id: id, source: page.source, rotation: page.rotation, autoDetected: true,
                isReset: true,
                composition: PartComposition(regions: regions, layout: page.composition?.layout ?? .vertical,
                                             partCount: count)
            )
        }
        scheduleSave()
    }

    func addPart(_ region: DocumentQuad, forPageID id: UUID) {
        guard let index = state.pages.firstIndex(where: { $0.id == id }),
              let composition = state.pages[index].composition,
              composition.regions.count < composition.partCount else { return }
        let region = region.clampedToUnitSquare()
        guard region.isConvex else { return }
        state.pages[index].composition?.regions.append(region)
        scheduleSave()
    }

    func setPart(_ region: DocumentQuad, at part: Int, forPageID id: UUID) {
        guard let index = state.pages.firstIndex(where: { $0.id == id }),
              let composition = state.pages[index].composition,
              composition.regions.indices.contains(part) else { return }
        let region = region.clampedToUnitSquare()
        guard region.isConvex, composition.regions[part] != region else { return }
        state.pages[index].composition?.regions[part] = region
        scheduleSave()
    }

    func setPartLayout(_ layout: PartComposition.Layout, forPageID id: UUID) {
        guard let index = state.pages.firstIndex(where: { $0.id == id }),
              state.pages[index].composition != nil,
              state.pages[index].composition?.layout != layout else { return }
        state.pages[index].composition?.layout = layout
        scheduleSave()
    }

    func redrawParts(forPageID id: UUID) {
        guard let index = state.pages.firstIndex(where: { $0.id == id }),
              state.pages[index].composition != nil else { return }
        state.pages[index].composition?.regions.removeAll()
        scheduleSave()
    }

    func cyclePartOrder(forPageID id: UUID) {
        guard let index = state.pages.firstIndex(where: { $0.id == id }),
              let composition = state.pages[index].composition,
              composition.regions.count > 1 else { return }
        state.pages[index].composition?.cycleOrder()
        scheduleSave()
    }

    func movePart(at part: Int, to slot: Int, forPageID id: UUID) {
        guard let index = state.pages.firstIndex(where: { $0.id == id }),
              var composition = state.pages[index].composition else { return }
        composition.movePart(at: part, to: slot)
        guard composition != state.pages[index].composition else { return }
        state.pages[index].composition = composition
        scheduleSave()
    }

    // MARK: - Export

    private(set) var isExporting = false
    /// Set after a successful export so the UI can offer to reveal the file.
    private(set) var lastExport: (url: URL, result: PDFExporter.Result)?

    /// Options for the next export, remembered within the session.
    var exportOptions = ExportOptions(format: .pdf, paper: .fitContent, naming: .sequential)
    var isPresentingExport = false

    var missingPageCount: Int {
        state.pages.filter { missingSources.contains($0.source) }.count
    }

    /// Asks where to put the export, then writes it. One document goes to a
    /// file; separate images go into a folder.
    func runExportFlow() async {
        guard let folderURL, !state.pages.isEmpty else { return }

        if exportOptions.format == .pdf {
            guard let destination = ExportPanel.runSave(
                defaultName: suggestedExportName,
                directory: folderURL,
                pageCount: state.pages.count - missingPageCount,
                missingCount: missingPageCount
            ) else { return }
            await exportPDF(to: destination, paper: exportOptions.paper)
        } else {
            guard let destination = ExportPanel.runChooseFolder(
                directory: folderURL.deletingLastPathComponent(),
                pageCount: state.pages.count - missingPageCount,
                missingCount: missingPageCount
            ) else { return }
            await exportFiles(to: destination)
        }
    }

    func exportFiles(to destination: URL) async {
        guard let folderURL else { return }
        isExporting = true
        defer { isExporting = false }
        lastError = nil
        lastExport = nil

        // Marked for deletion means not part of the document any more.
        let pages = state.pages.filter { !$0.isDeleted }
        let options = exportOptions
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try FileExporter.export(
                    pages: pages, folder: folderURL, to: destination,
                    format: options.format, naming: options.naming
                )
            }.value
            lastExport = (destination, PDFExporter.Result(
                exportedPages: result.writtenFiles.count,
                skippedPages: result.skippedPages
            ))
        } catch {
            lastError = "Export failed: \(error.localizedDescription)"
        }
    }

    func runCombinedJPGExport(forPageID id: UUID) async {
        guard let folderURL,
              let page = state.pages.first(where: { $0.id == id }),
              page.composition?.isComplete == true else { return }
        let stem = (page.source.file as NSString).deletingPathExtension
        guard let destination = ExportPanel.runSaveJPG(defaultName: "\(stem)-parts.jpg", directory: folderURL)
        else { return }
        await exportCombinedJPG(forPageID: id, to: destination)
    }

    func exportCombinedJPG(forPageID id: UUID, to destination: URL) async {
        guard let folderURL, !isExporting,
              let page = state.pages.first(where: { $0.id == id }),
              page.composition?.isComplete == true else { return }
        // Export cannot silently replace a source another page is still using.
        let target = destination.standardizedFileURL.resolvingSymlinksInPath()
        guard !state.pages.contains(where: {
            folderURL.appendingPathComponent($0.source.file).standardizedFileURL.resolvingSymlinksInPath() == target
        }) else {
            lastError = "Choose a new JPG filename to keep the source scan intact."
            return
        }
        isExporting = true
        defer { isExporting = false }
        lastError = nil
        lastExport = nil
        do {
            try await Task.detached(priority: .userInitiated) {
                guard let image = PageRenderer.image(for: page, in: folderURL, outputRatio: nil) else {
                    throw ImageWriter.WriteError.encodingFailed(page.source.file)
                }
                try ImageWriter.write(image, to: destination, type: .jpeg,
                                      inheritingMetadataFrom: folderURL.appendingPathComponent(page.source.file))
            }.value
            rememberExportInsideFolder(destination)
            lastExport = (destination, PDFExporter.Result(exportedPages: 1, skippedPages: []))
        } catch {
            lastError = "Export failed: \(error.localizedDescription)"
        }
    }

    func exportPDF(to destination: URL, paper: PDFExporter.Paper) async {
        guard let folderURL else { return }
        isExporting = true
        defer { isExporting = false }
        lastError = nil
        lastExport = nil

        let pages = state.pages.filter { !$0.isDeleted }
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try PDFExporter.export(
                    pages: pages, folder: folderURL, to: destination,
                    paper: paper
                )
            }.value
            rememberExportInsideFolder(destination)
            lastExport = (destination, result)
        } catch {
            lastError = "Export failed: \(error.localizedDescription)"
        }
    }

    /// Saving the PDF next to the scans is the obvious thing to do, so the
    /// file has to be remembered — otherwise the next scan of the folder would
    /// read the export back in as a fresh stack of pages.
    private func rememberExportInsideFolder(_ destination: URL) {
        guard let folderURL else { return }
        let parent = destination.deletingLastPathComponent()
            .standardizedFileURL.resolvingSymlinksInPath().path
        let root = folderURL.standardizedFileURL.resolvingSymlinksInPath().path
        guard parent == root else { return }

        let name = destination.lastPathComponent
        guard !state.exportedFiles.contains(name) else { return }
        state.exportedFiles.append(name)
        hasUnsavedChanges = true
        // Written even when the folder had no document yet. Opening a folder
        // leaves it untouched, but this action has just put a file in it, and
        // a record of that file is the only thing keeping the next open from
        // reading the export back in as a stack of pages.
        saveDocument()
    }

    func clearLastExport() {
        lastExport = nil
    }

    // MARK: - Command line tool

    private(set) var commandLineNotice: String?

    func noteCommandLineInstalled(at url: URL, isLikelyOnPath: Bool) {
        var text = "The “\(url.lastPathComponent)” command was installed at \(url.path).\n\nRun it with a folder: \(url.lastPathComponent) ~/Scans"
        if !isLikelyOnPath {
            text += "\n\nThat folder may not be on your PATH — add it to your shell profile to call the command by name."
        }
        commandLineNotice = text
    }

    func clearCommandLineNotice() {
        commandLineNotice = nil
    }

    func report(error message: String) {
        lastError = message
    }

    func clearError() {
        lastError = nil
    }

    // MARK: - Applying to the originals

    /// The single destructive action in the app: rewrites the source files
    /// with their crops and rotations baked in. Only ever called after an
    /// explicit confirmation.
    func applyToOriginals(pageIDs: Set<UUID>? = nil, makeBackup: Bool) async {
        guard let folderURL, !isLoading, !isExporting else { return }
        guard !OriginalsWriter.divide(state.pages, pageIDs: pageIDs).isEmpty else { return }
        cancelDetection()
        isExporting = true
        isApplying = true
        lastApplyResult = nil
        defer {
            isExporting = false
            isApplying = false
        }
        lastError = nil

        let pages = state.pages
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try OriginalsWriter.apply(
                    pages: pages, folder: folderURL,
                    makeBackup: makeBackup, pageIDs: pageIDs
                )
            }.value

            // The files now contain the crop, so keeping it in the state
            // would apply it a second time on the next export. Corners say the
            // same thing about a page that has already been pulled square, so
            // they go with it.
            for index in state.pages.indices where result.appliedPageIDs.contains(state.pages[index].id) {
                // A page that shared a scan with another one was given a file
                // of its own, and this is where it lives now — the document
                // has to follow it, or both pages would point at one file
                // again with a single framing between them.
                if let source = result.newSources[state.pages[index].id] {
                    state.pages[index].source = source
                }
                state.pages[index].crop = nil
                state.pages[index].rotation = 0
                state.pages[index].tilt = 0
                state.pages[index].quad = nil
                state.pages[index].composition = nil
                state.pages[index].isReset = true
                // The file is the shape now; holding the page to a format
                // would crop it a second time.
                state.pages[index].aspectRatio = nil
                detectedQuads[state.pages[index].id] = nil
            }
            // A combined PDF takes the place of the first of its pages, worked
            // out before any of them leave.
            let before = state.pages
            let mergeSlots: [(slot: Int, merged: OriginalsWriter.Merged)] = result.merged.compactMap { merged in
                guard let first = before.firstIndex(where: { $0.mergeGroup == merged.group }) else { return nil }
                let slot = before[..<first].filter { !result.removedPageIDs.contains($0.id) }.count
                return (slot, merged)
            }
            // Deleted pages leave the document, and the pages of a PDF that
            // lost some follow their own to where they sit now.
            for id in result.removedPageIDs { detectedQuads[id] = nil }
            state.pages.removeAll { result.removedPageIDs.contains($0.id) }
            for (slot, merged) in mergeSlots.sorted(by: { $0.slot > $1.slot }) {
                let pages = (0..<merged.pageCount).map { Page(source: SourceRef(file: merged.file, pdfPage: $0)) }
                state.pages.insert(contentsOf: pages, at: min(slot, state.pages.count))
            }
            for index in state.pages.indices {
                if let moved = result.movedSources[state.pages[index].source] {
                    state.pages[index].source = moved
                }
            }
            missingSources = missingSources.filter { source in state.pages.contains { $0.source == source } }

            ThumbnailProvider.shared.invalidate()
            SourceGeometry.shared.invalidate()
            await reloadSourceSizes()
            sourceRevision += 1
            // Kept up to date like any other edit, and never created by this:
            // a folder with no document has nothing that could crop the files
            // a second time, since its crops lived only in this window.
            scheduleSave()

            if !result.failures.isEmpty {
                lastError = "Some files could not be updated: \(result.failures.joined(separator: ", "))"
            }
            // A run that rewrote nothing has nothing to announce: saying
            // "changes applied" over a count of zero reads as success.
            if result.changedAnything { lastApplyResult = result }
        } catch {
            lastError = "Could not apply changes: \(error.localizedDescription)"
        }
    }

    /// Whether anything in the document would change a file if applied — the
    /// same question the Apply button and the closing prompt ask.
    var hasEditsToApply: Bool { !OriginalsWriter.divide(state.pages).isEmpty }

    /// How many things an apply of everything would do — files rewritten or
    /// created, pages deleted — for asking about it.
    var changesToApply: Int {
        let division = OriginalsWriter.divide(state.pages)
        return Set(division.applied.map(\.source.file)).count + division.spilled.count
            + division.removal.pageCount - division.merges.joined().count + division.merges.count
    }

    /// Applies everything on the way out of the window, backups kept, and
    /// answers whether it went through. A window closed this way asks nothing
    /// more: what mattered is in the files now, and the question about saving
    /// a document would only stand between the user and the closing they
    /// asked for.
    func applyBeforeClosing() async -> Bool {
        await applyToOriginals(makeBackup: true)
        guard lastError == nil else { return false }
        isClosingAfterApply = true
        return true
    }

    @ObservationIgnored private var isClosingAfterApply = false

    /// Set for the length of an apply, so the progress says which of the two
    /// long actions is running.
    private(set) var isApplying = false

    /// The last apply that rewrote something — shown as a brief checkmark
    /// over the window, then cleared.
    private(set) var lastApplyResult: OriginalsWriter.Result?

    func clearLastApplyResult() {
        lastApplyResult = nil
    }

    private func reloadSourceSizes() async {
        guard let folderURL else { return }
        let refs = state.pages.map(\.source)
        sourceSizes = await Task.detached(priority: .userInitiated) {
            var sizes: [SourceRef: CGSize] = [:]
            for ref in refs {
                sizes[ref] = SourceGeometry.shared.size(for: ref, in: folderURL)
            }
            return sizes
        }.value
    }

    /// A sensible default file name for the export panel.
    var suggestedExportName: String {
        let base = folderName.isEmpty ? "Scans" : folderName
        return "\(base).pdf"
    }

    // MARK: - Saving

    /// Whether the open folder holds a document. Until it does, nothing about
    /// the work is on disk and every save path stays its hand.
    private(set) var hasDocument = false

    var canSave: Bool { folderURL != nil && hasUnsavedChanges }

    /// The name a save would give the document, for asking about it.
    private var documentName: String {
        folderURL.map { StateStore.existingStateFile(in: $0)?.lastPathComponent
            ?? StateStore.documentName(for: $0) } ?? ""
    }

    /// Asked before work that was never written out is discarded. Left unset
    /// outside the running app: a test, or anything else without a screen,
    /// carries on rather than blocking on a modal nobody can answer.
    @ObservationIgnored
    var confirmDiscard: (
        (_ documentName: String, _ folderName: String, _ canCancel: Bool) -> UnsavedChangesPrompt.Answer
    )?

    /// Writes the document, creating it the first time. From then on edits
    /// keep it up to date on their own — the folder has said it wants to be
    /// remembered, and re-asking on every crop would be noise.
    func saveDocument() {
        guard let folderURL else { return }
        saveTask?.cancel()
        saveTask = nil
        do {
            try StateStore.save(state, to: folderURL)
            hasDocument = true
            hasUnsavedChanges = false
        } catch {
            lastError = "Could not save the document: \(error.localizedDescription)"
        }
    }

    /// Asks before work that was never written out is thrown away. Answers
    /// true when it is safe to carry on.
    func confirmDiscardingChanges(allowCancel: Bool = true) -> Bool {
        guard hasUnsavedChanges, !hasDocument, folderURL != nil, !isClosingAfterApply,
              let confirmDiscard else { return true }
        switch confirmDiscard(documentName, folderName, allowCancel) {
        case .save:
            saveDocument()
            return lastError == nil
        case .discard:
            return true
        case .cancel:
            return false
        }
    }

    /// Coalesces bursts of edits (e.g. a flurry of drags) into one write.
    private func scheduleSave() {
        hasUnsavedChanges = true
        // No document, nothing to keep up to date: the folder is untouched
        // until somebody asks for it to be saved.
        guard hasDocument else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self?.performSave()
        }
    }

    private func performSave() async {
        guard hasDocument, let folderURL else { return }
        let snapshot = state
        do {
            try await Task.detached(priority: .utility) {
                try StateStore.save(snapshot, to: folderURL)
            }.value
            if state == snapshot { hasUnsavedChanges = false }
        } catch {
            lastError = "Could not save changes: \(error.localizedDescription)"
        }
    }

    /// Flushes pending edits synchronously — used on quit, where an async
    /// write would not finish in time.
    func saveImmediately() {
        saveTask?.cancel()
        saveTask = nil
        guard hasUnsavedChanges, hasDocument, let folderURL else { return }
        do {
            try StateStore.save(state, to: folderURL)
            hasUnsavedChanges = false
        } catch {
            lastError = "Could not save changes: \(error.localizedDescription)"
        }
    }
}
