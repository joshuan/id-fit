import CoreGraphics
import Foundation

/// What is to be said about a draft before it becomes the folder's document.
struct Review {
    /// The draft as the app would open it.
    let opened: ProjectState
    private(set) var errors: [String] = []
    private(set) var warnings: [String] = []

    private let folder: Folder

    init(of data: Data, in folder: Folder) throws {
        self.folder = folder
        let raw = try JSONSerialization.jsonObject(with: data)
        let draft: ProjectState
        do {
            draft = try JSONDecoder().decode(ProjectState.self, from: data)
        } catch let error as DecodingError {
            throw ToolError("the app could not read this draft: \(Self.describe(error))")
        }
        opened = folder.opened(draft)

        errors += try Self.unknownKeys(in: raw, against: Self.everyKey(), at: "").map {
            "\($0) is not a field of the document; the app would drop it"
        }
        if draft.version > ProjectState.currentVersion {
            errors.append("version \(draft.version) is newer than this app reads (\(ProjectState.currentVersion))")
        }
        reviewDocument(draft)
        for (index, page) in draft.pages.enumerated() { review(page, at: index) }
    }

    /// What applying the whole document would do.
    var summary: String {
        let plan = ApplyPlan(opened.pages)
        var lines = ["\(opened.pages.count) pages. Applied, they would:"]
        for file in plan.rewrittenFiles.sorted() { lines.append("  rewrite \(file)") }
        for page in plan.spilled { lines.append("  write a new file for a second page on \(page.source.label)") }
        for group in plan.merges {
            lines.append("  combine into one PDF: \(group.map(\.source.label).joined(separator: ", "))")
        }
        for file in plan.removal.trashed.keys.sorted() { lines.append("  move \(file) to the Trash") }
        for page in plan.removal.cut.keys.sorted().flatMap({ plan.removal.cut[$0] ?? [] }) {
            lines.append("  cut \(page.source.label) out of its PDF")
        }
        for page in plan.removal.forgotten { lines.append("  drop one page on \(page.source.label), keeping the file") }
        if plan.isEmpty { lines.append("  change no file") }
        return lines.joined(separator: "\n")
    }

    // MARK: - The document

    private mutating func reviewDocument(_ draft: ProjectState) {
        let ids = Dictionary(grouping: draft.pages, by: \.id)
        for (id, pages) in ids where pages.count > 1 { errors.append("\(pages.count) pages share the id \(id)") }

        let known = Set(draft.pages.map(\.source)).union(draft.retainedSources)
        for scan in folder.scans where !known.contains(scan) && !draft.exportedFiles.contains(scan.file) {
            warnings.append("\(scan.label) has no page; the app adds one at the end")
        }
        for page in folder.saved?.pages ?? [] where ids[page.id] == nil {
            warnings.append("the saved document's page \(page.id) on \(page.source.label) is not in the draft")
        }
        for file in draft.exportedFiles where !(folder.saved?.exportedFiles.contains(file) ?? false) {
            warnings.append("exportedFiles hides \(file), which the app did not export")
        }
    }

    // MARK: - A page

    private mutating func review(_ page: Page, at index: Int) {
        let name = "page \(index + 1) (\(page.source.label))"
        if !folder.scans.contains(page.source) {
            if folder.saved?.pages.contains(where: { $0.source == page.source }) == true {
                warnings.append("\(name): the file is missing; the page is kept until it is back")
            } else {
                errors.append("\(name): there is no such scan in the folder")
            }
        }
        if page.rotation % 90 != 0 { errors.append("\(name): rotation is 0, 90, 180 or 270") }
        if abs(page.tilt) > TiltGeometry.limit { errors.append("\(name): tilt goes no further than ±45") }
        if page.tilt != 0, page.quad != nil { errors.append("\(name): tilt and quad exclude each other") }
        if let format = page.aspectRatio, !(format.width > 0 && format.height > 0) {
            errors.append("\(name): format needs a positive width and height")
        }
        if let quad = page.quad { review(quad, called: "\(name): quad") }
        if let crop = page.crop { review(crop, of: page, called: name) }
        if let parts = page.composition {
            if page.crop != nil || page.quad != nil || page.tilt != 0 || page.aspectRatio != nil {
                errors.append("\(name): a composition takes the place of crop, quad, tilt and format")
            }
            if !parts.isComplete {
                errors.append("\(name): \(parts.partCount) parts are asked for and \(parts.regions.count) given")
            }
            for (number, region) in parts.regions.enumerated() {
                review(region, called: "\(name): part \(number + 1)")
            }
        }
        if errors.isEmpty, let result = opened.page(page.id) { reviewFit(of: page, opened: result, called: name) }
    }

    private mutating func review(_ quad: DocumentQuad, called name: String) {
        if !quad.isConvex {
            errors.append("\(name) must go topLeft, topRight, bottomRight, bottomLeft as seen on the unrotated scan")
        } else if quad != quad.clampedToUnitSquare() {
            errors.append("\(name) reaches outside the scan")
        }
    }

    private mutating func review(_ crop: CropRect, of page: Page, called name: String) {
        guard crop.width > 0, crop.height > 0 else {
            errors.append("\(name): the crop is empty")
            return
        }
        guard crop.extendsBeyondScan else { return }
        if page.tilt != 0 {
            errors.append("\(name): a tilted crop cannot reach past the scan")
        } else if page.quad == nil {
            warnings.append("\(name): the crop reaches past the scan, which adds white margins")
        }
    }

    /// The app refits a crop that does not keep its format or its tilt.
    private mutating func reviewFit(of page: Page, opened: Page, called name: String) {
        if opened.transposedRatio != page.transposedRatio {
            warnings.append("\(name): the corners make transposedRatio \(opened.transposedRatio)")
        }
        guard let after = opened.crop, page.quad == nil else { return }
        if let before = page.crop, before.isClose(to: after, tolerance: 0.003) { return }
        func text(_ crop: CropRect) -> String {
            String(format: "x %.4f y %.4f width %.4f height %.4f", crop.x, crop.y, crop.width, crop.height)
        }
        warnings.append(
            "\(name): to keep its format and tilt the crop \(page.crop.map(text) ?? "nobody gave") becomes \(text(after))"
        )
    }

    // MARK: - Fields

    /// Every field a document can have, read off one that has them all.
    private static func everyKey() throws -> Any {
        let quad = DocumentQuad(.whole)
        let page = Page(
            source: SourceRef(file: "scan.pdf", pdfPage: 0), rotation: 90, crop: .whole, quad: quad, tilt: 1,
            isReset: true, aspectRatio: AspectRatio(width: 1, height: 1),
            composition: PartComposition(regions: [quad]), isDeleted: true, mergeGroup: UUID())
        let state = ProjectState(pages: [page], exportedFiles: ["a.pdf"], retainedSources: [page.source])
        return try JSONSerialization.jsonObject(with: JSONEncoder().encode(state))
    }

    /// Decoding passes over what it does not know, so a misspelt field would
    /// go unnoticed.
    private static func unknownKeys(in value: Any, against template: Any, at path: String) -> [String] {
        if let object = value as? [String: Any], let template = template as? [String: Any] {
            return object.keys.sorted().flatMap { key -> [String] in
                guard let inside = object[key], let known = template[key] else { return [path + key] }
                return unknownKeys(in: inside, against: known, at: "\(path)\(key).")
            }
        }
        if let list = value as? [Any], let known = (template as? [Any])?.first {
            return list.enumerated().flatMap { index, item in
                unknownKeys(in: item, against: known, at: "\(path.dropLast())[\(index)].")
            }
        }
        return []
    }

    private static func describe(_ error: DecodingError) -> String {
        func place(_ context: DecodingError.Context) -> String {
            let path = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
            return "\(path.isEmpty ? "the document" : path): \(context.debugDescription)"
        }
        switch error {
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
            return place(context)
        case .keyNotFound(let key, let context):
            return "\(place(context)) (\(key.stringValue))"
        @unknown default:
            return error.localizedDescription
        }
    }
}
