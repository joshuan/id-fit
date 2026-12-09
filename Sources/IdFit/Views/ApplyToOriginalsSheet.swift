import SwiftUI

/// Confirmation for the only action that touches the user's source files.
struct ApplyToOriginalsSheet: View {
    let store: DocumentStore
    var pageIDs: Set<UUID>? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var makeBackup = true

    /// Asked of the writer rather than worked out here, so the numbers in this
    /// sheet are the ones the run will actually produce.
    private var division: OriginalsWriter.Division {
        OriginalsWriter.divide(store.state.pages, pageIDs: pageIDs)
    }

    private var editedCount: Int { Set(division.applied.map(\.source.file)).count }

    private var deletionText: String? {
        let removal = division.removal
        guard !removal.isEmpty || !division.merges.isEmpty else { return nil }
        var parts: [String] = []
        if let folder = store.folderURL, !division.merges.isEmpty {
            let names = OriginalsWriter.mergeNames(for: division.merges, in: folder)
            for (group, name) in zip(division.merges, names) {
                parts.append("\(group.count) page(s) will be combined into \(name), and leave their own files the way deleted pages do.")
            }
        }
        if !removal.trashed.isEmpty {
            parts.append("\(removal.trashed.count) file(s) will go to the Trash: "
                + removal.trashed.keys.sorted().joined(separator: ", ") + ".")
        }
        for (file, pages) in removal.cut.sorted(by: { $0.key < $1.key }) {
            let count = Set(pages.compactMap(\.source.pdfPage)).count
            parts.append("\(count) page(s) will be cut from \(file); a PDF left with no pages goes to the Trash.")
        }
        if !removal.forgotten.isEmpty {
            parts.append("\(removal.forgotten.count) duplicated page(s) will leave the document; their scans stay, since other pages use them.")
        }
        return parts.joined(separator: " ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(pageIDs == nil ? "Apply Changes to Original Files" : "Apply Selected Pages to Originals",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(.orange)

            if editedCount > 0 {
                Text("\(editedCount) source file(s) in “\(store.folderName)” will be rewritten with their edits applied, including combined parts. Filenames and formats stay the same. This cannot be undone from inside the app.")
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Deleting, said file by file: what goes to the Trash, what is cut
            // out of a PDF, and what only leaves the document.
            if let deletion = deletionText {
                Text(deletion)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Said before it happens: the folder is about to gain files
            // nobody named, and the reason is worth one sentence.
            if !division.spilled.isEmpty {
                Text("\(division.spilled.count) duplicated page(s) will get separate files with their edits applied. Shared scans are kept for unselected pages and their pending edits.")
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Page order is not written into the files — it stays in the folder's ID Fit document and in the exported PDF.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if editedCount > 0 || !division.removal.cut.isEmpty {
                Toggle("Keep untouched copies in \(OriginalsWriter.backupFolderName)", isOn: $makeBackup)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Apply") {
                    let backup = makeBackup
                    dismiss()
                    let ids = pageIDs
                    Task { await store.applyToOriginals(pageIDs: ids, makeBackup: backup) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(division.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
