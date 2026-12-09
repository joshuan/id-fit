import CoreGraphics
import Foundation
import PDFKit

/// Applies the edits to the source files themselves. This is the one place in
/// the app that modifies the user's originals, and it only runs from an
/// explicit, confirmed action.
enum OriginalsWriter {
    /// Untouched copies are kept here; the folder starts with a dot so the
    /// scanner never picks it up.
    static let backupFolderName = ".id-fit-originals"

    struct Result: Sendable {
        var changedFiles: [String] = []
        var appliedPageIDs: Set<UUID> = []
        var failures: [String] = []
        var backupFolder: URL?
        /// Files written for pages that shared a scan with another page, in
        /// the order they were made.
        var createdFiles: [String] = []
        /// Where those pages point now. The document has to follow them, or it
        /// would still be two pages on one file with one framing between them.
        var newSources: [UUID: SourceRef] = [:]
        /// Pages marked for deletion that are gone now, from the document as
        /// well as — where nothing else stood on it — from the folder.
        var removedPageIDs: Set<UUID> = []
        /// Files sent to the Trash, in the order they went.
        var trashedFiles: [String] = []
        /// How many pages were cut out of PDFs that kept other pages.
        var cutPages = 0
        /// Pages of a PDF that had pages cut out of it sit at new indexes; the
        /// document follows them here.
        var movedSources: [SourceRef: SourceRef] = [:]
        /// PDFs made by combining pages, in the order they were made.
        var merged: [Merged] = []

        var changedAnything: Bool {
            !changedFiles.isEmpty || !createdFiles.isEmpty || !removedPageIDs.isEmpty || !merged.isEmpty
        }
    }

    struct Merged: Sendable, Equatable {
        var group: UUID
        var file: String
        var pageCount: Int
    }

    /// Whether a page asks anything of its file at all.
    static func isEdited(_ page: Page) -> Bool {
        if let composition = page.composition { return composition.isComplete }
        return page.crop != nil || page.rotation != 0 || page.quad != nil || page.tilt != 0
    }

    /// How the pages divide when a scan is claimed more than once.
    ///
    /// One scan often holds two pages of the finished document, and the two
    /// are framed differently. A single file cannot answer both, so the first
    /// page standing on a source keeps it and the others are given copies of
    /// their own — otherwise one framing would quietly win.
    struct Division {
        /// Pages whose edits go into the file they already point at.
        var applied: [Page] = []
        /// Pages that need a file of their own.
        var spilled: [Page] = []
        /// What the pages marked for deletion take with them.
        var removal = Removal()
        /// Groups of pages to combine into one PDF each, every group in
        /// document order and the groups in the order they first appear.
        var merges: [[Page]] = []

        var isEmpty: Bool { applied.isEmpty && spilled.isEmpty && removal.isEmpty && merges.isEmpty }
    }

    /// Deleting a page means different things to its file, depending on what
    /// else stands on it once the page is gone.
    struct Removal: Sendable {
        /// Pages whose source another page keeps: they only leave the document.
        var forgotten: [Page] = []
        /// Image files nobody stands on any more, with the pages leaving with
        /// them.
        var trashed: [String: [Page]] = [:]
        /// PDF pages nobody stands on any more, by file. A PDF that would be
        /// left with no pages at all goes to the Trash instead.
        var cut: [String: [Page]] = [:]

        var isEmpty: Bool { forgotten.isEmpty && trashed.isEmpty && cut.isEmpty }
        var pageCount: Int { forgotten.count + trashed.values.map(\.count).reduce(0, +) + cut.values.map(\.count).reduce(0, +) }
    }

    static func divide(_ allPages: [Page], pageIDs: Set<UUID>? = nil) -> Division {
        let selected = pageIDs ?? Set(allPages.map(\.id))
        // A page marked for deletion takes no part in deciding who keeps a
        // file: the duplicate it leaves behind becomes the file's only page.
        // Unless it is not being applied now, in which case it is still there.
        // A group is combined only when the whole of it is being applied:
        // half a PDF now and the other half later would be two PDFs.
        var groups: [UUID: [Page]] = [:]
        var groupOrder: [UUID] = []
        for page in allPages where !page.isDeleted {
            guard let group = page.mergeGroup else { continue }
            if groups[group] == nil { groupOrder.append(group) }
            groups[group, default: []].append(page)
        }
        let merges = groupOrder.compactMap { groups[$0] }
            .filter { $0.allSatisfy { selected.contains($0.id) } }
        // Combined pages leave their files the way deleted ones do: the PDF is
        // what remains of them.
        let leaving = allPages.filter { $0.isDeleted && selected.contains($0.id) } + merges.flatMap { $0 }
        let leavingIDs = Set(leaving.map(\.id))
        let pages = allPages.filter { !leavingIDs.contains($0.id) }
        // Unselected pages keep both their source and their pending edits.
        // A selected framing sharing their source gets its own file instead.
        // A page explicitly reset with Esc also keeps its untouched source.
        let reserved = Set(pages.filter {
            !selected.contains($0.id) || ($0.ignoresSharedRatio && !isEdited($0))
                || $0.composition?.isComplete == false
        }.map(\.source))
        var keeper: [SourceRef: Page] = [:]
        for page in pages where selected.contains(page.id) && keeper[page.source] == nil {
            keeper[page.source] = page
        }

        var division = Division()
        for page in pages where selected.contains(page.id) {
            // Part count does not change ownership of the source file. Only
            // duplicated pages need separate files for their different edits.
            guard page.composition?.isComplete != false else { continue }
            if reserved.contains(page.source) {
                if isEdited(page) { division.spilled.append(page) }
                continue
            }
            guard let owner = keeper[page.source] else { continue }
            if owner.id == page.id {
                if isEdited(page) { division.applied.append(page) }
            } else if isEdited(page) || isEdited(owner) {
                // Framed or not: once the file underneath is rewritten to suit
                // the page that kept it, this one is no longer looking at what
                // it was looking at.
                division.spilled.append(page)
            }
        }
        division.removal = removal(of: leaving, survivors: pages)
        division.merges = merges
        return division
    }

    /// The names the combined PDFs get: the first page's file with `.pdf` for
    /// an extension, or the next free one beside it. Asked of the folder as it
    /// is now, by the writer and by the sheet that announces it alike.
    static func mergeNames(for merges: [[Page]], in folder: URL) -> [String] {
        var taken = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        return merges.map { group in
            let first = group.first?.source.file ?? "Combined"
            let directory = (first as NSString).deletingLastPathComponent
            let stem = ((first as NSString).lastPathComponent as NSString).deletingPathExtension
            let wanted = directory.isEmpty ? "\(stem).pdf" : "\(directory)/\(stem).pdf"
            let name = taken.contains(wanted) ? freeName(basedOn: wanted, avoiding: taken) : wanted
            taken.insert(name)
            return name
        }
    }

    private static func removal(of leaving: [Page], survivors: [Page]) -> Removal {
        let kept = Set(survivors.map(\.source))
        var removal = Removal()
        for page in leaving {
            if kept.contains(page.source) {
                removal.forgotten.append(page)
            } else if page.source.pdfPage == nil {
                removal.trashed[page.source.file, default: []].append(page)
            } else {
                removal.cut[page.source.file, default: []].append(page)
            }
        }
        return removal
    }

    static func apply(
        pages: [Page],
        folder: URL,
        makeBackup: Bool,
        sharedRatio: AspectRatio? = nil,
        pageIDs: Set<UUID>? = nil
    ) throws -> Result {
        let division = divide(pages, pageIDs: pageIDs)
        let edited = division.applied
        guard !division.isEmpty else { return Result() }

        var backupFolder: URL?
        if makeBackup && (!edited.isEmpty || !division.removal.cut.isEmpty) {
            let url = folder.appendingPathComponent(backupFolderName, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            backupFolder = url
        }

        var result = Result(backupFolder: backupFolder)

        // The combined PDFs come first of all: they read their pages' files as
        // they are, and anything rewritten before them would be read with
        // somebody else's edits baked in. A group that cannot be written stops
        // every deletion of this run, so a page is never removed without the
        // PDF that was meant to hold it.
        let names = mergeNames(for: division.merges, in: folder)
        var mergeFailed = false
        for (group, name) in zip(division.merges, names) {
            do {
                try writeMerged(group, named: name, in: folder, sharedRatio: sharedRatio)
                if let id = group.first?.mergeGroup {
                    result.merged.append(Merged(group: id, file: name, pageCount: group.count))
                }
            } catch {
                result.failures.append(name)
                mergeFailed = true
            }
        }
        if mergeFailed {
            // All or nothing: the pages stay marked, and the next apply makes
            // every PDF again rather than leaving some made and some not.
            for merged in result.merged {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(merged.file))
            }
            result.merged = []
        }

        // The copies are made first, because they read the originals: one made
        // afterwards would read a file that already carries somebody else's
        // crop and bake a second one on top of it.
        var taken = Set(pages.map(\.source.file))
            .union((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        // A file whose copy could not be written must not be rewritten either,
        // or the framing that copy was meant to keep goes with it.
        var blocked: Set<String> = []

        for page in division.spilled {
            let url = folder.appendingPathComponent(page.source.file)
            guard FileManager.default.fileExists(atPath: url.path) else {
                result.failures.append(page.source.file)
                blocked.insert(page.source.file)
                continue
            }
            let name = freeName(basedOn: page.source.file, avoiding: taken)
            do {
                result.newSources[page.id] = try writeCopy(
                    of: page, from: url, named: name, in: folder, sharedRatio: sharedRatio
                )
                taken.insert(name)
                result.createdFiles.append(name)
                result.appliedPageIDs.insert(page.id)
            } catch {
                result.failures.append(page.source.file)
                blocked.insert(page.source.file)
            }
        }

        // Group by file: a multi-page PDF must be rewritten once, not once
        // per page.
        let byFile = Dictionary(grouping: edited) { $0.source.file }

        for (file, filePages) in byFile.sorted(by: { $0.key < $1.key }) {
            let url = folder.appendingPathComponent(file)
            guard !blocked.contains(file) else { continue }
            guard FileManager.default.fileExists(atPath: url.path) else {
                result.failures.append(file)
                continue
            }
            do {
                let applied: [UUID]
                if url.pathExtension.lowercased() == "pdf" {
                    try applyToPDF(
                        at: url, pages: filePages, folder: folder,
                        backupFolder: backupFolder, sharedRatio: sharedRatio
                    )
                    applied = filePages.map(\.id)
                } else {
                    // An image file backs exactly one page; only that page's
                    // edits end up baked in.
                    guard let page = filePages.first else { continue }
                    try applyToImage(
                        at: url, page: page, folder: folder,
                        backupFolder: backupFolder, sharedRatio: sharedRatio
                    )
                    applied = [page.id]
                }
                result.changedFiles.append(file)
                result.appliedPageIDs.formUnion(applied)
            } catch {
                result.failures.append(file)
            }
        }

        // Deleting comes last: the edits above rewrite PDF pages where they
        // stand, and cutting pages out first would move them from under it.
        if !mergeFailed {
            remove(division.removal, from: pages, in: folder, backupFolder: backupFolder, into: &result)
        }
        return result
    }

    // MARK: - Combining

    /// One PDF of these pages as the export draws them — framed, turned and
    /// straightened, at the size of their content. Written beside the folder's
    /// files under a temporary name and moved into place once complete, and
    /// refused when any page could not be drawn: the pages are about to be
    /// deleted on the strength of it.
    private static func writeMerged(
        _ pages: [Page],
        named name: String,
        in folder: URL,
        sharedRatio: AspectRatio?
    ) throws {
        let destination = folder.appendingPathComponent(name)
        let temp = destination.deletingLastPathComponent()
            .appendingPathComponent(".id-fit-tmp-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: temp) }
        let exported = try PDFExporter.export(
            pages: pages, folder: folder, to: temp, paper: .fitContent, sharedRatio: sharedRatio
        )
        guard exported.skippedPages.isEmpty, exported.exportedPages == pages.count else {
            throw ImageWriter.WriteError.encodingFailed(name)
        }
        try FileManager.default.moveItem(at: temp, to: destination)
    }

    // MARK: - Deleting

    private static func remove(
        _ removal: Removal,
        from pages: [Page],
        in folder: URL,
        backupFolder: URL?,
        into result: inout Result
    ) {
        result.removedPageIDs.formUnion(removal.forgotten.map(\.id))

        var trashing = removal.trashed
        for (file, leaving) in removal.cut.sorted(by: { $0.key < $1.key }) {
            let url = folder.appendingPathComponent(file)
            guard let document = PDFDocument(url: url) else {
                result.failures.append(file)
                continue
            }
            let indexes = Set(leaving.compactMap(\.source.pdfPage))
                .filter { $0 >= 0 && $0 < document.pageCount }
            // Nothing would be left of it: the file goes, rather than staying
            // behind as a PDF with no pages.
            if indexes.count >= document.pageCount {
                trashing[file, default: []].append(contentsOf: leaving)
                continue
            }
            for index in indexes.sorted(by: >) { document.removePage(at: index) }
            do {
                try replaceFile(at: url, backupFolder: backupFolder) { temp in
                    guard document.write(to: temp) else {
                        throw ImageWriter.WriteError.encodingFailed(file)
                    }
                }
            } catch {
                result.failures.append(file)
                continue
            }
            result.cutPages += indexes.count
            result.removedPageIDs.formUnion(leaving.map(\.id))
            // Every page after a cut one has moved up by however many were cut
            // before it — the document's other pages on this file included.
            let original = document.pageCount + indexes.count
            for index in 0..<original where !indexes.contains(index) {
                let shift = indexes.filter { $0 < index }.count
                guard shift > 0 else { continue }
                result.movedSources[SourceRef(file: file, pdfPage: index)] =
                    SourceRef(file: file, pdfPage: index - shift)
            }
        }

        for (file, leaving) in trashing.sorted(by: { $0.key < $1.key }) {
            let url = folder.appendingPathComponent(file)
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            } catch {
                // Already gone is where it was being sent.
                guard !FileManager.default.fileExists(atPath: url.path) else {
                    result.failures.append(file)
                    continue
                }
            }
            result.trashedFiles.append(file)
            result.removedPageIDs.formUnion(leaving.map(\.id))
        }
    }

    // MARK: - Copies for pages that share a scan

    /// A name beside the original rather than anywhere else: `scan.jpg`
    /// becomes `scan-2.jpg`, and keeps counting until the folder has nothing
    /// by that name. The copy is the same scan framed differently, so it
    /// belongs next to it in a listing.
    static func freeName(basedOn file: String, avoiding taken: Set<String>) -> String {
        let name = file as NSString
        let ext = name.pathExtension
        let base = name.deletingPathExtension
        var index = 2
        while true {
            let candidate = ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)"
            if !taken.contains(candidate) { return candidate }
            index += 1
        }
    }

    /// Gives one page a file of its own, holding the scan as that page frames
    /// it, and answers with where the page should point from now on.
    private static func writeCopy(
        of page: Page,
        from url: URL,
        named name: String,
        in folder: URL,
        sharedRatio: AspectRatio?
    ) throws -> SourceRef {
        let destination = folder.appendingPathComponent(name)

        if url.pathExtension.lowercased() == "pdf" {
            try writePDFCopy(
                of: page, from: url, to: destination, in: folder, sharedRatio: sharedRatio
            )
            // One page, and it is the first one.
            return SourceRef(file: name, pdfPage: 0)
        }

        // Nothing framed on this one: it only needs a file of its own because
        // the file it shared is about to change, and a plain copy is a truer
        // original than anything re-encoded.
        guard isEdited(page) else {
            try FileManager.default.copyItem(at: url, to: destination)
            return SourceRef(file: name)
        }

        guard let type = ImageWriter.contentType(forExtension: url.pathExtension),
              let content = PageRenderer.content(
                  for: page, in: folder, outputRatio: page.outputRatio(sharedRatio: sharedRatio)
              ),
              case .image(let image) = content
        else { throw ImageWriter.WriteError.unsupportedFormat(url.lastPathComponent) }

        try ImageWriter.write(image, to: destination, type: type, inheritingMetadataFrom: url)
        return SourceRef(file: name)
    }

    /// The shared PDF page as this page frames it, as a PDF of its own — the
    /// rest of the file is somebody else's and stays where it is.
    private static func writePDFCopy(
        of page: Page,
        from url: URL,
        to destination: URL,
        in folder: URL,
        sharedRatio: AspectRatio?
    ) throws {
        guard let document = PDFDocument(url: url),
              let original = document.page(at: page.source.pdfPage ?? 0)
        else { throw ImageWriter.WriteError.unsupportedFormat(url.lastPathComponent) }

        let copy = PDFDocument()
        // The document a replacement page came out of still owns its content,
        // so it has to outlive the write.
        var sources: [PDFDocument] = []

        if page.composition != nil || page.quad != nil || page.tilt != 0 {
            guard let rasterized = rasterizedPage(
                for: page, in: folder, replacing: original, sharedRatio: sharedRatio
            ), let replacement = rasterized.page(at: 0) else {
                throw ImageWriter.WriteError.encodingFailed(url.lastPathComponent)
            }
            sources.append(rasterized)
            // The corrected pixels already carry the crop and both turns.
            copy.insert(replacement, at: 0)
        } else {
            guard let vector = original.copy() as? PDFPage else {
                throw ImageWriter.WriteError.unsupportedFormat(url.lastPathComponent)
            }
            narrow(vector, to: page)
            copy.insert(vector, at: 0)
        }

        try withExtendedLifetime(sources) {
            guard copy.write(to: destination) else {
                throw ImageWriter.WriteError.encodingFailed(destination.lastPathComponent)
            }
        }
    }

    // MARK: - Images

    private static func applyToImage(
        at url: URL,
        page: Page,
        folder: URL,
        backupFolder: URL?,
        sharedRatio: AspectRatio?
    ) throws {
        guard let type = ImageWriter.contentType(forExtension: url.pathExtension),
              let content = PageRenderer.content(
                  for: page, in: folder, outputRatio: page.outputRatio(sharedRatio: sharedRatio)
              ),
              case .image(let image) = content
        else { throw ImageWriter.WriteError.unsupportedFormat(url.lastPathComponent) }

        try replaceFile(at: url, backupFolder: backupFolder) { temp in
            try ImageWriter.write(image, to: temp, type: type, inheritingMetadataFrom: url)
        }
    }

    // MARK: - PDFs

    /// Cropping a PDF means narrowing its crop box — the page content stays
    /// untouched and fully vector.
    ///
    /// A composition, warp or fine turn cannot be expressed by a crop box, so
    /// a page carrying one is replaced by the corrected pixels. Only that page is:
    /// the rest of the file keeps its own content, and a file whose pages the
    /// document never mentions is not touched at all.
    private static func applyToPDF(
        at url: URL,
        pages: [Page],
        folder: URL,
        backupFolder: URL?,
        sharedRatio: AspectRatio?
    ) throws {
        guard let document = PDFDocument(url: url) else {
            throw ImageWriter.WriteError.unsupportedFormat(url.lastPathComponent)
        }

        // The documents the replacement pages came out of. A page inserted from
        // elsewhere still reads its content through the document that made it,
        // so they have to outlive the write.
        var sources: [PDFDocument] = []

        for page in pages {
            let index = page.source.pdfPage ?? 0
            guard let pdfPage = document.page(at: index) else { continue }

            if page.composition != nil || page.quad != nil || page.tilt != 0 {
                guard let source = rasterizedPage(
                    for: page, in: folder, replacing: pdfPage, sharedRatio: sharedRatio
                ), let replacement = source.page(at: 0) else {
                    throw ImageWriter.WriteError.encodingFailed(url.lastPathComponent)
                }
                sources.append(source)
                // The corrected pixels already carry the crop and both turns,
                // so the page that replaces this one needs nothing further.
                document.removePage(at: index)
                document.insert(replacement, at: index)
                continue
            }

            narrow(pdfPage, to: page)
        }

        try withExtendedLifetime(sources) {
            try replaceFile(at: url, backupFolder: backupFolder) { temp in
                guard document.write(to: temp) else {
                    throw ImageWriter.WriteError.encodingFailed(url.lastPathComponent)
                }
            }
        }
    }

    /// Narrows a PDF page's crop box to what the page is framed on and turns
    /// it — the whole of a crop, for a page that stays vector.
    private static func narrow(_ pdfPage: PDFPage, to page: Page) {
        let box = pdfPage.bounds(for: .cropBox)
        if let crop = page.crop, box.width > 0, box.height > 0 {
            // The stored crop is relative to the page as displayed, so it has
            // to be turned back into the page's own coordinates, and flipped
            // because PDF y grows upwards.
            let inPageSpace = CropGeometry.rotated(crop, by: -pdfPage.rotation)
            let newBox = CGRect(
                x: box.minX + inPageSpace.x * box.width,
                y: box.minY + box.height - (inPageSpace.y + inPageSpace.height) * box.height,
                width: inPageSpace.width * box.width,
                height: inPageSpace.height * box.height
            )
            pdfPage.setBounds(newBox, for: .cropBox)
        }
        if page.rotation != 0 {
            pdfPage.rotation = pdfPage.rotation + page.rotation
        }
    }

    /// A one-page PDF holding the warped page as corrected pixels.
    ///
    /// The correction resamples, so how many pixels it happens to land on says
    /// nothing about how big the page is; the part of the original it covers is
    /// what decides that, and keeping it means a page applied to its own file
    /// still prints at the size it always did.
    private static func rasterizedPage(
        for page: Page,
        in folder: URL,
        replacing pdfPage: PDFPage,
        sharedRatio: AspectRatio?
    ) -> PDFDocument? {
        let box = pdfPage.bounds(for: .cropBox)
        guard box.width > 0, box.height > 0 else { return nil }

        guard let image = PageRenderer.image(
            for: page, in: folder, outputRatio: page.outputRatio(sharedRatio: sharedRatio)
        )
        else { return nil }

        let displayed = displayedSize(of: pdfPage)
        let size: CGSize
        if page.composition != nil {
            // Keep the parts at their original physical scale, including the
            // combined margins and gaps. Using the output image's aspect also
            // avoids stretching it back to the source page's proportions.
            guard let source = ThumbnailProvider.shared.renderedImage(
                for: page.source, in: folder, maxPixel: PageRenderer.pdfRasterSize
            ) else { return nil }
            let pointsPerPixel = max(displayed.width, displayed.height) / CGFloat(max(source.width, source.height))
            size = CGSize(width: CGFloat(image.width) * pointsPerPixel,
                          height: CGFloat(image.height) * pointsPerPixel)
        } else {
            guard let warped = warpedPageSize(for: page, displayed: displayed, sharedRatio: sharedRatio)
            else { return nil }
            size = warped
        }
        guard size.width >= 1, size.height >= 1 else { return nil }

        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: size)
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else { return nil }

        context.beginPage(mediaBox: &mediaBox)
        // As JPEG rather than as raw pixels: this replaces the user's own file,
        // and a scan that grew fivefold on the way through is not an original
        // anybody wants back.
        context.draw(ImageWriter.jpegBacked(image) ?? image, in: mediaBox)
        context.endPage()
        context.closePDF()

        return PDFDocument(data: data as Data)
    }

    /// The page as crops describe it: its crop box with its own rotation
    /// applied, which is what `SourceGeometry` reports and what normalized
    /// coordinates are measured against.
    private static func displayedSize(of pdfPage: PDFPage) -> CGSize {
        let box = pdfPage.bounds(for: .cropBox)
        return pdfPage.rotation % 180 == 0
            ? box.size
            : CGSize(width: box.height, height: box.width)
    }

    /// The size, in points, the corrected content is given: the region of the
    /// page it came from, held to the shape straightening maps it onto and
    /// never smaller than that region in either direction.
    private static func warpedPageSize(
        for page: Page,
        displayed: CGSize,
        sharedRatio: AspectRatio?
    ) -> CGSize? {
        let outputRatio = page.outputRatio(sharedRatio: sharedRatio)
        let region: CropRect
        let aspect: Double

        if let quad = page.quad {
            region = quad.boundingCrop
            guard let value = PageRenderer.straighteningAspect(
                quad: quad, outputRatio: outputRatio, rotation: page.rotation, sourceSize: displayed
            ) else { return nil }
            aspect = value
        } else {
            // The same fit the export makes: a turned rectangle needs more room
            // than the crop itself, and the crop gives up what it cannot have.
            region = TiltGeometry.fitted(
                page.crop ?? CropRect(x: 0, y: 0, width: 1, height: 1),
                tilt: page.tilt,
                sourceSize: displayed
            )
            aspect = CropGeometry.exportedRatio(region, sourceSize: displayed)
        }
        guard aspect > 0 else { return nil }

        let width = max(region.width * displayed.width, region.height * displayed.height * aspect)
        // The shape above is the unrotated page's; the content has already been
        // turned, so the page turns with it.
        let quarterTurn = ((page.rotation % 360) + 360) % 360 % 180 != 0
        return quarterTurn
            ? CGSize(width: width / aspect, height: width)
            : CGSize(width: width, height: width / aspect)
    }

    // MARK: - Safe replacement

    /// Writes to a temporary file first and swaps it in, so an interrupted
    /// run can never leave a half-written original behind.
    private static func replaceFile(
        at url: URL,
        backupFolder: URL?,
        write: (URL) throws -> Void
    ) throws {
        let temp = url.deletingLastPathComponent()
            .appendingPathComponent(".id-fit-tmp-\(UUID().uuidString).\(url.pathExtension)")
        defer { try? FileManager.default.removeItem(at: temp) }

        try write(temp)

        if let backupFolder {
            let backup = backupFolder.appendingPathComponent(url.lastPathComponent)
            // Keep the earliest copy: it is the true original.
            if !FileManager.default.fileExists(atPath: backup.path) {
                try FileManager.default.copyItem(at: url, to: backup)
            }
        }

        _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
    }
}
