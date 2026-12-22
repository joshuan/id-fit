import Foundation

/// Writes a file so that it is either there whole or not there at all.
///
/// Everything goes to a hidden temporary file beside the destination first and
/// is moved into place once it is complete. A run that fails or is interrupted
/// leaves whatever was there before, and a writer can read the very file it is
/// about to replace.
enum AtomicFile {
    static func write(to destination: URL, _ produce: (_ temporary: URL) throws -> Void) throws {
        let manager = FileManager.default
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".id-fit-tmp-\(UUID().uuidString).\(destination.pathExtension)")
        defer { try? manager.removeItem(at: temporary) }

        try produce(temporary)

        if manager.fileExists(atPath: destination.path) {
            _ = try manager.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try manager.moveItem(at: temporary, to: destination)
        }
    }
}

extension URL {
    /// Whether both name one file on disk — through a symbolic link, or spelled
    /// in another case on a volume that does not tell the two apart.
    func isSameFile(as other: URL) -> Bool {
        let one = standardizedFileURL.resolvingSymlinksInPath()
        let two = other.standardizedFileURL.resolvingSymlinksInPath()
        if one == two { return true }
        guard let first = one.fileIdentifier, let second = two.fileIdentifier else { return false }
        return first.isEqual(second)
    }

    private var fileIdentifier: (any NSObjectProtocol)? {
        try? resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
    }
}
