import CoreGraphics
import Foundation
import Observation

/// The source of truth for one open folder: which it is, the state of its
/// document, and everything that happens to either.
///
/// Three rules hold the rest of the app up, and each is kept in one place:
///
/// - every edit goes through `edit`, which refuses it while the pages' files
///   are changing underneath and records it as work to be saved;
/// - every write of the document goes through `writeDocument`;
/// - every long action runs inside `during`, so the window knows what it is
///   waiting for and two of them can never overlap.
///
/// What an edit *means* is the model's business (`Page`, `ProjectState`); what
/// happens to files is the services'. This object only brings the two together.
@MainActor @Observable
final class DocumentStore {
    private(set) var folderURL: URL?
    private(set) var state = ProjectState()
    private(set) var missingSources: Set<SourceRef> = []
    /// Displayed pixel size of every readable source, prefetched on open so
    /// that crop math stays synchronous.
    private(set) var sourceSizes: [SourceRef: CGSize] = [:]
    /// Counts up whenever the files behind the pages may have changed, so that
    /// pictures of them are drawn again.
    private(set) var sourceRevision = 0

    /// Corners found by detection, and the pass that looks for them.
    let detection = EdgeDetection()
    let recentFolders: RecentFolderList

    /// Drive the folder picker from menu commands as well as from the views.
    var isPickingFolder = false
    var isPresentingExport = false
    /// Options for the next export, remembered within the session.
    var exportOptions = ExportOptions()

    var folderName: String { folderURL?.lastPathComponent ?? "" }

    @ObservationIgnored private let autosaveDelay: Duration

    init(recentFolders: RecentFolderList = .shared, autosaveDelay: Duration = .milliseconds(400)) {
        self.recentFolders = recentFolders
        self.autosaveDelay = autosaveDelay
    }

    // MARK: - What it is busy with

    /// The long actions, of which there is one at a time.
    enum Activity {
        case loading, exporting, applying, levelling
    }

    private(set) var activity: Activity?

    var isLoading: Bool { activity == .loading }
    var isApplying: Bool { activity == .applying }
    var isLevelling: Bool { activity == .levelling }
    /// Whether the window should wait: files are being read or written.
    /// Reading a page's text only looks at them, and nothing has to stop.
    var isBusy: Bool { activity != nil && activity != .levelling }

    /// Runs a long action, starting with the messages of the one before gone.
    /// The caller has made sure that nothing else is running.
    func during<Outcome>(_ activity: Activity, _ work: () async -> Outcome) async -> Outcome {
        self.activity = activity
        defer { self.activity = nil }
        lastError = nil
        lastExport = nil
        lastApplyResult = nil
        return await work()
    }

    // MARK: - What it has to say

    private(set) var lastError: String?
    /// The last successful export, so the window can offer to reveal it.
    private(set) var lastExport: FinishedExport?
    /// The last apply that rewrote something — shown as a brief checkmark over
    /// the window, then cleared.
    private(set) var lastApplyResult: ApplyResult?

    func report(error message: String) { lastError = message }
    func report(_ export: FinishedExport) { lastExport = export }
    func clearError() { lastError = nil }
    func clearLastExport() { lastExport = nil }
    func clearLastApplyResult() { lastApplyResult = nil }

    // MARK: - Opening

    @ObservationIgnored private var openTask: Task<Void, Never>?

    /// Opens whatever the URL points at: a folder directly, a file by way of
    /// the folder holding it.
    func openFolderOrParent(of url: URL) async {
        guard let folder = FolderScanner.folder(for: url) else {
            lastError = "There is nothing at \(url.path)."
            return
        }
        await openFolder(folder)
    }

    /// Opens run one at a time: requests can arrive from several places at
    /// once, and interleaving them would mix one folder's pages with another's
    /// sizes.
    func openFolder(_ url: URL) async {
        let previous = openTask
        let task = Task { [weak self] in
            await previous?.value
            await self?.performOpen(url)
        }
        openTask = task
        await task.value
    }

    private func performOpen(_ url: URL) async {
        // Work that was never saved would go with the folder being left, so
        // ask before leaving it.
        guard !isBusy, confirmDiscardingChanges() else { return }
        detection.cancel()
        saveImmediately()
        await during(.loading) { await load(url) }
    }

    private func load(_ url: URL) async {
        let discovered = await Task.detached(priority: .userInitiated) {
            FolderScanner.discoverSources(in: url)
        }.value

        let loaded: ProjectState
        do {
            loaded = try StateStore.load(from: url) ?? ProjectState()
        } catch {
            // A document that cannot be read must never be silently
            // overwritten — the user may have edits from another machine in it.
            lastError = "Could not open folder: \(error.localizedDescription)"
            return
        }
        // Our own exports live in the folder but are not pages of it.
        let generated = Set(loaded.exportedFiles)
        let scans = discovered.filter { !generated.contains($0.file) }

        folderURL = url
        detection.forgetAll()
        state = loaded.reconciled(with: scans)
        missingSources = state.missingSources(given: scans)
        sourceRevision += 1
        hasDocument = StateStore.existingStateFile(in: url) != nil
        // A folder opened for the first time holds pages, none of which is on
        // disk yet — which is exactly what "unsaved" means.
        hasUnsavedChanges = !hasDocument
        isClosingAfterApply = false
        recentFolders.add(url)
        await reloadSourceSizes()

        state.version = ProjectState.currentVersion
        for index in state.pages.indices {
            state.pages[index].restoreConsistency(sourceSize: sourceSizes[state.pages[index].source])
        }
        // Opening a folder writes nothing into it. Only a folder that already
        // has a document gets kept up to date — including one still kept by the
        // old hidden dotfile, which is written out as a visible document even
        // when nothing else changed, or it would keep its dotfile forever for
        // want of an unrelated edit.
        if hasDocument, state != loaded || StateStore.usesLegacyDocument(in: url) {
            writeDocument()
        }
    }

    private func reloadSourceSizes() async {
        guard let folderURL else { return }
        let sources = Set(state.pages.map(\.source))
        sourceSizes = await Task.detached(priority: .userInitiated) {
            var sizes: [SourceRef: CGSize] = [:]
            for source in sources { sizes[source] = SourceGeometry.shared.size(for: source, in: folderURL) }
            return sizes
        }.value
    }

    // MARK: - Editing

    /// The one door every edit of the document goes through.
    ///
    /// Shut while a folder is being read or an apply is rewriting its files: a
    /// menu shortcut reaches the document however disabled the window looks,
    /// and an edit made of a scan that is just being cropped would be applied
    /// to the cropped one. Answers whether anything changed.
    @discardableResult
    func edit(_ change: (inout ProjectState) -> Void) -> Bool {
        guard !isLoading, !isApplying else { return false }
        var edited = state
        change(&edited)
        guard edited != state else { return false }
        state = edited
        noteChange()
        return true
    }

    /// Edits these pages, each handed over with the pixel size of its scan —
    /// nil while the file is missing.
    @discardableResult
    func editPages(_ ids: some Collection<UUID>, _ change: (inout Page, CGSize?) -> Void) -> Bool {
        let wanted = Set(ids)
        return edit { state in
            for index in state.pages.indices where wanted.contains(state.pages[index].id) {
                change(&state.pages[index], sourceSizes[state.pages[index].source])
            }
        }
    }

    /// Forgets pages whose files are gone, or all but these of them.
    func forgetMissingPages(_ ids: Set<UUID>? = nil) {
        edit { state in
            state.pages.removeAll { missingSources.contains($0.source) && ids?.contains($0.id) ?? true }
        }
        missingSources.formIntersection(state.pages.map(\.source))
    }

    // MARK: - Applying to the originals

    @ObservationIgnored private var applyTask: Task<Bool, Never>?

    var applyPlan: ApplyPlan { ApplyPlan(state.pages) }

    /// Whether anything in the document would change a file if applied — the
    /// same question the Apply button and the closing prompt ask.
    var hasEditsToApply: Bool { !applyPlan.isEmpty }

    /// The same, of an apply to these pages alone.
    func hasEditsToApply(pageIDs: Set<UUID>) -> Bool { !ApplyPlan(state.pages, applying: pageIDs).isEmpty }

    /// The single destructive action in the app: rewrites the source files
    /// with their edits baked in. Only ever called after an explicit
    /// confirmation. Answers whether everything asked for went through.
    @discardableResult
    func applyToOriginals(pageIDs: Set<UUID>? = nil, makeBackup: Bool) async -> Bool {
        guard let folderURL, !isBusy else { return false }
        let pages = state.pages
        guard !ApplyPlan(pages, applying: pageIDs).isEmpty else { return true }
        detection.cancel()

        let task = Task {
            await during(.applying) {
                let run = await Task.detached(priority: .userInitiated) {
                    Swift.Result {
                        try OriginalsWriter.apply(
                            pages: pages, folder: folderURL, makeBackup: makeBackup, pageIDs: pageIDs
                        )
                    }
                }.value
                switch run {
                case .success(let result):
                    return await follow(result)
                case .failure(let error):
                    lastError = "Could not apply changes: \(error.localizedDescription)"
                    return false
                }
            }
        }
        applyTask = task
        return await task.value
    }

    /// Brings the document in step with the files just written.
    private func follow(_ result: ApplyResult) async -> Bool {
        state.follow(result)
        for id in result.appliedPageIDs.union(result.removedPageIDs) { detection.forget(id) }
        missingSources.formIntersection(state.pages.map(\.source))
        // On disk at once, not when an autosave comes round to it: until then
        // the document still asks for crops its files already carry. Never
        // created by this — a folder with no document has nothing that could
        // crop the files a second time.
        hasUnsavedChanges = true
        saveImmediately()

        ThumbnailProvider.shared.invalidate()
        SourceGeometry.shared.invalidate()
        await reloadSourceSizes()
        sourceRevision += 1

        // A run that rewrote nothing has nothing to announce: a checkmark over
        // a count of zero reads as success.
        if result.changedAnything { lastApplyResult = result }
        guard result.failures.isEmpty else {
            lastError = "Some files could not be updated: \(result.failures.joined(separator: ", "))"
            return false
        }
        return lastError == nil
    }

    /// Waits for an apply under way and answers how it went. Quitting in the
    /// middle of one would leave files cropped that the document still asks to
    /// crop.
    func finishApplying() async -> Bool {
        guard isApplying, let applyTask else { return true }
        return await applyTask.value
    }

    @ObservationIgnored private var isClosingAfterApply = false

    /// Applies everything on the way out of the window, backups kept, and
    /// answers whether it went through. A window closed this way asks nothing
    /// more: what mattered is in the files now, and the question about saving a
    /// document would only stand between the user and the closing they asked
    /// for. Any edit made after all brings the question back.
    func applyBeforeClosing() async -> Bool {
        guard await applyToOriginals(makeBackup: true) else { return false }
        isClosingAfterApply = true
        return true
    }

    // MARK: - Saving

    /// Whether the open folder holds a document. Until it does, nothing about
    /// the work is on disk and every save path stays its hand.
    private(set) var hasDocument = false
    private(set) var hasUnsavedChanges = false

    var canSave: Bool { folderURL != nil && hasUnsavedChanges && !isBusy }

    @ObservationIgnored private var autosave: Task<Void, Never>?

    /// What to do with work that was never written out.
    enum UnsavedWork { case save, discard, cancel }

    /// Asked before such work is discarded. Left unset outside the running app:
    /// a test, or anything else without a screen, carries on rather than
    /// blocking on a modal nobody can answer.
    @ObservationIgnored
    var confirmDiscard: ((_ documentName: String, _ folderName: String, _ canCancel: Bool) -> UnsavedWork)?

    /// Records an edit, and keeps an existing document up to date with it.
    /// Bursts — a flurry of drags — become one write.
    private func noteChange() {
        hasUnsavedChanges = true
        isClosingAfterApply = false
        // No document, nothing to keep up to date: the folder is untouched
        // until somebody asks for it to be saved.
        guard hasDocument else { return }
        autosave?.cancel()
        autosave = Task { [weak self, autosaveDelay] in
            try? await Task.sleep(for: autosaveDelay)
            guard !Task.isCancelled else { return }
            self?.saveImmediately()
        }
    }

    /// Writes the document, creating it the first time. From then on edits keep
    /// it up to date on their own — the folder has said it wants to be
    /// remembered, and re-asking on every crop would be noise.
    @discardableResult
    func saveDocument() -> Bool { writeDocument() }

    /// Writes pending edits to a document that already exists.
    func saveImmediately() {
        guard hasUnsavedChanges, hasDocument else { return }
        writeDocument()
    }

    /// The one place the document is written.
    ///
    /// Here and now rather than in the background: it is a few kilobytes, and
    /// a write still on its way when the next one starts could land last and
    /// put the older state on disk.
    @discardableResult
    private func writeDocument() -> Bool {
        guard let folderURL else { return false }
        autosave?.cancel()
        autosave = nil
        do {
            try StateStore.save(state, to: folderURL)
            hasDocument = true
            hasUnsavedChanges = false
            return true
        } catch {
            lastError = "Could not save the document: \(error.localizedDescription)"
            return false
        }
    }

    /// Asks before work that was never written out is thrown away. Answers
    /// true when it is safe to carry on.
    func confirmDiscardingChanges(allowCancel: Bool = true) -> Bool {
        guard hasUnsavedChanges, !hasDocument, let folderURL, !isClosingAfterApply,
            let confirmDiscard
        else { return true }
        switch confirmDiscard(StateStore.documentName(for: folderURL), folderName, allowCancel) {
        case .save: return saveDocument()
        case .discard: return true
        case .cancel: return false
        }
    }
}
