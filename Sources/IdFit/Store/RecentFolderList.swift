import Foundation
import Observation

/// The folders worked on before, newest first — one list for the whole app.
///
/// Every window adds to it and every welcome screen shows it. A list per
/// window, as there used to be, had each of them write out its own copy and
/// drop what the others had added.
@MainActor @Observable
final class RecentFolderList {
    static let shared = RecentFolderList()

    private static let key = "recentFolderPaths"

    private(set) var folders: [URL]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        folders = (defaults.stringArray(forKey: Self.key) ?? [])
            .filter { !RecentFolders.isScratch($0) }
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// Folders that are actually there right now — one can have been deleted,
    /// renamed, or left on a drive that is not mounted at the moment. They stay
    /// in the list, so unplugging a drive does not erase its history.
    var present: [URL] {
        folders.filter { FolderScanner.folder(for: $0) == $0 }
    }

    func add(_ folder: URL) {
        let path = folder.standardizedFileURL.path
        guard !RecentFolders.isScratch(path) else { return }
        store(RecentFolders.adding(path, to: folders.map(\.path)))
    }

    /// Drops one folder — the way out of a list filled with folders that were
    /// only ever opened once.
    func forget(_ folder: URL) {
        store(folders.map(\.path).filter { $0 != folder.path })
    }

    private func store(_ paths: [String]) {
        guard paths != folders.map(\.path) else { return }
        folders = paths.map { URL(fileURLWithPath: $0, isDirectory: true) }
        defaults.set(paths, forKey: Self.key)
    }
}
