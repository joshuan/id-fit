import AppKit
import SwiftUI
import UserNotifications

@main
struct IdFitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // One window, one folder. The value a window is opened with is the
        // folder to show in it; ⌘N opens one with nothing in it yet.
        WindowGroup(for: URL.self) { $folder in
            DocumentWindow(folder: folder)
        }
        // Launching opens nothing, a crash and a forced quit included: windows
        // macOS put back came back empty, on the welcome screen, and stood in
        // front of the folder that was actually being opened.
        .restorationBehavior(.disabled)
        // Files and folders from outside are the app delegate's to place. Left
        // to SwiftUI as well, a running app gained an empty window for every
        // one of them — and a cold start from Finder got no window at all.
        .handlesExternalEvents(matching: [])
        .commands { DocumentCommands() }
    }
}

/// A window and the document it holds. Each one owns its own store, so two
/// windows are two folders rather than two views of one.
struct DocumentWindow: View {
    let folder: URL?

    @State private var store = DocumentStore()
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ContentView(store: store)
            // What the File menu acts on: whichever window is in front.
            // Scene-scoped rather than view-scoped — `focusedValue` waits for
            // something inside the view to take keyboard focus, and a window
            // showing a grid of pages may never have any.
            .focusedSceneValue(\.documentStore, store)
            .task {
                let documents = OpenDocuments.shared
                documents.register(store)
                // Lending the app a way to make windows. Any window can do it
                // and the action keeps working once this one has gone.
                documents.openWindow = { url in openWindow(value: url) }
                store.confirmDiscard = { documentName, folderName, canCancel in
                    UnsavedChangesPrompt.ask(
                        documentName: documentName, folderName: folderName, canCancel: canCancel
                    )
                }
                if let folder {
                    await store.openFolderOrParent(of: folder)
                } else if let waiting = documents.takePendingFolder() {
                    // Handed over before there was any window to put it in —
                    // from Finder or the command line as the app starts, or
                    // while it had every window closed. Asked for from another
                    // app, so this window comes forward now that it exists.
                    NSApp.activate()
                    await store.openFolderOrParent(of: waiting)
                }
            }
            // Edits that never reached the files are offered to them before
            // the window goes; answering Apply closes it once they are in.
            .background(WindowCloseGuard(onAttach: { window in
                // Which window holds which folder, so a folder asked for again
                // brings its window forward instead of opening a second.
                OpenDocuments.shared.attach(window, to: store)
            }) { close in
                guard store.hasEditsToApply, !store.isExporting, !store.isLoading else { return true }
                switch ApplyBeforeClosingPrompt.ask(folderName: store.folderName, changeCount: store.changesToApply) {
                case .cancel:
                    return false
                case .dontApply:
                    return true
                case .apply:
                    Task {
                        guard await store.applyBeforeClosing() else { return }
                        // Long enough for the checkmark to be seen: the window
                        // is closing on the strength of it.
                        try? await Task.sleep(for: .seconds(1.2))
                        close()
                    }
                    return false
                }
            })
            .onDisappear {
                // The window is already going, so there is nothing to cancel
                // — but work that was never written out would go with it, and
                // that is worth one question.
                _ = store.confirmDiscardingChanges(allowCancel: false)
                store.saveImmediately()
            }
    }
}

/// The store the frontmost window is showing, which is what a menu command
/// means when it says "this document".
struct FocusedDocumentKey: FocusedValueKey {
    typealias Value = DocumentStore
}

extension FocusedValues {
    var documentStore: DocumentStore? {
        get { self[FocusedDocumentKey.self] }
        set { self[FocusedDocumentKey.self] = newValue }
    }
}

/// What the Page menu can do to the pages of the frontmost window.
///
/// Rotating and deleting act on "this page", and only the window knows which
/// that is — the one being framed, or the ones picked out in the grid. So the
/// window hands the menu a way to ask rather than the menu reaching in.
struct PageActions {
    var hasTargets: Bool
    /// "Delete" or "Restore", and how many pages.
    var deleteTitle: String
    var rotate: (Int) -> Void
    var toggleDeletion: () -> Void
    var partCount: Int?
    var setPartCount: (Int) -> Void
    var canCycleParts: Bool
    var cyclePartOrder: () -> Void
    /// ⌘A means whatever "all" is where the user stands: every page in the
    /// grid, the whole of the page in the editor.
    var selectAllTitle: String
    var canSelectAll: Bool
    var selectAll: () -> Void
    var duplicateTitle: String
    var duplicate: () -> Void
    /// Any page that is neither straightened nor composed can be levelled.
    var canLevel: Bool
    var level: () -> Void
    var canZoomIn: Bool
    var canZoomOut: Bool
    /// One step in (+1) or out (−1) — the grid's pages or the editor's page;
    /// nil is the usual size.
    var zoom: (Int?) -> Void
    var mergeTitle: String
    var merge: () -> Void
}

struct FocusedPageActionsKey: FocusedValueKey {
    typealias Value = PageActions
}

extension FocusedValues {
    var pageActions: PageActions? {
        get { self[FocusedPageActionsKey.self] }
        set { self[FocusedPageActionsKey.self] = newValue }
    }
}

struct DocumentCommands: Commands {
    @FocusedValue(\.documentStore) private var store
    @FocusedValue(\.pageActions) private var pages

    var body: some Commands {
        // A menu of its own rather than items in a toolbar menu: a key
        // equivalent belongs in the menu bar, where macOS looks for it and
        // where somebody can find out that it exists.
        CommandMenu("Page") {
            ForEach(1...4, id: \.self) { count in
                Toggle(count == 1 ? "1 Part" : "\(count) Parts", isOn: Binding(
                    get: { pages?.partCount == count },
                    set: { _ in pages?.setPartCount(count) }
                ))
                .keyboardShortcut(KeyEquivalent(Character(String(count))), modifiers: [])
                .disabled(pages?.partCount == nil)
            }
            Button("Cycle Part Order") { pages?.cyclePartOrder() }
                .keyboardShortcut("c", modifiers: [])
                .disabled(pages?.canCycleParts != true)
            Divider()
            // ⌘A itself belongs to Edit > Select All, below; this names what
            // it does here.
            Button(pages?.selectAllTitle ?? "Select All Pages") { pages?.selectAll() }
                .disabled(pages?.canSelectAll != true)
            Button(pages?.duplicateTitle ?? "Duplicate Page") { pages?.duplicate() }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(pages?.hasTargets != true)
            // ⌘P, P for PDF. The app prints nothing, so the key is free.
            Button(pages?.mergeTitle ?? "Combine into PDF") { pages?.merge() }
                .keyboardShortcut("p", modifiers: .command)
                .disabled(pages?.hasTargets != true)
            Divider()
            // ⌘T, T for text: an L beside ⌘L that turns the page a quarter
            // was one modifier away from the wrong action.
            Button("Level by Text") { pages?.level() }
                .keyboardShortcut("t", modifiers: .command)
                .disabled(pages?.canLevel != true)
            Button("Rotate Left") { pages?.rotate(-90) }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(pages?.hasTargets != true)
            Button("Rotate Right") { pages?.rotate(90) }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(pages?.hasTargets != true)
            Divider()
            Button(pages?.deleteTitle ?? "Delete Page", role: .destructive) {
                pages?.toggleDeletion()
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(pages?.hasTargets != true)
        }
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") {
                Task { await UpdateController.shared.checkNow() }
            }
            Button("Install Command Line Tool…") { installCommandLineTool() }
                .disabled(store == nil)
        }
        // Left alone: SwiftUI's own "New Window" belongs here, and so does the
        // window's Close.
        CommandGroup(after: .newItem) {
            Button("Open Folder…") { store?.isPickingFolder = true }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(store == nil)
            // SwiftUI leaves the File menu without a Close of its own, and a
            // window that cannot be closed from the menu is not a window.
            // Routed through the window's close guard, which asks about
            // pending edits; down the responder chain only when there is no
            // window to name, `keyWindow` being nil while the app is inactive.
            Button("Close") {
                if let window = NSApp.keyWindow ?? NSApp.mainWindow {
                    CloseInterceptor.requestClose(window)
                } else {
                    NSApp.sendAction(#selector(NSWindow.performClose(_:)), to: nil, from: nil)
                }
            }
            .keyboardShortcut("w", modifiers: .command)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save") { store?.saveDocument() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(store?.canSave != true)
        }
        // Printing is not something the app does, and ⌘P is combining.
        CommandGroup(replacing: .printItem) {}
        // The system's Select All goes to whatever holds focus, and once the
        // grid could hold focus it took ⌘A and did nothing with it. Text being
        // edited still gets it; everywhere else it means the pages.
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil) }
                .keyboardShortcut("x", modifiers: .command)
            Button("Copy") { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) }
                .keyboardShortcut("c", modifiers: .command)
            Button("Paste") { NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) }
                .keyboardShortcut("v", modifiers: .command)
            Button("Select All") {
                if NSApp.keyWindow?.firstResponder is NSText {
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                } else {
                    pages?.selectAll()
                }
            }
            .keyboardShortcut("a", modifiers: .command)
        }
        CommandGroup(before: .toolbar) {
            Button("Zoom In") { pages?.zoom(1) }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(pages?.canZoomIn != true)
            Button("Zoom Out") { pages?.zoom(-1) }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(pages?.canZoomOut != true)
            Button("Actual Size") { pages?.zoom(nil) }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(pages == nil)
            Divider()
        }
        CommandGroup(replacing: .importExport) {
            Button("Export…") { store?.isPresentingExport = true }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(store == nil || store?.state.pages.isEmpty != false || store?.isExporting == true)
        }
    }

    private func installCommandLineTool() {
        guard let store else { return }
        switch CommandLineInstaller.run() {
        case .cancelled:
            break
        case .installed(let url, let isLikelyOnPath):
            store.noteCommandLineInstalled(at: url, isLikelyOnPath: isLikelyOnPath)
        case .failed(let message):
            store.report(error: "Could not install the command line tool: \(message)")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private let serviceProvider = ServiceProvider()

    func applicationDidFinishLaunching(_ notification: Notification) {
        serviceProvider.onOpen = { [weak self] url in
            self?.open(url)
        }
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
           FileManager.default.fileExists(atPath: path) {
            Task { @MainActor in self.open(URL(fileURLWithPath: path)) }
        }

        Task { await UpdateController.shared.checkIfDue() }
    }

    /// Closing the last window leaves the app running, as a document app
    /// should: the folders opened before are one ⌘N away.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Quitting with a folder that was never saved would take the work with
    /// it, so every window gets asked.
    ///
    /// Edits that never reached the files are offered to them first, window by
    /// window, the same question closing one window asks. Those answered with
    /// Apply are applied before the app lets go, and a failure among them
    /// keeps it running, with the error on screen.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let documents = OpenDocuments.shared
        var toApply: [DocumentStore] = []
        for store in documents.stores where store.hasEditsToApply && !store.isExporting && !store.isLoading {
            switch ApplyBeforeClosingPrompt.ask(folderName: store.folderName, changeCount: store.changesToApply) {
            case .cancel: return .terminateCancel
            case .dontApply: break
            case .apply: toApply.append(store)
            }
        }
        guard documents.confirmClosingAll(except: toApply) else { return .terminateCancel }
        guard !toApply.isEmpty else { return .terminateNow }
        Task {
            var succeeded = true
            for store in toApply where !(await store.applyBeforeClosing()) {
                succeeded = false
            }
            if succeeded { try? await Task.sleep(for: .seconds(1.2)) }
            NSApp.reply(toApplicationShouldTerminate: succeeded)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        OpenDocuments.shared.saveAll()
    }

    /// The Services menu, and the folder named on the command line at launch.
    /// Finder's own "Open With" does not come through here — SwiftUI takes
    /// that one straight to a window.
    ///
    /// A folder gets a window of its own, the way opening a document does,
    /// unless it is already open in one.
    /// Finder's *Open With*, `open -a`, and a file dropped on the Dock icon.
    ///
    /// Taken here rather than by SwiftUI: a `WindowGroup` that presents a value
    /// makes no window for a file it is asked to open when it has none open,
    /// so a cold start from Finder left the app running with no window at all.
    /// Several files from one folder are one folder.
    func application(_ application: NSApplication, open urls: [URL]) {
        var seen: Set<URL> = []
        for url in urls {
            let folder = Self.folder(for: url)
            guard seen.insert(folder.standardizedFileURL).inserted else { continue }
            open(folder)
        }
    }

    /// A file opens the folder it is in.
    private static func folder(for url: URL) -> URL {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        return exists && !isDirectory.boolValue ? url.deletingLastPathComponent() : url
    }

    /// Always brought to the front: it was asked for from another app, and a
    /// window opened behind Finder reads as nothing having happened.
    private func open(_ url: URL) {
        let folder = Self.folder(for: url)
        let documents = OpenDocuments.shared
        NSApp.activate()
        if let store = documents.window(showing: folder) {
            documents.bringToFront(store)
            return
        }
        // A window still on the welcome screen is waiting for exactly this.
        if let store = documents.welcomeStore {
            documents.bringToFront(store)
            Task { await store.openFolder(folder) }
            return
        }
        guard documents.hasVisibleWindow, let openWindow = documents.openWindow else {
            // No window to make one from: none made yet, as the app starts to
            // open a file, or every one closed — and the action a closed window
            // lent is no longer heard. One is asked for, and takes this folder.
            documents.pendingFolder = folder
            Task { @MainActor in Self.makeFirstWindow() }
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
        await MainActor.run { self.handle(action) }
    }

    private func handle(_ action: UpdateNotifier.Action) {
        switch action {
        case .install:
            Task { await UpdateController.shared.installLatest() }
        case .show:
            NSApp.activate(ignoringOtherApps: true)
            Task { await UpdateController.shared.showLatest() }
        }
    }
}

/// Backs the "Open Folder in ID Fit" entry in the Services menu, which Finder
/// shows when a folder is right-clicked.
@MainActor
final class ServiceProvider: NSObject {
    var onOpen: ((URL) -> Void)?

    @objc func openFolder(
        _ pasteboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>?
    ) {
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL],
              let url = urls.first else {
            error?.pointee = "No folder was passed to ID Fit." as NSString
            return
        }
        onOpen?(url)
    }
}

