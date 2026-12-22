import AppKit
import UserNotifications

/// What arrives from outside the app's own windows: files and folders to open,
/// the request to quit, and answers to notifications.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let serviceProvider = ServiceProvider()

    func applicationDidFinishLaunching(_ notification: Notification) {
        serviceProvider.onOpen = { [weak self] url in self?.open(url) }
        NSApp.servicesProvider = serviceProvider
        NSUpdateDynamicServices()

        UNUserNotificationCenter.current().delegate = self
        UpdateNotifier.registerCategory()
        UpdateController.shared.confirmRestart = {
            let documents = OpenDocuments.shared
            guard documents.confirmClosingAll() else { return false }
            documents.saveAll()
            return true
        }

        // Dev convenience: `open IdFit.app --args /path/to/folder`. It goes
        // the way a file from Finder does: a path among the arguments keeps
        // SwiftUI from making its first window, so leaving it pending for
        // that window left the app with none.
        if let path = CommandLine.arguments.dropFirst().first,
            FolderScanner.folder(for: URL(fileURLWithPath: path)) != nil
        {
            Task { self.open(URL(fileURLWithPath: path)) }
        }

        Task { await UpdateController.shared.checkIfDue() }
    }

    /// Closing the last window leaves the app running, as a document app
    /// should: the folders opened before are one ⌘N away.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: - Quitting

    /// Quitting with a folder that was never saved would take the work with
    /// it, so every window gets asked.
    ///
    /// Edits that never reached the files are offered to them first, window by
    /// window, the same question closing one window asks. Those answered with
    /// Apply are applied before the app lets go, an apply already under way is
    /// waited for, and a failure among them keeps the app running, with the
    /// error on screen.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let documents = OpenDocuments.shared
        var toApply: [DocumentStore] = []
        for store in documents.stores {
            switch ApplyBeforeClosingPrompt.askIfNeeded(about: store) {
            case .cancel: return .terminateCancel
            case .dontApply, nil: break
            case .apply: toApply.append(store)
            }
        }
        guard documents.confirmClosingAll(except: toApply) else { return .terminateCancel }

        let applying = documents.stores.filter(\.isApplying)
        guard !toApply.isEmpty || !applying.isEmpty else { return .terminateNow }
        Task {
            var succeeded = true
            for store in applying where !(await store.finishApplying()) { succeeded = false }
            for store in toApply where !(await store.applyBeforeClosing()) { succeeded = false }
            if succeeded { try? await Task.sleep(for: AppliedBadge.timeToBeSeen) }
            NSApp.reply(toApplicationShouldTerminate: succeeded)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        OpenDocuments.shared.saveAll()
    }

    // MARK: - Opening

    /// Finder's *Open With*, `open -a`, and a file dropped on the Dock icon.
    ///
    /// Taken here rather than by SwiftUI: a `WindowGroup` that presents a value
    /// makes no window for a file it is asked to open when it has none open,
    /// so a cold start from Finder left the app running with no window at all.
    /// Several files from one folder are one folder.
    func application(_ application: NSApplication, open urls: [URL]) {
        var seen: Set<URL> = []
        for url in urls {
            let folder = FolderScanner.folder(for: url) ?? url
            guard seen.insert(folder.standardizedFileURL).inserted else { continue }
            open(folder)
        }
    }

    /// Where every folder from outside ends up, the Services menu and the
    /// command line included: in the window already showing it, in one still on
    /// the welcome screen, or in a window of its own.
    ///
    /// Always brought to the front: it was asked for from another app, and a
    /// window opened behind Finder reads as nothing having happened.
    private func open(_ url: URL) {
        let folder = FolderScanner.folder(for: url) ?? url
        let documents = OpenDocuments.shared
        NSApp.activate()
        if let store = documents.store(showing: folder) {
            documents.bringToFront(store)
            return
        }
        // A window still on the welcome screen is waiting for exactly this.
        if let store = documents.welcomeStore {
            documents.bringToFront(store)
            Task { await store.openFolderOrParent(of: folder) }
            return
        }
        guard documents.hasVisibleWindow, let openWindow = documents.openWindow else {
            // No window to make one from: none made yet, as the app starts to
            // open a file, or every one closed — and the action a closed window
            // lent is no longer heard. One is asked for, and takes this folder.
            documents.pendingFolder = folder
            Task { Self.makeFirstWindow() }
            return
        }
        openWindow(folder)
    }

    /// The File menu's New Window, which is the one way to make a SwiftUI
    /// window without a window to make it from.
    private static func makeFirstWindow() {
        guard !OpenDocuments.shared.hasVisibleWindow else { return }
        for item in NSApp.mainMenu?.items ?? [] {
            guard let menu = item.submenu,
                let index = menu.items.firstIndex(where: {
                    $0.keyEquivalent == "n" && $0.keyEquivalentModifierMask == .command
                })
            else { continue }
            menu.performActionForItem(at: index)
            return
        }
    }
}

// MARK: - Notifications

extension AppDelegate: UNUserNotificationCenterDelegate {
    /// The update check runs at launch, when the app is the frontmost thing on
    /// screen — and macOS hides notifications from the frontmost app unless it
    /// says otherwise.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        // Read here rather than on the main actor: the response itself cannot
        // cross, but what it asks for can.
        guard let action = UpdateNotifier.action(for: response) else { return }
        await handle(action)
    }

    private func handle(_ action: UpdateNotifier.Action) {
        switch action {
        case .install:
            Task { await UpdateController.shared.installLatest() }
        case .show:
            NSApp.activate()
            Task { await UpdateController.shared.showLatest() }
        }
    }
}
