import SwiftUI

/// The page as it will come out, as large as the canvas it is framed on: the
/// small result in the corner says what is in the picture, this one whether it
/// came out bent.
///
/// It covers the canvas only once there is something to show, so pressing the
/// key never flashes an empty surface.
struct ResultCanvas: View {
    let store: DocumentStore
    let page: Page
    let margins: EdgeInsets

    @State private var image: CGImage?

    /// Everything the result depends on, corners and crop included.
    private struct Request: Equatable {
        let page: Page
        let sourceRevision: Int
    }

    /// The size the canvas already holds in memory, for an answer at once, and
    /// one that stays sharp when a small part of a scan fills the canvas.
    private static let sizes: [CGFloat] = [1600, 4000]

    var body: some View {
        ZStack {
            if let image {
                CanvasSurface()
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
                    .padding(margins)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: Request(page: page, sourceRevision: store.sourceRevision)) { await load() }
    }

    private func load() async {
        guard let folder = store.folderURL else { return }
        for size in Self.sizes {
            // A corner still being dragged asks again at every step; only the
            // quick answer keeps up with that.
            if size != Self.sizes.first {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
            }
            guard let scan = await ThumbnailProvider.shared.thumbnail(for: page.source, in: folder, maxPixel: size),
                !Task.isCancelled
            else { return }
            let rendered = await Task.detached(priority: .userInitiated) { [page] in
                PageRenderer.render(scan, for: page)
            }.value
            guard let rendered, !Task.isCancelled else { return }
            image = rendered
        }
    }
}
