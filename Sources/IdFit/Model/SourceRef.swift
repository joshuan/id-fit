import Foundation

/// A reference to page content inside the working folder: either a whole image
/// file, or a single page of a PDF file.
struct SourceRef: Hashable, Codable, Sendable {
    /// Path relative to the working folder, always using `/` separators, so
    /// the state file stays valid when the folder moves between machines.
    var file: String
    /// 0-based page index when `file` is a PDF; nil for plain images.
    var pdfPage: Int?

    init(file: String, pdfPage: Int? = nil) {
        self.file = file
        self.pdfPage = pdfPage
    }

    func url(in folder: URL) -> URL { folder.appendingPathComponent(file) }

    /// Human-readable name for messages, e.g. "scans.pdf (page 3)".
    var displayName: String {
        pdfPage.map { "\(file) (page \($0 + 1))" } ?? file
    }
}

extension URL {
    var isPDF: Bool { pathExtension.lowercased() == "pdf" }
}
