import AppKit

/// Backs the "Open Folder in ID Fit" entry in the Services menu, which Finder
/// shows when a folder is right-clicked.
@MainActor
final class ServiceProvider: NSObject {
    var onOpen: ((URL) -> Void)?

    @objc func openFolder(
        _ pasteboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>?
    ) {
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL],
            let url = urls.first
        else {
            error?.pointee = "No folder was passed to ID Fit." as NSString
            return
        }
        onOpen?(url)
    }
}
