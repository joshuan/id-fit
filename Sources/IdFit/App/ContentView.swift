import AppKit
import SwiftUI

/// What a window shows: the welcome screen, or the folder open in it.
struct ContentView: View {
    @Bindable var store: DocumentStore

    var body: some View {
        Group {
            if let folder = store.folderURL {
                WorkspaceView(store: store)
                    // Another folder is another workspace: a selection, or a
                    // page open in the editor, means nothing in it.
                    .id(folder)
            } else {
                WelcomeView(store: store)
            }
        }
        .disabled(store.isBusy)
        .overlay {
            switch store.activity {
            case .loading: BusyBadge(text: "Reading folder…")
            case .applying: BusyBadge(text: "Applying…")
            case .exporting: BusyBadge(text: "Exporting…")
            case .levelling, nil: EmptyView()
            }
        }
        // Roomy enough for the editor: a control bar, the page, and the
        // filmstrip all share the window now, and the bar's controls stop
        // fitting side by side below this.
        .frame(minWidth: 880, minHeight: 620)
        .fileImporter(isPresented: $store.isPickingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                Task { await store.openFolder(url) }
            }
        }
        .alert(
            notice?.title ?? "",
            isPresented: Binding(
                get: { notice != nil },
                set: { if !$0, let notice { dismiss(notice) } }
            ),
            presenting: notice
        ) { notice in
            if case .export(let export) = notice {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([export.url])
                    dismiss(notice)
                }
            }
            Button("OK", role: .cancel) { dismiss(notice) }
        } message: { notice in
            Text(notice.message)
        }
    }

    // MARK: - Notices

    /// Everything the window says once an action is over.
    ///
    /// One alert with a case per message, rather than one `.alert` modifier
    /// per message: several alerts attached to the same view do not reliably
    /// present. Which one appears depends on where it sits in the chain and
    /// the others are silently dropped, so they all share this one.
    ///
    /// Anything that concerns the app rather than this document — an update,
    /// say — is asked in an AppKit panel instead, or it would appear in every
    /// open window at once.
    private enum Notice {
        case failure(String)
        case export(FinishedExport)

        var title: String {
            switch self {
            case .failure: "Something went wrong"
            case .export: "Export finished"
            }
        }

        var message: String {
            switch self {
            case .failure(let text): text
            case .export(let export): export.summary
            }
        }
    }

    /// Only one can be shown at a time, so the order here is the order they
    /// get to speak in.
    private var notice: Notice? {
        // A failure speaks first: it is the reason nothing else happened, and
        // an export or an apply that goes wrong has nothing else to report.
        // Only for a window with a folder open — the welcome screen shows the
        // errors it can produce in place, and would otherwise say them twice.
        if store.folderURL != nil, let error = store.lastError { return .failure(error) }
        if let export = store.lastExport { return .export(export) }
        return nil
    }

    private func dismiss(_ notice: Notice) {
        switch notice {
        case .failure: store.clearError()
        case .export: store.clearLastExport()
        }
    }
}

/// Says what the window is waiting for, once the wait is long enough to notice:
/// most folders are read, and most files written, before anyone could.
private struct BusyBadge: View {
    let text: String
    @State private var isVisible = false

    var body: some View {
        ProgressView(text)
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .opacity(isVisible ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(250))
                isVisible = true
            }
    }
}
