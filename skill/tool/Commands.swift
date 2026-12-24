import AppKit
import Foundation

enum Commands {
    // MARK: - Looking

    private struct Listing: Encodable {
        struct Scan: Encodable {
            var file: String
            var pdfPage: Int?
            var width: CGFloat?
            var height: CGFloat?
            /// How many pages of the saved document stand on it.
            var pages: Int
        }
        var document: String
        var documentExists: Bool
        var scans: [Scan]
        var missing: [SourceRef]
        var exportedFiles: [String]
    }

    static func sources(_ options: Options) throws {
        let folder = try Folder(options.folder())
        let pages = folder.saved?.pages ?? []
        let existing = StateStore.existingStateFile(in: folder.url)
        let listing = Listing(
            document: (existing ?? StateStore.stateFileURL(for: folder.url)).path,
            documentExists: existing != nil,
            scans: folder.scans.map { ref in
                let size = folder.size(of: ref)
                return .init(
                    file: ref.file, pdfPage: ref.pdfPage, width: size?.width, height: size?.height,
                    pages: pages.count { $0.source == ref })
            },
            missing: folder.saved?.missingSources(given: folder.scans).sorted { $0.label < $1.label } ?? [],
            exportedFiles: folder.saved?.exportedFiles ?? [])
        print(String(decoding: try encode(listing), as: UTF8.self))
    }

    static func view(_ options: Options) throws {
        let folder = try Folder(options.folder())
        let output = try directory(options.output(outside: folder.url))
        let size = try options.size(default: 1600)
        let region = try options.region()
        let wanted = options.value("--page")
        let scans = folder.scans.enumerated().filter { wanted == nil || $0.element.label == wanted }
        guard !scans.isEmpty else { throw ToolError(wanted.map { "no scan is called \($0)" } ?? "no scans here") }

        var cells: [Picture.Cell] = []
        for (index, ref) in scans {
            // Enlarging a part takes more pixels of the whole.
            let zoom = region.map { max($0.width, $0.height) } ?? 1
            guard let whole = picture(of: ref, in: folder, maxPixel: min(size / zoom, 10000)) else {
                Tool.note("unreadable: \(ref.label)")
                continue
            }
            let shown = Picture.enlarged(PageRenderer.crop(whole, to: region), to: size)
            let image = options.has("--no-grid") ? shown : Picture.grid(over: shown, region: region ?? .whole)
            let file = output.appendingPathComponent(ref.pictureName(index))
            try Picture.write(image, to: file)
            print(file.path)
            cells.append(.init(image: whole, caption: "\(index + 1). \(ref.label)"))
        }
        if wanted == nil, region == nil { try overview(cells, in: output) }
    }

    // MARK: - Drafting

    static func draft(_ options: Options) throws {
        let folder = try Folder(options.folder())
        let output = try options.output(outside: folder.url)
        guard !FileManager.default.fileExists(atPath: output.path) else {
            throw ToolError("\(output.path) exists already")
        }
        var state = folder.opened(folder.saved ?? ProjectState())
        for index in state.pages.indices where isBare(state.pages[index]) {
            propose(for: &state.pages[index], in: folder, options)
        }
        try encode(state).write(to: output, options: .atomic)
        print(output.path)
    }

    /// A page nobody has decided anything about. The rest is somebody's work.
    private static func isBare(_ page: Page) -> Bool {
        !page.isEdited && !page.isReset && !page.autoDetected && page.composition == nil
            && page.aspectRatio == nil && !page.isDeleted && page.mergeGroup == nil
    }

    private static func propose(for page: inout Page, in folder: Folder, _ options: Options) {
        let size = folder.size(of: page.source)
        if options.has("--detect") {
            page.autoDetected = true
            if let found = DocumentEdgeDetector.detect(for: page.source, in: folder.url) {
                page.adopt(found, straightening: true, sourceSize: size)
            } else {
                Tool.note("no edges found: \(page.source.label)")
            }
        }
        if options.has("--level"), page.quad == nil, page.composition == nil {
            let region = page.framedRegion(sourceSize: size)
            if let tilt = TextLeveler.levelingTilt(for: page.source, in: folder.url, region: region) {
                page.setTilt(tilt, sourceSize: size)
            } else {
                Tool.note("no lines of text found: \(page.source.label)")
            }
        }
    }

    // MARK: - Checking

    static func check(_ options: Options) throws {
        let folder = try Folder(options.folder())
        let state = try checked(options.draft(), in: folder)
        guard options.value("--out") != nil else { return }
        let output = try directory(options.output(outside: folder.url))
        let size = try options.size(default: 1200)

        var cells: [Picture.Cell] = []
        for (index, page) in state.pages.enumerated() {
            guard let scan = picture(of: page.source, in: folder, maxPixel: size) else { continue }
            let result = PageRenderer.render(scan, for: page)
            let file = output.appendingPathComponent(page.source.pictureName(index))
            try Picture.write(Picture.framing(of: page, on: scan, result: result), to: file)
            print(file.path)
            var caption = "\(index + 1). \(page.source.label)"
            if page.isDeleted { caption += " — DELETED" }
            if let number = page.mergeGroup.flatMap({ state.mergeNumbers[$0] }) { caption += " — PDF \(number)" }
            cells.append(.init(image: result ?? scan, caption: caption))
        }
        try overview(cells, in: output)
    }

    static func save(_ options: Options) throws {
        let folder = try Folder(options.folder())
        let draft = try options.draft()
        let state = try checked(draft, in: folder)

        // An open window holds the document in memory: it would not show this
        // one, and its next edit would write the old one back over it.
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "net.shershnev.id-fit")
        guard running.isEmpty || options.has("--not-open") else {
            throw ToolError(
                "ID Fit is running. Have the person close its window on this folder, then pass --not-open")
        }
        if let existing = StateStore.existingStateFile(in: folder.url) {
            guard options.has("--replace") else {
                throw ToolError("the folder has a document already, \(existing.path); pass --replace to replace it")
            }
            let kept = draft.deletingPathExtension().appendingPathExtension("previous-\(UUID().uuidString).json")
            try FileManager.default.copyItem(at: existing, to: kept)
            print("previous document kept: \(kept.path)")
        }
        try StateStore.save(state, to: folder.url)
        print("saved: \(StateStore.existingStateFile(in: folder.url)?.path ?? "")")
    }

    /// Reads a draft, says what there is to say about it, and answers with the
    /// state as the app would open it. Throws when something in it is wrong.
    private static func checked(_ draft: URL, in folder: Folder) throws -> ProjectState {
        let data = try Data(contentsOf: draft)
        let review = try Review(of: data, in: folder)
        for warning in review.warnings { print("warning: \(warning)") }
        for error in review.errors { print("error: \(error)") }
        guard review.errors.isEmpty else { throw ToolError("the draft has \(review.errors.count) error(s)") }
        print(review.summary)
        return review.opened
    }

    // MARK: - Helpers

    private static func picture(of ref: SourceRef, in folder: Folder, maxPixel: CGFloat) -> CGImage? {
        ThumbnailProvider.shared.renderedImage(for: ref, in: folder.url, maxPixel: maxPixel)
    }

    /// Several sheets when one would be too small to read.
    private static func overview(_ cells: [Picture.Cell], in output: URL) throws {
        let perSheet = 20
        for start in stride(from: 0, to: cells.count, by: perSheet) {
            let name = cells.count > perSheet ? "overview-\(start / perSheet + 1).jpg" : "overview.jpg"
            let file = output.appendingPathComponent(name)
            try Picture.write(Picture.sheet(Array(cells[start..<min(start + perSheet, cells.count)])), to: file)
            print(file.path)
        }
    }

    private static func directory(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
}
