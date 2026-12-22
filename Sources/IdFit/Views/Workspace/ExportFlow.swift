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
            guard
                let destination = ExportPanel.chooseFolder(
                    directory: folderURL.deletingLastPathComponent(), summary: exportSummary
                )
            else { return }
            await exportFiles(to: destination)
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
