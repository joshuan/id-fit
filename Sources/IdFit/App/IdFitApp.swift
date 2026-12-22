import SwiftUI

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
