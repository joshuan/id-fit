import SwiftUI

/// The controls of a page put together from parts, over its canvas.
struct CompositionBar: View {
    let store: DocumentStore
    let pageID: UUID
    let composition: PartComposition
    let ordering: PartOrdering

    var body: some View {
        HStack(spacing: 12) {
            Text(composition.partCount.counted("Part"))
                .font(.callout.weight(.medium))
            Picker(
                "Arrangement",
                selection: Binding(
                    get: { composition.layout },
                    set: { store.setPartLayout($0, forPageID: pageID) }
                )
            ) {
                ForEach(PartComposition.Layout.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 190)

            Text(instruction)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
            Button("Cycle Part Order", systemImage: "arrow.triangle.2.circlepath") {
                store.cyclePartOrder(forPageID: pageID)
            }
            .labelStyle(.iconOnly)
            .disabled(composition.regions.count < 2)
            .help("Cycle part order (C). Hold C and click parts to choose their order.")
            Button("Redraw Parts") { store.redrawParts(forPageID: pageID) }
                .help("Clear the parts and draw them again")
            Button("Save JPG…", systemImage: "square.and.arrow.down") {
                Task { await store.runCombinedJPGExport(forPageID: pageID) }
            }
            .disabled(!composition.isComplete)
            .help("Save the combined parts as one JPG")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var instruction: String {
        if ordering.isHeld {
            return ordering.nextSlot < composition.regions.count
                ? "Click part \(ordering.nextSlot + 1). Remaining numbers update automatically."
                : "Order set. Release C to finish."
        }
        if !composition.isComplete {
            return "Draw part \(composition.regions.count + 1) of \(composition.partCount)."
        }
        return "C: cycle order. Hold C and click parts to set their order."
    }
}
