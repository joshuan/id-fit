import SwiftUI

/// Room for a canvas that can be blown up past the window and scrolled.
///
/// The canvases fit the page to whatever room they are given, so zooming is
/// giving them more room — the crop, the corners and the gestures all scale with
/// it without knowing.
struct ZoomableCanvas<Content: View>: View {
    @Binding var zoom: CGFloat
    @ViewBuilder let content: Content

    @State private var position = ScrollPosition()
    @State private var offset: CGPoint = .zero
    @State private var viewport: CGSize = .zero
    /// Where the pointer was when the wheel or a pinch changed the zoom, so
    /// that spot stays under it; a zoom from the menu keeps the middle still.
    @State private var anchor: CGPoint?

    var body: some View {
        GeometryReader { geometry in
            ScrollView([.horizontal, .vertical]) {
                content
                    .frame(width: geometry.size.width * zoom, height: geometry.size.height * zoom)
            }
            .scrollPosition($position)
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(zoom > 1 ? .automatic : .hidden)
            .onScrollGeometryChange(for: CGPoint.self) {
                $0.contentOffset
            } action: { _, current in
                offset = current
            }
            .onChange(of: geometry.size, initial: true) { _, size in viewport = size }
        }
        .background {
            CanvasZoomMonitor { factor, point in
                anchor = point
                let range = PageEditorView.zoomRange
                zoom = min(max(zoom * factor, range.lowerBound), range.upperBound)
            }
        }
        .onChange(of: zoom) { old, new in keepAnchorStill(from: old, to: new) }
    }

    /// Scrolls so the spot under the pointer — or the middle — is where it
    /// was before the page grew or shrank around it.
    private func keepAnchorStill(from old: CGFloat, to new: CGFloat) {
        let still = anchor ?? CGPoint(x: viewport.width / 2, y: viewport.height / 2)
        anchor = nil
        guard old > 0 else { return }
        let ratio = new / old
        let target = CGPoint(
            x: min(max((offset.x + still.x) * ratio - still.x, 0), viewport.width * (new - 1)),
            y: min(max((offset.y + still.y) * ratio - still.y, 0), viewport.height * (new - 1))
        )
        offset = target
        // After the content has grown: scrolled now, the old size would clamp
        // the offset short of where it has to go.
        Task { position.scrollTo(point: target) }
    }
}
