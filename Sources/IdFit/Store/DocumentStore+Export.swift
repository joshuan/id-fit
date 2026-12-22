import Foundation

/// An export that went through: where it is, and what is in it.
struct FinishedExport: Equatable, Sendable {
    var url: URL
    var exportedPages: Int
    /// Pages left out because their files are gone or their framing is not
    /// finished.
    var skippedPages: [String] = []

    var summary: String {
        let written = "\(exportedPages.counted("page")) written to \(url.lastPathComponent)."
        guard !skippedPages.isEmpty else { return written }
        return written + "\n\nSkipped (unreadable files or unfinished framing): "
            + skippedPages.joined(separator: ", ")
    }
}

/// Writing the document out as new files. The scans are only ever read.
extension DocumentStore {
    /// The pages an export would write: neither marked for deletion nor missing
    /// their files.
    var pagesToExport: [Page] { state.remainingPages.filter { !missingSources.contains($0.source) } }

    /// What an export would write, for the panel that asks where to.
    var exportSummary: String {
        ["\(pagesToExport.count.counted("page")) will be exported in the order shown.", missingExportWarning]
            .compactMap { $0 }.joined(separator: " ")
    }

    var missingExportWarning: String? {
        let missing = state.remainingPages.count - pagesToExport.count
        guard missing > 0 else { return nil }
        return
            "\(missing.counted("page")) will be skipped — \(missing == 1 ? "its file is" : "their files are") missing."
    }

    var canExport: Bool { !state.remainingPages.isEmpty && !isBusy }

    /// A name for the export panel to start from: the folder's own, or the next
    /// one that is not a scan of this document.
    var suggestedExportName: String {
        var names = FileNames(state.pages.map(\.source.file))
        return names.claim("\(folderName.isEmpty ? "Scans" : folderName).pdf")
    }

    func exportPDF(to destination: URL, paper: PaperSize) async {
        guard !isScan(destination) else { return }
        let pages = state.remainingPages
        await export(to: destination) { folder in
            let result = try PDFExporter.export(pages: pages, folder: folder, to: destination, paper: paper)
            return FinishedExport(
                url: destination, exportedPages: result.exportedPages, skippedPages: result.skippedPages
            )
        }
    }

    /// The files an export into this folder would write over, to be asked about
    /// first.
    func filesInTheWay(ofExportTo destination: URL) -> [String] {
        guard let folderURL else { return [] }
        return FileExporter.filesInTheWay(
            of: state.remainingPages, folder: folderURL, to: destination,
            format: exportOptions.format, naming: exportOptions.naming
        )
    }

    /// - Parameter replacing: that the user agreed to lose the files in the way.
    func exportFiles(to destination: URL, replacing: Bool = false) async {
        let pages = state.remainingPages
        let options = exportOptions
        await export(to: destination) { folder in
            let result = try FileExporter.export(
                pages: pages, folder: folder, to: destination,
                format: options.format, naming: options.naming, replacing: replacing
            )
            return FinishedExport(
                url: destination, exportedPages: result.writtenFiles.count, skippedPages: result.skippedPages
            )
        }
    }

    func exportCombinedJPG(forPageID id: UUID, to destination: URL) async {
        guard let page = state.page(id), page.composition?.isComplete == true, !isScan(destination) else { return }
        await export(to: destination) { folder in
            guard let image = PageRenderer.image(for: page, in: folder) else {
                throw ImageWriter.WriteError.encodingFailed(page.source.file)
            }
            try ImageWriter.write(
                image, to: destination, type: .jpeg, inheritingMetadataFrom: page.source.url(in: folder)
            )
            return FinishedExport(url: destination, exportedPages: 1)
        }
    }

    /// Every export runs through here: one at a time, away from the main
    /// thread, and remembered when it lands in the folder itself.
    private func export(
        to destination: URL, _ write: @escaping @Sendable (_ folder: URL) throws -> FinishedExport
    ) async {
        guard let folderURL, !isBusy else { return }
        await during(.exporting) {
            do {
                let finished = try await Task.detached(priority: .userInitiated) { try write(folderURL) }.value
                rememberExportInsideFolder(destination)
                report(finished)
            } catch {
                report(error: "Export failed: \(error.localizedDescription)")
            }
        }
    }

    /// Whether a file is one of the document's own scans, which an export must
    /// never replace, whatever was answered to the panel's question about it.
    private func isScan(_ destination: URL) -> Bool {
        guard let folderURL else { return false }
        let sources = Set((state.pages.map(\.source) + state.retainedSources).map(\.file))
        guard sources.contains(where: { folderURL.appendingPathComponent($0).isSameFile(as: destination) })
        else { return false }
        report(
            error: "“\(destination.lastPathComponent)” is one of the scans in this folder. "
                + "Choose another name for the export, so that the scan stays as it is.")
        return true
    }

    /// Saving the PDF next to the scans is the obvious thing to do, so the
    /// file has to be remembered — otherwise the next scan of the folder would
    /// read the export back in as a fresh stack of pages.
    private func rememberExportInsideFolder(_ destination: URL) {
        guard let folderURL, destination.deletingLastPathComponent().isSameFile(as: folderURL) else { return }
        let name = destination.lastPathComponent
        let isNew = edit { state in
            if !state.exportedFiles.contains(name) { state.exportedFiles.append(name) }
        }
        // Written even when the folder had no document yet. Opening a folder
        // leaves it untouched, but this action has just put a file in it, and
        // a record of that file is the only thing keeping the next open from
        // reading the export back in as a stack of pages.
        if isNew { saveDocument() }
    }
}
