import CryptoKit
import Foundation

/// The folder of untouched copies kept beside the scans.
///
/// A scan is copied before it first changes, and not again after an apply: what
/// stands in the folder then is the app's own work, and the copy already there
/// is the true original. Anything else under that name — another scan saved
/// over the old one, or the file edited elsewhere — is an original too and gets
/// a copy beside the first, `scan (2).png`.
///
/// Telling the two apart takes a record of what each file held when it was
/// copied and when the app wrote it. The record lives in this folder, so it
/// travels and goes with the copies. Without it a file is taken for an
/// original: one copy too many loses nothing.
final class OriginalsBackup {
    let folder: URL
    /// By file, the copy that holds the original of each content it had.
    private var record: [String: [String: String]]

    private static let recordName = "index.json"

    init(in folder: URL) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let saved = try? Data(contentsOf: folder.appendingPathComponent(Self.recordName))
        record = saved.flatMap { try? JSONDecoder().decode([String: [String: String]].self, from: $0) } ?? [:]
    }

    /// Makes sure the original of a file about to change is kept, and answers
    /// with the name of its copy.
    func keep(_ url: URL) throws -> String {
        let file = url.lastPathComponent
        let digest = try Self.digest(of: url)
        if let copy = record[file]?[digest],
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(copy).path)
        {
            return copy
        }
        var names = FileNames(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        let copy = names.claim(file) { base, number in "\(base) (\(number))" }
        try AtomicFile.write(to: folder.appendingPathComponent(copy)) { temporary in
            try FileManager.default.copyItem(at: url, to: temporary)
        }
        note(digest, of: file, keptAs: copy)
        return copy
    }

    /// Remembers that the app itself wrote what the file holds now, and which
    /// copy is the original of it.
    func noteWritten(_ url: URL, keptAs copy: String) {
        guard let digest = try? Self.digest(of: url) else { return }
        note(digest, of: url.lastPathComponent, keptAs: copy)
    }

    /// A record that cannot be written costs a spare copy later on, which is no
    /// reason to stop an apply.
    private func note(_ digest: String, of file: String, keptAs copy: String) {
        record[file, default: [:]][digest] = copy
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? AtomicFile.write(to: folder.appendingPathComponent(Self.recordName)) { temporary in
            try encoder.encode(record).write(to: temporary)
        }
    }

    private static func digest(of url: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: url, options: .mappedIfSafe))
            .map { String(format: "%02x", $0) }.joined()
    }
}
