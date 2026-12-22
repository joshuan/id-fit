import SwiftUI

/// What the progress turns into once an apply has gone through: a checkmark
/// that says so and goes away by itself. An alert here had to be dismissed
/// after every apply, which is a click spent on being told what was asked for.
struct AppliedBadge: View {
    /// Long enough for the checkmark to be seen, which is what a window closing
    /// on the strength of it waits for.
    static let timeToBeSeen: Duration = .seconds(1.2)

    let result: ApplyResult
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 34))
                .foregroundStyle(.green)
            Text("Applied")
                .font(.headline)
            if !details.isEmpty {
                Text(details.joined(separator: "\n"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .truncationMode(.middle)
            }
        }
        .padding(24)
        .frame(minWidth: 140, maxWidth: 360)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .allowsHitTesting(false)
        .task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            onDone()
        }
    }

    /// Only what the user did not ask for by name: files that appeared because
    /// two pages were framed on one scan, and where the untouched copies went.
    private var details: [String] {
        [
            Self.files(result.createdFiles, named: "New files", counted: "new files"),
            Self.files(result.merged.map(\.file), named: "New PDF", counted: "new PDFs"),
            Self.files(result.trashedFiles, named: "Moved to Trash", counted: "files moved to Trash"),
            result.cutPages > 0 ? "\(result.cutPages.counted("page")) cut from PDF files" : nil,
            result.backupFolder != nil ? "Copies in \(OriginalsWriter.backupFolderName)" : nil,
        ].compactMap { $0 }
    }

    /// A couple of files are named; more are counted — an apply over a whole
    /// folder would otherwise list it, and run the badge off the screen.
    private static func files(_ names: [String], named label: String, counted noun: String) -> String? {
        switch names.count {
        case 0: nil
        case 1, 2: "\(label): \(names.joined(separator: ", "))"
        default: "\(names.count) \(noun)"
        }
    }
}
