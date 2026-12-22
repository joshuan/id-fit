import SwiftUI

/// What the page on screen is part of: a selection, a deletion to come, a PDF
/// to come.
struct EditorStatus: View {
    let store: DocumentStore
    let page: Page
    let targets: [UUID]

    var body: some View {
        VStack(spacing: 8) {
            if targets.count > 1 { selectionCapsule }
            if page.isDeleted {
                mark("Deleted when changes are applied — ⌘⌫ restores it", icon: "trash", color: .red)
            } else if let group = page.mergeGroup, let number = store.state.mergeNumbers[group] {
                mark(
                    "Combined into PDF \(number) when changes are applied — ⌘P takes it out",
                    icon: "doc.on.doc", color: .combinedPDF(number))
            }
        }
        .padding(.top, 12)
        .allowsHitTesting(false)
    }

    /// Several pages picked: the one shown is the one being framed, and this
    /// says which of it is everyone's — and how to get back to one page.
    private var selectionCapsule: some View {
        VStack(spacing: 2) {
            Label(
                "Page \((targets.firstIndex(of: page.id) ?? 0) + 1) of \(targets.count) selected",
                systemImage: "square.stack"
            )
            .font(.callout.weight(.medium))
            Text("⌘L ⌘R ⌘T ⌘D ⌘P ⌘⌫ act on all of them · framing is this page only · ← or → selects one")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1))
    }

    private func mark(_ text: String, icon: String, color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(color.opacity(0.88), in: Capsule())
            .foregroundStyle(.white)
    }
}
