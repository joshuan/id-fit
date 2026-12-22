import Foundation

/// Asking where an export should go, then writing it there.
extension DocumentStore {
    /// One document goes to a file; separate images go into a folder.
    func runExportFlow() async {
        guard let folderURL, canExport else { return }
        if exportOptions.format == .pdf {
            guard
                let destination = ExportPanel.chooseFile(
                    title: "Export PDF", type: .pdf, name: suggestedExportName,
                    directory: folderURL, summary: exportSummary
                )
            else { return }
            await exportPDF(to: destination, paper: exportOptions.paper)
        } else {
            // A folder whose files are to stay is no answer yet: back to the
            // panel, as when a file is not to be replaced.
            var directory = folderURL.deletingLastPathComponent()
            while let destination = ExportPanel.chooseFolder(directory: directory, summary: exportSummary) {
                let inTheWay = filesInTheWay(ofExportTo: destination)
                if inTheWay.isEmpty || ExportPanel.confirmReplacing(inTheWay, in: destination) {
                    await exportFiles(to: destination, replacing: !inTheWay.isEmpty)
                    return
                }
                directory = destination
            }
        }
    }

    func runCombinedJPGExport(forPageID id: UUID) async {
        guard let folderURL, let page = state.page(id), page.composition?.isComplete == true else { return }
        let stem = (page.source.file as NSString).deletingPathExtension
        guard
            let destination = ExportPanel.chooseFile(
                title: "Save Combined JPG", type: .jpeg, name: "\(stem)-parts.jpg", directory: folderURL
            )
        else { return }
        await exportCombinedJPG(forPageID: id, to: destination)
    }
}
