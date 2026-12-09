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

    private struct Weak {
        weak var store: DocumentStore?
    }

    private var registered: [Weak] = []

    private struct WeakWindow {
        weak var window: NSWindow?
    }

    private var windows: [ObjectIdentifier: WeakWindow] = [:]

    func attach(_ window: NSWindow, to store: DocumentStore) {
        windows[ObjectIdentifier(store)] = WeakWindow(window: window)
    }

    /// A store can outlive its window for a moment after it closes, and a
    /// folder handed to it then would open where nobody can see it.
    private func isOnScreen(_ store: DocumentStore) -> Bool {
        windows[ObjectIdentifier(store)]?.window?.isVisible == true
    }

    /// Whether any document window is on screen.
    var hasVisibleWindow: Bool {
        windows.values.contains { $0.window?.isVisible == true }
    }

    func bringToFront(_ store: DocumentStore) {
        windows[ObjectIdentifier(store)]?.window?.makeKeyAndOrderFront(nil)
    }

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

    /// A window that has no folder yet and is not about to get one.
    var welcomeStore: DocumentStore? {
        stores.first { isOnScreen($0) && $0.folderURL == nil && !$0.isLoading }
    }

    /// Making a window is something only SwiftUI can do, so a window lends the
    /// app the ability. The action outlives the view that handed it over.
    var openWindow: ((URL) -> Void)?

    var stores: [DocumentStore] {
        registered.compactMap(\.store)
    }

    func register(_ store: DocumentStore) {
        registered.removeAll { $0.store == nil }
        guard !registered.contains(where: { $0.store === store }) else { return }
        registered.append(Weak(store: store))
    }

    func window(showing folder: URL) -> DocumentStore? {
        let wanted = folder.standardizedFileURL.resolvingSymlinksInPath()
        return stores.first {
            isOnScreen($0) && $0.folderURL?.standardizedFileURL.resolvingSymlinksInPath() == wanted
        }
    }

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
        for store in stores {
            store.saveImmediately()
        }
    }
}
