import CoreGraphics
import Foundation
import Testing

@testable import IdFit

/// The two things every file the app writes goes through: a name nobody has,
/// and a write that either happens or leaves things as they were.
@Suite struct FileSafetyTests {
    private struct Interrupted: Error {}

    @Test func aTakenNameIsNumberedOn() {
        var names = FileNames(["scan.png", "scan-2.png"])
        #expect(names.claim("scan.png") == "scan-3.png")
        #expect(names.claim("scan.png") == "scan-4.png")
        #expect(names.claim("other.png") == "other.png")
    }

    /// The disk tells names apart no more than this.
    @Test func capitalsDoNotMakeAnotherName() {
        var names = FileNames(["SCAN.PNG"])
        #expect(names.contains("scan.png"))
        #expect(names.claim("scan.png") == "scan-2.png")
    }

    @Test func aFailedWriteLeavesTheOldFileAndNothingElse() throws {
        let folder = try ScanFolder()
        let file = folder.file("out.pdf")
        try Data("before".utf8).write(to: file)

        #expect(throws: Interrupted.self) {
            try AtomicFile.write(to: file) { temporary in
                try Data("half of it".utf8).write(to: temporary)
                throw Interrupted()
            }
        }

        #expect(try Data(contentsOf: file) == Data("before".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path) == ["out.pdf"])
    }

    @Test func aWriteReplacesOrCreates() throws {
        let folder = try ScanFolder()
        let file = folder.file("out.txt")
        for text in ["first", "second"] {
            try AtomicFile.write(to: file) { try Data(text.utf8).write(to: $0) }
            #expect(try Data(contentsOf: file) == Data(text.utf8))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path) == ["out.txt"])
    }

    @Test func aFileIsItselfByAnyPath() throws {
        let folder = try ScanFolder()
        try Data().write(to: folder.file("a.txt"))
        try Data().write(to: folder.file("b.txt"))
        let link = folder.file("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.url)

        #expect(folder.file("a.txt").isSameFile(as: link.appendingPathComponent("a.txt")))
        #expect(!folder.file("a.txt").isSameFile(as: folder.file("b.txt")))
        #expect(!folder.file("a.txt").isSameFile(as: folder.file("absent.txt")))
    }
}
