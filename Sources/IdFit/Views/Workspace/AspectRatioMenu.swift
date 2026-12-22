import SwiftUI

/// The picker for the format of the pages at hand — the ones selected in the
/// grid, or in the editor the page shown (or the selection it is part of).
/// It changes those pages and no others: a folder often holds an A4 letter
/// beside a passport, and one format for all of it fits neither.
struct AspectRatioMenu: View {
    let store: DocumentStore
    /// The pages the choice goes to.
    let targets: [UUID]
    @Binding var isEditingCustom: Bool

    var body: some View {
        Menu {
            ForEach(AspectRatioPreset.allCases) { preset in
                Button {
                    store.setAspectRatio(preset.aspectRatio, forPageIDs: targets)
                } label: {
                    if currentPreset == preset {
                        Label(preset.title, systemImage: "checkmark")
                    } else {
                        Text(preset.title)
                    }
                }
            }
            Divider()
            Button("Custom…") { isEditingCustom = true }
        } label: {
            Label(label, systemImage: "aspectratio")
        }
        .disabled(targets.isEmpty)
        .help(
            targets.isEmpty
                ? "Select pages to give them a format"
                : targets.count == 1 ? "Format of this page" : "Format of the \(targets.count) selected pages")
    }

    /// The formats among the targets, nil standing for free.
    private var formats: [AspectRatio?] {
        var seen: [AspectRatio?] = []
        for page in store.state.pages where targets.contains(page.id) && page.composition == nil {
            if !seen.contains(page.aspectRatio) { seen.append(page.aspectRatio) }
        }
        return seen
    }

    private var currentPreset: AspectRatioPreset? {
        guard formats.count == 1, let format = formats.first else { return nil }
        return AspectRatioPreset.matching(format)
    }

    private var label: String {
        guard let format = formats.first else { return "Format" }
        guard formats.count == 1 else { return "Mixed Formats" }
        guard let ratio = format, currentPreset == nil else {
            return (currentPreset ?? .free).title
        }
        return "Custom (\(AspectRatio.number(ratio.width)) × \(AspectRatio.number(ratio.height)))"
    }
}

struct CustomRatioSheet: View {
    let current: AspectRatio?
    let onApply: (AspectRatio) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var width: Double
    @State private var height: Double

    init(current: AspectRatio?, onApply: @escaping (AspectRatio) -> Void) {
        self.current = current
        self.onApply = onApply
        _width = State(initialValue: current?.width ?? 210)
        _height = State(initialValue: current?.height ?? 297)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Custom Aspect Ratio")
                .font(.headline)
            HStack {
                TextField("Width", value: $width, format: .number)
                    .frame(width: 90)
                Text("×")
                TextField("Height", value: $height, format: .number)
                    .frame(width: 90)
            }
            .textFieldStyle(.roundedBorder)
            Text("Only the proportion matters, not the units.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Apply") {
                    onApply(AspectRatio(width: width, height: height))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(width <= 0 || height <= 0)
            }
        }
        .padding(20)
        .frame(width: 320)
    }
}
