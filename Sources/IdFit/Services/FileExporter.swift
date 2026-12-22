import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// Writes the edited pages as individual files into a separate folder,
/// leaving the working folder untouched.
enum FileExporter {
    struct Result: Sendable {
        var writtenFiles: [String]
        var skippedPages: [String]
    }

    enum ExportError: LocalizedError {
        case destinationInsideWorkingFolder
        case filesInTheWay([String])

        var errorDescription: String? {
            switch self {
            case .destinationInsideWorkingFolder:
                "Choose a folder outside the one you are editing, so the exported files are not picked up as new pages."
            case .filesInTheWay(let names):
                "The folder already has files with these names: \(names.joined(separator: ", "))."
            }
        }
    }

    /// - Parameter replacing: whether files already in the destination under
    ///   the names of the export may be written over. That is for the user to
    ///   say, so without it such an export is refused before it writes anything.
    static func export(
        pages: [Page],
        folder: URL,
        to destination: URL,
        format: ExportOptions.Format = .originalFormat,
        naming: ExportOptions.Naming = .sequential,
        replacing: Bool = false
    ) throws -> Result {
        guard !isDescendant(destination, of: folder) else {
            throw ExportError.destinationInsideWorkingFolder
        }
        if !replacing {
            let inTheWay = filesInTheWay(of: pages, folder: folder, to: destination, format: format, naming: naming)
            guard inTheWay.isEmpty else { throw ExportError.filesInTheWay(inTheWay) }
        }
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        var written: [String] = []
        var skipped: [String] = []
        for (page, name) in zip(pages, ExportOptions.fileNames(for: pages, format: format, naming: naming)) {
            do {
                try write(page, folder: folder, to: destination.appendingPathComponent(name))
                written.append(name)
            } catch {
                skipped.append(page.source.displayName)
            }
        }

        return Result(writtenFiles: written, skippedPages: skipped)
    }

    /// The files an export into this folder would write over. None for a folder
    /// it is not going to write to at all.
    static func filesInTheWay(
        of pages: [Page],
        folder: URL,
        to destination: URL,
        format: ExportOptions.Format,
        naming: ExportOptions.Naming
    ) -> [String] {
        guard !isDescendant(destination, of: folder) else { return [] }
        let manager = FileManager.default
        return zip(pages, ExportOptions.fileNames(for: pages, format: format, naming: naming))
            // A page whose scan is gone is skipped, and replaces nothing.
            .filter { page, _ in manager.fileExists(atPath: page.source.url(in: folder).path) }
            .map { _, name in name }
            .filter { manager.fileExists(atPath: destination.appendingPathComponent($0).path) }
    }

    private enum WriteFailure: Error {
        case unreadableSource
    }

    /// Writes one page, as the kind of file its name says.
    private static func write(_ page: Page, folder: URL, to destination: URL) throws {
        // Keeping the original format: a PDF page stays a PDF, and stays
        // vector with it.
        if destination.isPDF {
            _ = try PDFExporter.export(pages: [page], folder: folder, to: destination, paper: .fitContent)
            return
        }
        guard let type = ImageWriter.contentType(forExtension: destination.pathExtension),
            let image = PageRenderer.image(for: page, in: folder)
        else { throw WriteFailure.unreadableSource }
        try ImageWriter.write(image, to: destination, type: type, inheritingMetadataFrom: page.source.url(in: folder))
    }

    private static func isDescendant(_ candidate: URL, of folder: URL) -> Bool {
        let target = candidate.standardizedFileURL.resolvingSymlinksInPath().path
        let root = folder.standardizedFileURL.resolvingSymlinksInPath().path
        return target == root || target.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }
}
