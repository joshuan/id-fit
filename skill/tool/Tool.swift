import AppKit
import Foundation

/// The command line an agent prepares a folder with. It never writes to a scan:
/// the only file it puts among them is the folder's document.
@main
enum Tool {
    static let usage = """
        usage: idfit <command> <folder> [options]

          sources <folder>
              The scans of the folder as JSON, and whether it holds a document.

          view <folder> --out <dir> [--page <file[#pdfPage]>] [--region x,y,w,h] [--size <pixels>] [--no-grid]
              Upright pictures of the scans under a grid of the fractions the
              document measures in, and overview.jpg with all of them. --region
              enlarges a part of the scan; the grid goes on counting in
              fractions of the whole scan.

          draft <folder> --out <file> [--detect] [--level]
              The document as the app would have it on opening the folder: what
              is saved already, and a bare page for every new scan. --detect
              frames the bare pages as Auto-Straighten does, --level turns them
              by their lines of text.

          check <folder> <file> [--out <dir>] [--size <pixels>]
              Finds what is wrong with a draft and says what applying it would
              do. With --out, draws every page: the scan with its framing
              outlined beside the result, and overview.jpg of the results.

          save <folder> <file> [--replace] [--not-open]
              Checks the draft and writes it as the folder's document. --replace
              allows for one that exists, which is kept beside the draft.
              --not-open says that no ID Fit window shows the folder.

        exit codes: 0 done, 1 the draft or the folder is not right, 2 wrong usage
        """

    static func main() {
        do {
            var arguments = Array(CommandLine.arguments.dropFirst())
            guard let command = arguments.first, !["help", "--help", "-h"].contains(command) else {
                print(usage)
                return
            }
            arguments.removeFirst()
            try run(command, Options(arguments, of: command))
        } catch let error as UsageError {
            fail(error.message + "\n\n" + usage, code: 2)
        } catch {
            fail(error.localizedDescription, code: 1)
        }
    }

    private static func run(_ command: String, _ options: Options) throws {
        switch command {
        case "sources": try Commands.sources(options)
        case "view": try Commands.view(options)
        case "draft": try Commands.draft(options)
        case "check": try Commands.check(options)
        case "save": try Commands.save(options)
        default: throw UsageError(message: "unknown command: \(command)")
        }
    }

    private static func fail(_ message: String, code: Int32) -> Never {
        note("error: \(message)")
        exit(code)
    }

    /// Something to know that is not the answer itself.
    static func note(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}

struct UsageError: Error { var message: String }

struct ToolError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

/// What was typed after the command.
struct Options {
    private var positional: [String] = []
    private var values: [String: String] = [:]
    private var flags: Set<String> = []

    /// The options each command takes: those with a value, then the bare ones.
    private static let known: [String: (values: Set<String>, flags: Set<String>)] = [
        "sources": ([], []),
        "view": (["--out", "--page", "--region", "--size"], ["--no-grid"]),
        "draft": (["--out"], ["--detect", "--level"]),
        "check": (["--out", "--size"], []),
        "save": ([], ["--replace", "--not-open"]),
    ]

    init(_ arguments: [String], of command: String) throws {
        let known = Self.known[command] ?? ([], [])
        var rest = arguments[...]
        while let argument = rest.popFirst() {
            if known.flags.contains(argument) {
                flags.insert(argument)
            } else if known.values.contains(argument) {
                guard let value = rest.popFirst() else { throw UsageError(message: "\(argument) needs a value") }
                values[argument] = value
            } else if argument.hasPrefix("--") {
                throw UsageError(message: "\(command) has no option \(argument)")
            } else {
                positional.append(argument)
            }
        }
    }

    func has(_ flag: String) -> Bool { flags.contains(flag) }
    func value(_ name: String) -> String? { values[name] }

    func folder() throws -> URL {
        guard let path = positional.first else { throw UsageError(message: "which folder?") }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue
        else { throw ToolError("there is no folder at \(url.path)") }
        return url
    }

    func draft() throws -> URL {
        guard positional.count == 2 else { throw UsageError(message: "which draft?") }
        return URL(fileURLWithPath: positional[1])
    }

    /// A place for files that are not scans. Inside the folder of scans they
    /// would come back as pages.
    func output(outside folder: URL) throws -> URL {
        guard let path = value("--out") else { throw UsageError(message: "--out is needed") }
        let url = URL(fileURLWithPath: path)
        let inside = url.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        guard !inside.hasPrefix(folder.resolvingSymlinksInPath().standardizedFileURL.path + "/") else {
            throw ToolError("--out must lie outside the folder of scans")
        }
        return url
    }

    func size(default standard: CGFloat) throws -> CGFloat {
        guard let text = value("--size") else { return standard }
        guard let size = Double(text), (200...8000).contains(size) else {
            throw UsageError(message: "--size takes 200 to 8000 pixels")
        }
        return size
    }

    func region() throws -> CropRect? {
        guard let text = value("--region") else { return nil }
        let numbers = text.split(separator: ",").compactMap { Double($0) }
        guard numbers.count == 4, numbers[2] > 0, numbers[3] > 0 else {
            throw UsageError(message: "--region takes x,y,width,height in fractions of the scan")
        }
        return CropRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]).clampedToUnitSquare()
    }
}
