import AppKit
import SwiftUI

/// The menu bar. Every item acts on the window in front, which is why each asks
/// a focused value rather than anything the app itself holds.
struct DocumentCommands: Commands {
    @FocusedValue(\.documentStore) private var store
    @FocusedValue(\.pageActions) private var pages

    var body: some Commands {
        // A menu of its own rather than items in a toolbar menu: a key
        // equivalent belongs in the menu bar, where macOS looks for it and
        // where somebody can find out that it exists.
        CommandMenu("Page") {
            ForEach(1...4, id: \.self) { count in
                Toggle(
                    count.counted("Part"),
                    isOn: Binding(
                        get: { pages?.partCount == count },
                        set: { _ in pages?.setPartCount(count) }
                    )
                )
                .keyboardShortcut(KeyEquivalent(Character(String(count))), modifiers: [])
                .disabled(pages?.partCount == nil)
            }
            Button("Cycle Part Order") { pages?.cyclePartOrder() }
                .keyboardShortcut("c", modifiers: [])
                .disabled(pages?.canCycleParts != true)
            Divider()
            // ⌘A itself belongs to Edit > Select All, below; this names what
            // it does here.
            Button(pages?.selectAllTitle ?? "Select All Pages") { pages?.selectAll() }
                .disabled(pages?.canSelectAll != true)
            Button(pages?.duplicateTitle ?? "Duplicate Page") { pages?.duplicate() }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(pages?.hasTargets != true)
            // ⌘P, P for PDF. The app prints nothing, so the key is free.
            Button(pages?.mergeTitle ?? "Combine into PDF") { pages?.merge() }
                .keyboardShortcut("p", modifiers: .command)
                .disabled(pages?.hasTargets != true)
            Divider()
            // ⌘T, T for text: an L beside ⌘L that turns the page a quarter
            // was one modifier away from the wrong action.
            Button("Level by Text") { pages?.level() }
                .keyboardShortcut("t", modifiers: .command)
                .disabled(pages?.canLevel != true)
            Button("Rotate Left") { pages?.rotate(-90) }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(pages?.hasTargets != true)
            Button("Rotate Right") { pages?.rotate(90) }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(pages?.hasTargets != true)
            Divider()
            Button(pages?.deleteTitle ?? "Delete Page", role: .destructive) {
                pages?.toggleDeletion()
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(pages?.hasTargets != true)
        }
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") {
                Task { await UpdateController.shared.checkNow() }
            }
            Button("Install Command Line Tool…") { CommandLineInstaller.run() }
        }
        // Left alone: SwiftUI's own "New Window" belongs here, and so does the
        // window's Close.
        CommandGroup(after: .newItem) {
            Button("Open Folder…") { store?.isPickingFolder = true }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(store?.isBusy != false)
            // SwiftUI leaves the File menu without a Close of its own, and a
            // window that cannot be closed from the menu is not a window.
            // Routed through the window's close guard, which asks about
            // pending edits; down the responder chain only when there is no
            // window to name, `keyWindow` being nil while the app is inactive.
            Button("Close") {
                if let window = NSApp.keyWindow ?? NSApp.mainWindow {
                    CloseInterceptor.requestClose(window)
                } else {
                    NSApp.sendAction(#selector(NSWindow.performClose(_:)), to: nil, from: nil)
                }
            }
            .keyboardShortcut("w", modifiers: .command)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save") { store?.saveDocument() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(store?.canSave != true)
        }
        // Printing is not something the app does, and ⌘P is combining.
        CommandGroup(replacing: .printItem) {}
        // The system's Select All goes to whatever holds focus, and once the
        // grid could hold focus it took ⌘A and did nothing with it. Text being
        // edited still gets it; everywhere else it means the pages.
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil) }
                .keyboardShortcut("x", modifiers: .command)
            Button("Copy") { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) }
                .keyboardShortcut("c", modifiers: .command)
            Button("Paste") { NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) }
                .keyboardShortcut("v", modifiers: .command)
            Button("Select All") {
                if NSApp.keyWindow?.firstResponder is NSText {
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                } else {
                    pages?.selectAll()
                }
            }
            .keyboardShortcut("a", modifiers: .command)
        }
        CommandGroup(before: .toolbar) {
            Button("Zoom In") { pages?.zoom(1) }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(pages?.canZoomIn != true)
            Button("Zoom Out") { pages?.zoom(-1) }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(pages?.canZoomOut != true)
            Button("Actual Size") { pages?.zoom(nil) }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(pages == nil)
            Divider()
        }
        CommandGroup(replacing: .importExport) {
            Button("Export…") { store?.isPresentingExport = true }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(store?.canExport != true)
        }
    }
}
