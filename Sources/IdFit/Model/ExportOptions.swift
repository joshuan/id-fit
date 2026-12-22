import CoreGraphics

/// What the user asked for when exporting.
struct ExportOptions: Equatable, Sendable {
    enum Format: String, CaseIterable, Identifiable, Sendable {
        /// One document, every page in order.
        case pdf
        /// One JPEG per page.
        case jpeg
        /// One file per page, each keeping the format it came in.
        case originalFormat

        var id: String { rawValue }

        var title: String {
            switch self {
            case .pdf: "PDF"
            case .jpeg: "JPEG images"
            case .originalFormat: "Images in their original formats"
            }
        }

        var writesSeparateFiles: Bool { self != .pdf }
    }

    enum Naming: String, CaseIterable, Identifiable, Sendable {
        /// 001, 002, 003 — page order, plainly.
        case sequential
        /// The name the scan already has, so a page can still be recognised.
        case original

        var id: String { rawValue }

        var title: String {
            switch self {
            case .sequential: "Numbered in page order"
            case .original: "Named after the original scans"
            }
        }

        var detail: String {
            switch self {
            case .sequential: "001, 002, 003 …"
            case .original: "A page used twice gets “(2)” added, so nothing is overwritten."
            }
        }
    }

    var format: Format = .pdf
    var paper: PaperSize = .fitContent
    var naming: Naming = .sequential
}

/// The paper an exported PDF is laid out on.
enum PaperSize: String, CaseIterable, Identifiable, Sendable {
    case a4
    case usLetter
    case fitContent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .a4: "A4"
        case .usLetter: "US Letter"
        case .fitContent: "Fit to content"
        }
    }

    var detail: String {
        switch self {
        case .a4, .usLetter:
            "Every page uses the same paper size; orientation follows the crop."
        case .fitContent:
            "Pages match the cropped scan exactly, with no margins."
        }
    }

    /// Portrait dimensions in points; nil means "follow the content".
    var portraitSize: CGSize? {
        switch self {
        case .a4: CGSize(width: 595.276, height: 841.89)
        case .usLetter: CGSize(width: 612, height: 792)
        case .fitContent: nil
        }
    }
}
