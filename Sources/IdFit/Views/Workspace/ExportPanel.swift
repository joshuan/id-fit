import AppKit
import UniformTypeIdentifiers

/// The panels that ask where an export should go. Which one appears depends
/// on the format: a PDF is one file, images are a folderful.
@MainActor
enum ExportPanel {
    static func chooseFile(
        title: String, type: UTType, name: String, directory: URL, summary: String? = nil
    ) -> URL? {
        let panel = NSSavePanel()
        panel.title = title
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        panel.directoryURL = directory
        panel.accessoryView = summary.map(summaryView)
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseFolder(directory: URL, summary: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Export Images"
        panel.message = "Choose a folder for the exported images."
        panel.prompt = "Export"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = directory
        panel.accessoryView = summaryView(summary)
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Asks what the save panel asks of a single file, for a folderful. Esc
    /// cancels and Return does nothing: replacing is never an accident.
    static func confirmReplacing(_ names: [String], in folder: URL) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        let listed = names.prefix(5).map { "“\($0)”" }.joined(separator: ", ")
        let more = names.count > 5 ? " and \(names.count - 5) more" : ""
        alert.messageText =
            names.count == 1
            ? "\(listed) already exists. Do you want to replace it?"
            : "\(names.count) files already exist. Do you want to replace them?"
        alert.informativeText =
            names.count == 1
            ? "Replacing it overwrites the file in “\(folder.lastPathComponent)”."
            : "Replacing them overwrites \(listed)\(more) in “\(folder.lastPathComponent)”."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Replace").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    private static func summaryView(_ summary: String) -> NSView {
        let label = NSTextField(wrappingLabelWithString: summary)
        label.font = .preferredFont(forTextStyle: .caption1)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = 360
        label.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            container.widthAnchor.constraint(equalToConstant: 400),
        ])
        return container
    }
}
