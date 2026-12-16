@testable import IdFit

extension ProjectState {
    /// The format every page that can hold one shares — what tests written
    /// around a document-wide format ask about. Nil when any of them is free
    /// or they differ.
    var sharedFormat: AspectRatio? {
        let formats = pages.filter { $0.composition == nil }.map(\.aspectRatio)
        guard let first = formats.first, formats.allSatisfy({ $0 == first }) else { return nil }
        return first
    }
}
