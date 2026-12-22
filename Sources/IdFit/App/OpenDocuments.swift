import AppKit

/// Every document window that is currently open.
///
/// One window is one folder, so the app itself owns no document — but it still
/// has to reach them: a folder arriving from Finder needs to know whether it
/// is already open somewhere, and quitting has to ask each window in turn.
///
/// The references are weak and nothing is ever unregistered by hand. A window
/// that closes lets go of its store, which drops out of here by itself —
/// whereas hanging that on the view's disappearing removed stores that were
/// still very much alive, SwiftUI being free to take a view down and put an
/// identical one back up.
@MainActor
final class OpenDocuments {
    static let shared = OpenDocuments()

    private struct Entry {
        weak var store: DocumentStore?
        weak var window: NSWindow?

        /// A store can outlive its window for a moment after it closes, and a
        /// folder handed to it then would open where nobody can see it.
        @MainActor var isOnScreen: Bool { window?.isVisible == true }
    }

    private var entries: [Entry] = []

    var stores: [DocumentStore] { entries.compactMap(\.store) }

    func register(_ store: DocumentStore) {
        entries.removeAll { $0.store == nil }
        guard !entries.contains(where: { $0.store === store }) else { return }
        entries.append(Entry(store: store))
    }

    func attach(_ window: NSWindow, to store: DocumentStore) {
        register(store)
        guard let index = entries.firstIndex(where: { $0.store === store }) else { return }
        entries[index].window = window
    }

    // MARK: - Finding a window

    /// Whether any document window is on screen.
    var hasVisibleWindow: Bool { entries.contains(where: \.isOnScreen) }

    /// A window that has no folder yet and is not about to get one.
    var welcomeStore: DocumentStore? {
        entries.first { $0.isOnScreen && $0.store?.folderURL == nil && $0.store?.isLoading == false }?.store
    }

    func store(showing folder: URL) -> DocumentStore? {
        entries.first { $0.isOnScreen && $0.store?.folderURL?.isSameFile(as: folder) == true }?.store
    }

    func bringToFront(_ store: DocumentStore) {
        entries.first { $0.store === store }?.window?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Making a window

    /// Making a window is something only SwiftUI can do, so a window lends the
    /// app the ability. The action outlives the view that handed it over.
    var openWindow: ((URL) -> Void)?

    /// A folder that arrived before there was any window to put it in — from
    /// Finder or the command line as the app starts. Kept here rather than on
    /// the app delegate: SwiftUI stands its own object in as `NSApp.delegate`,
    /// so a window asking the delegate for it was asking nobody, and the folder
    /// was dropped on the floor.
    var pendingFolder: URL?

    /// Handed to the first window to appear.
    func takePendingFolder() -> URL? {
        defer { pendingFolder = nil }
        return pendingFolder
    }

    // MARK: - Closing

    /// Asks every window about work that was never written out. One "Cancel"
    /// stops whatever was about to happen.
    ///
    /// The windows in `except` are being applied on the way out, and are not
    /// asked about saving on top of that.
    func confirmClosingAll(except applying: [DocumentStore] = []) -> Bool {
        for store in stores where !applying.contains(where: { $0 === store }) {
            guard store.confirmDiscardingChanges() else { return false }
        }
        return true
    }

    func saveAll() {
        for store in stores { store.saveImmediately() }
    }
}
