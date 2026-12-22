import CoreGraphics
import Foundation
import PDFKit

/// Applies the edits to the source files themselves. This is the one place in
/// the app that modifies the user's originals, and it only runs from an
/// explicit, confirmed action.
///
/// What is to happen is decided beforehand, by `ApplyPlan`. This carries it
/// out, in an order that matters: combined PDFs, then copies, then rewrites,
/// then deletions — each step reads files the next one changes.
enum OriginalsWriter {
    /// Untouched copies are kept here; the folder starts with a dot so the
    /// scanner never picks it up.
    static let backupFolderName = ".id-fit-originals"

    static func apply(
        pages: [Page],
        folder: URL,
        makeBackup: Bool,
        pageIDs: Set<UUID>? = nil
    ) throws -> ApplyResult {
        let plan = ApplyPlan(pages, applying: pageIDs)
        guard !plan.isEmpty else { return ApplyResult() }

        var run = Run(folder: folder)
        if makeBackup, plan.altersOriginals {
            let backup = try OriginalsBackup(
                in: folder.appendingPathComponent(backupFolderName, isDirectory: true)
            )
            run.backup = backup
            run.result.backupFolder = backup.folder
        }

        let combined = run.combine(plan.merges)
        run.copy(plan.spilled, avoiding: pages.map(\.source.file))
        run.rewrite(plan.applied)
        // A page is never removed without the PDF that was meant to hold it,
        // so one that could not be written stops every deletion of this run.
        if combined { run.remove(plan.removal) }
        return run.result
    }

    /// The names the combined PDFs get: the first page's file with `.pdf` for
    /// an extension, or the next free one beside it. Asked of the folder as it
    /// is now, by the writer and by the sheet that announces it alike.
    static func mergeNames(for merges: [[Page]], in folder: URL) -> [String] {
        var names = names(in: folder)
        return merges.map { group in
            let first = group.first?.source.file ?? "Combined"
            return names.claim((first as NSString).deletingPathExtension + ".pdf")
        }
    }

    private static func names(in folder: URL) -> FileNames {
        FileNames((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
    }

    // MARK: - The run

    /// One apply under way: the folder it works in and what it has done so far.
    private struct Run {
        let folder: URL
        var result = ApplyResult()
        /// Where untouched copies go, when they are wanted.
        var backup: OriginalsBackup?
        /// Files whose copy could not be written. They must not be rewritten
        /// either, or the framing that copy was meant to keep goes with them.
        private var blocked: Set<String> = []

        init(folder: URL) { self.folder = folder }

        /// Writes the combined PDFs, each as the export draws its pages —
        /// framed, turned and straightened, at the size of their content.
        ///
        /// All or nothing: when one fails, the ones already made go again and
        /// the pages stay marked, so the next apply makes every PDF rather than
        /// leaving some made and some not. Answers whether all of them are in
        /// place.
        mutating func combine(_ merges: [[Page]]) -> Bool {
            var made: [ApplyResult.Merged] = []
            for (group, name) in zip(merges, OriginalsWriter.mergeNames(for: merges, in: folder)) {
                do {
                    _ = try PDFExporter.export(
                        pages: group, folder: folder, to: folder.appendingPathComponent(name),
                        paper: .fitContent, requiringEveryPage: true
                    )
                    guard let id = group.first?.mergeGroup else { continue }
                    made.append(ApplyResult.Merged(group: id, file: name, pageCount: group.count))
                } catch {
                    result.failures.append(name)
                    for merged in made {
                        try? FileManager.default.removeItem(at: folder.appendingPathComponent(merged.file))
                    }
                    return false
                }
            }
            result.merged = made
            return true
        }

        /// Gives pages that share a scan files of their own, holding the scan
        /// as each of them frames it.
        ///
        /// Before anything is rewritten, because these read the originals: a
        /// copy made afterwards would read a file that already carries somebody
        /// else's crop and bake a second one on top of it.
        mutating func copy(_ spilled: [Page], avoiding files: [String]) {
            var names = OriginalsWriter.names(in: folder)
            for file in files where !names.contains(file) { _ = names.claim(file) }

            for page in spilled {
                do {
                    let name = names.claim(page.source.file)
                    result.newSources[page.id] = try writeCopy(of: page, named: name)
                    result.createdFiles.append(name)
                    result.appliedPageIDs.insert(page.id)
                } catch {
                    result.failures.append(page.source.file)
                    blocked.insert(page.source.file)
                }
            }
        }

        /// Answers with where the page should point from now on.
        private func writeCopy(of page: Page, named name: String) throws -> SourceRef {
            let url = page.source.url(in: folder)
            let destination = folder.appendingPathComponent(name)
            if url.isPDF {
                try PDFPageRewriter.writeCopy(of: page, from: url, to: destination, in: folder)
                // One page, and it is the first one.
                return SourceRef(file: name, pdfPage: 0)
            }
            if page.isEdited {
                try writeImage(page, to: destination)
            } else {
                // Nothing framed on this one: it only needs a file of its own
                // because the file it shared is about to change, and a plain
                // copy is a truer original than anything re-encoded.
                try FileManager.default.copyItem(at: url, to: destination)
            }
            return SourceRef(file: name)
        }

        /// Writes pages' edits into the files they stand on, a file at a time:
        /// a multi-page PDF must be rewritten once, not once per page.
        mutating func rewrite(_ applied: [Page]) {
            let byFile = Dictionary(grouping: applied) { $0.source.file }
            for (file, pages) in byFile.sorted(by: { $0.key < $1.key }) where !blocked.contains(file) {
                do {
                    let written = try rewriteFile(file, with: pages)
                    if !written.isEmpty { result.changedFiles.append(file) }
                    result.appliedPageIDs.formUnion(written.map(\.id))
                    // A PDF that lost pages since the folder was read: the ones
                    // that are gone keep their framing until they are back.
                    let absent = pages.filter { page in !written.contains { $0.id == page.id } }
                    result.failures.append(contentsOf: absent.map(\.source.displayName))
                } catch {
                    result.failures.append(file)
                }
            }
        }

        private func rewriteFile(_ file: String, with pages: [Page]) throws -> [Page] {
            let url = folder.appendingPathComponent(file)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw CocoaError(.fileNoSuchFile)
            }
            return try keepingOriginal(of: url) {
                if url.isPDF { return try PDFPageRewriter.apply(pages, toFileAt: url, in: folder) }
                // An image file backs exactly one page; every other page on it
                // was given a copy.
                guard let page = pages.first else { return [] }
                try writeImage(page, to: url)
                return [page]
            }
        }

        private func writeImage(_ page: Page, to destination: URL) throws {
            let source = page.source.url(in: folder)
            guard let type = ImageWriter.contentType(forExtension: source.pathExtension),
                let image = PageRenderer.image(for: page, in: folder)
            else { throw ImageWriter.WriteError.unsupportedFormat(source.lastPathComponent) }
            try ImageWriter.write(image, to: destination, type: type, inheritingMetadataFrom: source)
        }

        /// Changes a file with its original kept first, where copies are
        /// wanted. Every change to a scan goes through here.
        private func keepingOriginal<Outcome>(
            of url: URL, _ change: () throws -> Outcome
        ) throws -> Outcome {
            let copy = try backup?.keep(url)
            let outcome = try change()
            if let copy { backup?.noteWritten(url, keptAs: copy) }
            return outcome
        }

        // MARK: Deleting

        /// Takes pages out of the folder. Last of all: the rewrites put PDF
        /// pages back where they stand, and cutting pages out first would move
        /// them from under it.
        mutating func remove(_ removal: ApplyPlan.Removal) {
            result.removedPageIDs.formUnion(removal.forgotten.map(\.id))
            for (file, pages) in removal.trashed.sorted(by: { $0.key < $1.key }) { trash(file, with: pages) }
            for (file, pages) in removal.cut.sorted(by: { $0.key < $1.key }) { cut(pages, from: file) }
        }

        private mutating func cut(_ pages: [Page], from file: String) {
            let url = folder.appendingPathComponent(file)
            guard FileManager.default.fileExists(atPath: url.path) else { return trash(file, with: pages) }
            guard let document = PDFDocument(url: url) else {
                result.failures.append(file)
                return
            }
            let pageCount = document.pageCount
            let indexes = Set(pages.compactMap(\.source.pdfPage)).filter { (0..<pageCount).contains($0) }
            // Nothing would be left of it: the file goes, rather than staying
            // behind as a PDF with no pages.
            guard indexes.count < pageCount else { return trash(file, with: pages) }
            do {
                if !indexes.isEmpty {
                    try keepingOriginal(of: url) {
                        try PDFPageRewriter.cut(indexes, from: document, at: url)
                    }
                }
            } catch {
                result.failures.append(file)
                return
            }
            result.cutPages += indexes.count
            result.removedPageIDs.formUnion(pages.map(\.id))
            // Every page after a cut one has moved up by however many were cut
            // before it — the document's other pages on this file included.
            for index in 0..<pageCount where !indexes.contains(index) {
                let shift = indexes.count { $0 < index }
                guard shift > 0 else { continue }
                result.movedSources[SourceRef(file: file, pdfPage: index)] =
                    SourceRef(file: file, pdfPage: index - shift)
            }
        }

        private mutating func trash(_ file: String, with pages: [Page]) {
            let url = folder.appendingPathComponent(file)
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            } catch {
                // Already gone is where it was being sent.
                guard !FileManager.default.fileExists(atPath: url.path) else {
                    result.failures.append(file)
                    return
                }
            }
            result.trashedFiles.append(file)
            result.removedPageIDs.formUnion(pages.map(\.id))
        }
    }
}
