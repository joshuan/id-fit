import SwiftUI

/// One line of guidance for whichever gesture this page is waiting for —
/// until it has been read, which it only needs to be once.
///
/// Nothing here answers to the pointer but the close button: the capsule
/// stands over the middle of the bottom edge of the page, and a crop drawn
/// from there must reach the canvas rather than the advice about drawing it.
struct EditorHintCapsule: View {
    let page: Page
    /// Which pieces of guidance have already been said, kept where every window
    /// reads the same answer.
    @AppStorage(EditorHint.storageKey) private var readHints = ""

    var body: some View {
        if let hint = EditorHint.next(for: page, read: EditorHint.read(from: readHints)) {
            HStack(spacing: 8) {
                Label(hint.text, systemImage: hint.icon)
                    .allowsHitTesting(false)

                Button {
                    markRead(hint)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Hide this hint for good")
            }
            .font(.callout)
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 8)
            .background { Capsule().fill(.regularMaterial).allowsHitTesting(false) }
            .padding(.bottom, 16)
            .transition(.opacity)
            // Long enough to be read, and then gone: guidance that returns on
            // every page is noise by the third one. It goes quiet on its own so
            // that dismissing it is not one more thing to do; *Show Hints
            // Again* is how it comes back.
            .task(id: hint) {
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled else { return }
                markRead(hint)
            }
        }
    }

    private func markRead(_ hint: EditorHint) {
        withAnimation(.easeOut(duration: 0.2)) {
            readHints = EditorHint.marking(hint, readIn: readHints)
        }
    }
}
