import SwiftUI

/// The window's toolbar: what concerns the whole document, and the format of
/// the pages at hand.
struct WorkspaceToolbar: ToolbarContent {
    let store: DocumentStore
    let targets: [UUID]
    @Binding var isEditingCustomRatio: Bool
    let onApply: () -> Void

    private var isEmpty: Bool { store.state.pages.isEmpty }

    var body: some ToolbarContent {
        ToolbarItem(placement: .status) {
            Group {
                if store.isDetectingEdges {
                    progress("Finding edges…")
                } else if store.isLevelling {
                    progress("Levelling…")
                } else {
                    Text(store.state.pages.count.counted("page"))
                        .monospacedDigit()
                }
            }
            // The toolbar draws its own capsule tight around the content;
            // without this the text sits flush against it.
            .padding(.horizontal, 8)
            .foregroundStyle(.secondary)
        }
        ToolbarItem {
            Button("Auto-Straighten All", systemImage: "wand.and.rays") {
                Task { await store.redetectEdgesOnAllPages() }
            }
            .disabled(isEmpty || store.isDetectingEdges || store.isBusy)
            .help("Find edges and straighten all pages; review before applying to originals")
        }
        ToolbarItem {
            AspectRatioMenu(store: store, targets: targets, isEditingCustom: $isEditingCustomRatio)
                .disabled(store.isBusy)
        }
        ToolbarItem {
            Button("Save", systemImage: "square.and.arrow.down") { store.saveDocument() }
                .disabled(!store.canSave)
                .help(
                    store.hasDocument
                        ? "Save changes to the document (⌘S)"
                        : "Write this folder's pages and crops to a document (⌘S)")
        }
        ToolbarItem {
            Button("Apply…", systemImage: "checkmark.circle", action: onApply)
                .labelStyle(.titleAndIcon)
                .disabled(!store.hasEditsToApply || store.isDetectingEdges || store.isBusy)
                .help("Apply all changes to the original files, including combined parts")
        }
        ToolbarItem {
            Button("Export…", systemImage: "square.and.arrow.up") { store.isPresentingExport = true }
                .disabled(!store.canExport)
                .help("Export the pages to a PDF or to files (⌘E)")
        }
        ToolbarItem {
            Menu {
                Toggle(
                    "Straighten Photographed Documents",
                    isOn: Binding(
                        get: { store.state.straightenByDefault },
                        set: { store.setStraightenByDefault($0) }
                    ))
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            .disabled(isEmpty || store.isBusy)
            .help("More options")
        }
        ToolbarItem {
            Button("Open Folder…", systemImage: "folder") { store.isPickingFolder = true }
                .disabled(store.isBusy)
                .help("Open another folder of scans (⌘O)")
        }
    }

    private func progress(_ text: String) -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(text)
        }
    }
}
