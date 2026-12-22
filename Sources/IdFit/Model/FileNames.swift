import Foundation

/// The names already in use somewhere, and new ones that keep clear of them.
///
/// Most Macs keep `Scan.jpg` and `scan.JPG` as one file, so names are compared
/// without regard to case: a new file under a name that only looks free would
/// be written over the one that has it.
struct FileNames {
    private var taken: Set<String>

    init(_ names: some Sequence<String> = []) {
        taken = Set(names.map { $0.lowercased() })
    }

    func contains(_ name: String) -> Bool { taken.contains(name.lowercased()) }

    /// Takes this name, or the next free one beside it: `scan.jpg` becomes
    /// `scan-2.jpg` and keeps counting. The new file belongs next to the one
    /// it is named after in a listing.
    mutating func claim(_ name: String) -> String {
        claim(name) { base, number in "\(base)-\(number)" }
    }

    /// As above, numbering in another style.
    mutating func claim(_ name: String, numbering: (_ base: String, _ number: Int) -> String) -> String {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = name
        var number = 2
        while contains(candidate) {
            let numbered = numbering(base, number)
            candidate = ext.isEmpty ? numbered : "\(numbered).\(ext)"
            number += 1
        }
        taken.insert(candidate.lowercased())
        return candidate
    }
}
