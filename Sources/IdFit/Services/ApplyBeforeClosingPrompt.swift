import AppKit

/// Asks, on the way out of a window or the app, whether edits that were never
/// applied should be written into the files first.
///
/// Apply is the default button — Return answers it — because a folder closed
/// with crops still pending is almost always a folder whose crops were meant
/// to end up in the files. Backups are always kept on this road: there is no
/// checkbox to look at in a question answered with one key.
@MainActor
enum ApplyBeforeClosingPrompt {
    enum Answer {
        case apply
        case dontApply
        case cancel
    }

    static func ask(folderName: String, fileCount: Int) -> Answer {
        let alert = NSAlert()
        alert.messageText = "Apply the changes in “\(folderName)” before closing?"
        alert.informativeText = """
            \(fileCount == 1 ? "1 file has" : "\(fileCount) files have") edits that are not in \
            the file yet. Applying rewrites them in place and keeps untouched copies in \
            \(OriginalsWriter.backupFolderName).
            """
        alert.addButton(withTitle: "Apply")
        let dontApply = alert.addButton(withTitle: "Don’t Apply")
        dontApply.keyEquivalent = "d"
        dontApply.keyEquivalentModifierMask = .command
        alert.addButton(withTitle: "Cancel")

        switch alert.runModal() {
        case .alertFirstButtonReturn: return .apply
        case .alertSecondButtonReturn: return .dontApply
        default: return .cancel
        }
    }
}
