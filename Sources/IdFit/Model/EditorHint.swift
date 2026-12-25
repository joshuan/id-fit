import Foundation

/// The one line of guidance the page editor shows under a page, named after the
/// gesture that page is waiting for.
///
/// Each kind is said once. Guidance that comes back on every page stops being
/// read and turns into something to look past, so a hint that has been shown —
/// or waved away — is remembered as read and stays quiet until somebody asks
/// for it again.
enum EditorHint: String, CaseIterable, Sendable {
    /// Straightening: the four handles go onto the document's own corners.
    case straighten
    /// Nothing framed yet, so the crop is drawn on the page.
    case drawCrop
    /// There is a crop, and a corner can be pulled out of square with ⌘.
    case perspective
    /// A page with a format can be given white margin past its scan with ⌥.
    case margins
    /// A framed page can be seen as it will come out while Space is held.
    case result

    var text: String {
        switch self {
        case .straighten:
            "Drag each corner onto the document's own corners"
        case .drawCrop:
            "Drag on the page to crop this page — a format for the selected pages is in the toolbar"
        case .perspective:
            "Hold ⌘ while dragging a corner to correct perspective"
        case .margins:
            "Hold ⌥ while dragging to reach past the scan — the rest is filled with white"
        case .result:
            "Hold Space to see the result at full size"
        }
    }

    var icon: String {
        switch self {
        case .straighten: "skew"
        case .drawCrop: "hand.draw"
        case .perspective: "command"
        case .margins: "option"
        case .result: "eye"
        }
    }

    /// What to say about this page, of what has not been said before.
    static func next(for page: Page, read: Set<EditorHint>) -> EditorHint? {
        candidates(for: page).first { !read.contains($0) }
    }

    private static func candidates(for page: Page) -> [EditorHint] {
        if page.isUnfinished { return [] }
        if page.composition != nil { return [.result] }
        if page.quad != nil { return [.straighten, .result] }
        if page.crop == nil { return [.drawCrop] }
        // A framed page has several things to learn, one at a time; margins
        // only where there is a format for them to make up.
        return page.aspectRatio != nil && page.tilt == 0 ? [.perspective, .margins, .result] : [.perspective, .result]
    }

    /// One defaults key for all of them, so a second window sees the same hint
    /// go quiet as the first.
    static let storageKey = "readEditorHints"

    static func read(from stored: String) -> Set<EditorHint> {
        Set(stored.split(separator: " ").compactMap { EditorHint(rawValue: String($0)) })
    }

    /// Sorted, so the same set is always written the same way and a stored
    /// value only changes when what it says changes.
    static func storing(_ hints: Set<EditorHint>) -> String {
        hints.map(\.rawValue).sorted().joined(separator: " ")
    }

    static func marking(_ hint: EditorHint, readIn stored: String) -> String {
        storing(read(from: stored).union([hint]))
    }
}
