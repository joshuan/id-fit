import CoreGraphics
import Foundation

/// A folder read the way the app reads it on opening.
struct Folder {
    let url: URL
    /// The document it holds, nil for one that was never saved.
    let saved: ProjectState?
    /// The scans in it, in Finder's order, without the app's own exports.
    let scans: [SourceRef]

    init(_ url: URL) throws {
        self.url = url
        saved = try StateStore.load(from: url)
        let exported = Set(saved?.exportedFiles ?? [])
        scans = FolderScanner.discoverSources(in: url).filter { !exported.contains($0.file) }
    }

    func size(of ref: SourceRef) -> CGSize? { SourceGeometry.shared.size(for: ref, in: url) }

    /// The state the app would show for `state`: new scans at the end, every
    /// page consistent.
    func opened(_ state: ProjectState) -> ProjectState {
        var state = state.reconciled(with: scans)
        state.version = ProjectState.currentVersion
        for index in state.pages.indices {
            state.pages[index].restoreConsistency(sourceSize: size(of: state.pages[index].source))
        }
        return state
    }
}

extension SourceRef {
    /// How the tool names a source: the file, and the page's index as the
    /// document writes it.
    var label: String { pdfPage.map { "\(file)#\($0)" } ?? file }

    /// A name for a picture of it, numbered to keep the order.
    func pictureName(_ index: Int) -> String {
        String(format: "%03d-", index + 1) + label.replacingOccurrences(of: "#", with: "-p") + ".jpg"
    }
}
