import SwiftUI

/// Confirmation for the only action that touches the user's source files.
struct ApplyToOriginalsSheet: View {
    let store: DocumentStore
    /// The pages being applied, nil for all of them.
    let pageIDs: Set<UUID>?

    @Environment(\.dismiss) private var dismiss
    @State private var makeBackup = true

    /// The plan the run itself carries out, so the numbers in this sheet are
    /// the ones it will actually produce.
    private var plan: ApplyPlan { ApplyPlan(store.state.pages, applying: pageIDs) }

    var body: some View {
        let plan = plan
        VStack(alignment: .leading, spacing: 16) {
            Label(
                pageIDs == nil ? "Apply Changes to Original Files" : "Apply Selected Pages to Originals",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.headline)
            .foregroundStyle(.orange)

            ForEach(consequences(of: plan), id: \.self) { consequence in
                Text(consequence)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(
                "Page order is not written into the files — it stays in the folder's ID Fit document and in the exported PDF."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            if plan.altersOriginals {
                Toggle("Keep untouched copies in \(OriginalsWriter.backupFolderName)", isOn: $makeBackup)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Apply") {
                    let backup = makeBackup
                    let ids = pageIDs
                    dismiss()
                    Task { await store.applyToOriginals(pageIDs: ids, makeBackup: backup) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(plan.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    /// Everything about to happen to the files, said before it does: what is
    /// rewritten, what is deleted, and which files are about to appear that
    /// nobody named.
    private func consequences(of plan: ApplyPlan) -> [String] {
        var lines: [String] = []
        let rewritten = plan.rewrittenFiles.count
        if rewritten > 0 {
            lines.append(
                "\(rewritten.counted("source file")) in “\(store.folderName)” will be rewritten with the edits applied, "
                    + "including combined parts. Filenames and formats stay the same. "
                    + "This cannot be undone from inside the app.")
        }
        let leaving = departures(in: plan)
        if !leaving.isEmpty { lines.append(leaving.joined(separator: " ")) }
        if !plan.spilled.isEmpty {
            lines.append(
                "\(plan.spilled.count.counted("page")) sharing a scan with another page will get "
                    + "\(plan.spilled.count == 1 ? "a separate file" : "separate files") with the edits applied. "
                    + "Shared scans are kept for unselected pages and their pending edits.")
        }
        return lines
    }

    /// Deleting and combining, said file by file: what goes to the Trash, what
    /// is cut out of a PDF, and what only leaves the document.
    private func departures(in plan: ApplyPlan) -> [String] {
        var lines: [String] = []
        if let folder = store.folderURL {
            for (group, name) in zip(plan.merges, OriginalsWriter.mergeNames(for: plan.merges, in: folder)) {
                lines.append(
                    "\(group.count.counted("page")) will be combined into \(name), "
                        + "leaving the original files the way deleted pages do.")
            }
        }
        let removal = plan.removal
        if !removal.trashed.isEmpty {
            lines.append(
                "\(removal.trashed.count.counted("file")) will go to the Trash: "
                    + removal.trashed.keys.sorted().joined(separator: ", ") + ".")
        }
        for (file, pages) in removal.cut.sorted(by: { $0.key < $1.key }) {
            let count = Set(pages.compactMap(\.source.pdfPage)).count
            lines.append(
                "\(count.counted("page")) will be cut from \(file); a PDF left with no pages goes to the Trash.")
        }
        if !removal.forgotten.isEmpty {
            lines.append(
                "\(removal.forgotten.count.counted("duplicated page")) will leave the document; "
                    + "the scans stay, since other pages use them.")
        }
        return lines
    }
}
