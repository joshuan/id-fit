import SwiftUI

/// The fine turn of a page.
///
/// A strip of its own rather than another button in the bar above: this is
/// a continuous adjustment, wants room to be dragged in, and should stay
/// quiet until somebody looks for it.
struct TiltBar: View {
    let store: DocumentStore
    let page: Page
    let targets: [UUID]

    var body: some View {
        HStack(spacing: 10) {
            Text("Tilt")
                .font(.caption)
                .foregroundStyle(.secondary)

            // The curve spends most of the travel near zero, where scans
            // actually lie, and the quantized angle is 0 across a small band
            // around the middle — which is the detent.
            Slider(
                value: Binding(
                    get: { TiltGeometry.sliderPosition(forAngle: page.tilt) },
                    set: { store.setTilt(TiltGeometry.angle(atSliderPosition: $0), forPageID: page.id) }
                ),
                in: -1...1
            )
            .controlSize(.small)
            .frame(maxWidth: 420)

            TextField(
                "Degrees",
                value: Binding(get: { page.tilt }, set: { store.setTilt($0, forPageID: page.id) }),
                format: .number.precision(.fractionLength(1))
            )
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: 62)
            Text("°")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button("Level by Text", systemImage: "text.alignleft") {
                Task { await store.levelByText(forPageIDs: targets) }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .disabled(!store.canLevel(pageIDs: targets))
            .help(
                targets.count > 1
                    ? "Turn the \(targets.count) selected pages so their lines of text run level (⌘T)"
                    : "Turn the page so its lines of text run level (⌘T)")

            Button("Reset Tilt", systemImage: "arrow.counterclockwise") { store.setTilt(0, forPageID: page.id) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Straighten up (0°)")
                // Kept in the layout so the row does not twitch as the tilt
                // crosses zero.
                .opacity(page.tilt == 0 ? 0 : 1)
                .disabled(page.tilt == 0)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.bar)
    }
}
