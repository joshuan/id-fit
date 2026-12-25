import SwiftUI

/// The page itself on a dark surface, with everything that stands over it: the
/// result it will come out as, what it is marked for, a line of advice.
struct EditorCanvas: View {
    let store: DocumentStore
    let page: Page
    let targets: [UUID]
    @Binding var zoom: CGFloat
    @Binding var ordering: PartOrdering
    /// Shows the page as it will come out in place of the canvas it is framed on.
    let showsResult: Bool

    @State private var preview: Preview?

    /// A picture together with what it is a picture of, so that one that
    /// arrives late can never be shown under another page.
    private struct Preview {
        let key: PagePreviewKey
        let image: CGImage
    }

    private var previewKey: PagePreviewKey { PagePreviewKey(page, sourceRevision: store.sourceRevision) }
    private var image: CGImage? { preview.flatMap { $0.key == previewKey ? $0.image : nil } }

    var body: some View {
        ZStack {
            CanvasSurface()
            ZoomableCanvas(zoom: $zoom) {
                // The margins grow with the page, so zooming is a pure scale
                // and the spot under the pointer stays put.
                content
                    .padding(margins)
                    // Over the canvas rather than instead of it: a drag under
                    // way would lose its end with the canvas, and its result
                    // is worth watching.
                    .overlay {
                        if showsResult {
                            ResultCanvas(store: store, page: page, margins: margins)
                                .id(page.id)
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if image != nil, !showsResult { EditorHintCapsule(page: page) }
        }
        .overlay(alignment: .topTrailing) { result }
        .overlay(alignment: .top) { EditorStatus(store: store, page: page, targets: targets) }
        .clipped()
        // The canvas is a dark surface whatever the system appearance, so
        // anything standing on it — the hint, a spinner, a missing-file
        // notice — has to be drawn for a dark background.
        .environment(\.colorScheme, .dark)
        .task(id: previewKey) { await loadPreview() }
    }

    private var margins: EdgeInsets {
        EdgeInsets(top: 24 * zoom, leading: 24 * zoom, bottom: 24 * zoom, trailing: 200 * zoom)
    }

    private var result: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Result")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            PageCell(page, in: store, layout: .result)
        }
        .padding(10)
        .frame(width: 170)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .padding(12)
        .allowsHitTesting(false)
    }

    // MARK: - The page

    /// The canvases work in the page's *rotated* space — what the export will
    /// look like — and everything they hand back is turned into the scan's own
    /// on the way out.
    @ViewBuilder
    private var content: some View {
        if let size = store.sourceSizes[page.source]?.turned(by: page.rotation), let image {
            if let composition = page.composition {
                PartsCanvas(
                    image: image,
                    displayedSize: size,
                    regions: composition.regions.map(shown),
                    partCount: composition.partCount,
                    isChoosingOrder: ordering.isHeld,
                    onSelect: { part in
                        if let slot = ordering.select(part: part, count: composition.regions.count), let part {
                            store.movePart(at: part, to: slot, forPageID: page.id)
                        }
                    },
                    onAdd: { store.addPart(stored($0), forPageID: page.id) },
                    onChange: { store.setPart(stored($1), at: $0, forPageID: page.id) }
                )
                .id(page.id)
            } else if let quad = page.quad {
                QuadCanvas(image: image, displayedSize: size, quad: shown(quad)) {
                    store.setQuad(stored($0), forPageID: page.id)
                }
                .id(page.id)
            } else {
                CropCanvas(
                    image: image,
                    displayedSize: size,
                    crop: page.crop.map { CropGeometry.rotated($0, by: page.rotation) },
                    // A quarter turn does not change which way a fine turn
                    // goes, so the same angle serves both spaces.
                    tilt: page.tilt,
                    outputRatio: page.outputRatio,
                    onChange: { store.setCrop(CropGeometry.rotated($0, by: -page.rotation), forPageID: page.id) },
                    // Drawn as the page is seen; the page turns it by itself.
                    onDraw: { store.drawCrop($0, onPageID: page.id) },
                    onDistort: { store.setQuad(stored($0), forPageID: page.id) }
                )
                .id(page.id)
            }
        } else if store.missingSources.contains(page.source) {
            ContentUnavailableView(
                "File is missing",
                systemImage: "exclamationmark.triangle",
                description: Text("\(page.source.file) is not in the folder right now. Its crop is kept.")
            )
        } else {
            ProgressView()
        }
    }

    private func shown(_ quad: DocumentQuad) -> DocumentQuad {
        DocumentQuadGeometry.rotated(quad, by: page.rotation)
    }

    private func stored(_ quad: DocumentQuad) -> DocumentQuad {
        DocumentQuadGeometry.rotated(quad, by: -page.rotation)
    }

    private func loadPreview() async {
        let key = previewKey
        let rotation = page.rotation
        guard let folder = store.folderURL,
            let image = await ThumbnailProvider.shared.thumbnail(for: page.source, in: folder, maxPixel: 1600),
            !Task.isCancelled
        else { return }
        // Rotated once here rather than on every redraw.
        preview = Preview(key: key, image: PageRenderer.rotate(image, by: rotation))
    }
}

/// The dark surface pages lie on.
struct CanvasSurface: View {
    var body: some View {
        LinearGradient(
            colors: [Color(white: 0.18), Color(white: 0.10)],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}
