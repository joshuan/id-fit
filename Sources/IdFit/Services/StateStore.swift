import Foundation

/// Reads and writes the document file that sits in the working folder.
///
/// It is deliberately visible: it is the document, it can be clicked to open
/// the folder in ID Fit, and hiding the one file that carries all the work
/// only makes it easy to lose. The contents are JSON.
enum StateStore {
    static let fileExtension = "idfit"
    /// What every document used to be called, before they took the folder's
    /// name. Folders written by those versions keep it.
    static let legacyDocumentName = "Document.idfit"
    /// Earlier versions kept a hidden dotfile.
    static let legacyFileName = ".id-fit.json"

    /// Where a new document goes. Named after its folder: several of them open
    /// at once, or sitting in a search result, are otherwise all "Document".
    static func stateFileURL(for folder: URL) -> URL {
        folder.appendingPathComponent(documentName(for: folder), isDirectory: false)
    }

    static func documentName(for folder: URL) -> String {
        // "/" cannot occur in a path component and ":" is what Finder shows as
        // one, so a folder named with either would make a file that reads as
        // something else entirely.
        let cleaned = folder.standardizedFileURL.lastPathComponent
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // A volume root has no name worth taking, and a name that is nothing
        // but dots would make the document hidden — the one thing it must not
        // be.
        let usable =
            cleaned.trimmingCharacters(in: CharacterSet(charactersIn: ".")).isEmpty
            ? "Document"
            : cleaned
        return "\(usable).\(fileExtension)"
    }

    /// The document to read: the usual name, else any `.idfit` in the folder
    /// so a renamed one still works, else the old hidden file.
    static func existingStateFile(in folder: URL) -> URL? {
        let manager = FileManager.default
        let expected = stateFileURL(for: folder)
        if manager.fileExists(atPath: expected.path) { return expected }

        if let entries = try? manager.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil
        ) {
            let documents =
                entries
                .filter { $0.pathExtension.lowercased() == fileExtension }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            if let first = documents.first { return first }
        }

        let legacy = folder.appendingPathComponent(legacyFileName, isDirectory: false)
        return manager.fileExists(atPath: legacy.path) ? legacy : nil
    }

    /// Whether the folder is still kept by the old hidden dotfile, and so
    /// wants writing out as a visible document even if nothing else changed.
    static func usesLegacyDocument(in folder: URL) -> Bool {
        guard let url = existingStateFile(in: folder) else { return false }
        return url.pathExtension.lowercased() != fileExtension
    }

    enum LoadError: LocalizedError {
        case newerVersion(String)

        var errorDescription: String? {
            switch self {
            case .newerVersion(let name):
                "“\(name)” was saved by a newer version of ID Fit. Update the app to open this folder."
            }
        }
    }

    /// Returns nil when the folder has not been opened before.
    ///
    /// A document from a later version is refused rather than read for what
    /// this one understands of it: the next save would write the rest away.
    static func load(from folder: URL) throws -> ProjectState? {
        guard let url = existingStateFile(in: folder) else { return nil }
        let state = try JSONDecoder().decode(ProjectState.self, from: Data(contentsOf: url))
        guard state.version <= ProjectState.currentVersion else {
            throw LoadError.newerVersion(url.lastPathComponent)
        }
        return state
    }

    static func save(_ state: ProjectState, to folder: URL) throws {
        let encoder = JSONEncoder()
        // Stable, human-readable output keeps cloud-sync diffs small.
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)

        // Keep writing to whichever document the folder already uses, so a
        // renamed one is not orphaned by a second file appearing beside it.
        let destination =
            existingStateFile(in: folder)
            .flatMap { $0.pathExtension.lowercased() == fileExtension ? $0 : nil }
            ?? stateFileURL(for: folder)
        try data.write(to: destination, options: .atomic)

        // Having written the visible document, the old hidden file is only a
        // stale copy of it.
        let legacy = folder.appendingPathComponent(legacyFileName, isDirectory: false)
        if FileManager.default.fileExists(atPath: legacy.path) {
            try? FileManager.default.removeItem(at: legacy)
        }
    }
}
