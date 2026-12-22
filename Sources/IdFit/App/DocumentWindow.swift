import AppKit
import SwiftUI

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
            .task { await start() }
            .background(
                WindowCloseGuard(
                    // Which window holds which folder, so a folder asked for
                    // again brings its window forward instead of opening a
                    // second.
                    onAttach: { OpenDocuments.shared.attach($0, to: store) },
                    shouldClose: mayClose
                )
            )
            .onDisappear {
                // The window is already going, so there is nothing to cancel
                // — but work that was never written out would go with it, and
                // that is worth one question.
                _ = store.confirmDiscardingChanges(allowCancel: false)
                store.saveImmediately()
            }
    }

    private func start() async {
        let documents = OpenDocuments.shared
        documents.register(store)
        // Lending the app a way to make windows. Any window can do it and the
        // action keeps working once this one has gone.
        documents.openWindow = { url in openWindow(value: url) }
        store.confirmDiscard = { documentName, folderName, canCancel in
            UnsavedChangesPrompt.ask(documentName: documentName, folderName: folderName, canCancel: canCancel)
        }
        if let folder {
            await store.openFolderOrParent(of: folder)
        } else if let waiting = documents.takePendingFolder() {
            // Handed over before there was any window to put it in — from
            // Finder or the command line as the app starts, or while it had
            // every window closed. Asked for from another app, so this window
            // comes forward now that it exists.
            NSApp.activate()
            await store.openFolderOrParent(of: waiting)
        }
    }

    /// Edits that never reached the files are offered to them before the window
    /// goes; answering Apply closes it once they are in.
    private func mayClose(_ close: @escaping @MainActor () -> Void) -> Bool {
        guard !store.isApplying else {
            // The files are being rewritten this very moment. The window stays
            // to say how that went.
            NSSound.beep()
            return false
        }
        switch ApplyBeforeClosingPrompt.askIfNeeded(about: store) {
        case .cancel:
            return false
        case .dontApply, nil:
            return true
        case .apply:
            Task {
                guard await store.applyBeforeClosing() else { return }
                try? await Task.sleep(for: AppliedBadge.timeToBeSeen)
                close()
            }
            return false
        }
    }
}

extension FocusedValues {
    /// The store the frontmost window is showing, which is what a menu command
    /// means when it says "this document".
    @Entry var documentStore: DocumentStore?
}
