import SwiftUI

/// The straightening editor: four corners dragged onto the document's own
/// edges. Unlike a crop it is free to be a trapezium — that is exactly what a
/// document photographed at an angle looks like.
struct QuadCanvas: View {
    let image: CGImage
    let displayedSize: CGSize
    let quad: DocumentQuad
    let onChange: (DocumentQuad) -> Void

    @State private var gestureStart: DocumentQuad?
    /// The corner the magnifier is following — dragged, or merely pointed at.
    @State private var draggedCorner: DocumentQuad.Corner?
    @State private var hoveredCorner: DocumentQuad.Corner?

    var body: some View {
        GeometryReader { geometry in
            let canvas = CanvasGeometry(scanSize: displayedSize, in: geometry.size)
            let points = canvas.points(quad)

            ZStack(alignment: .topLeading) {
                ScanPicture(image: image, frame: canvas.frame)

                // Everything outside the document is dimmed, so the corners
                // can be judged against the real edges.
                DimmedArea(area: DimmedArea.corners(of: canvas.frame), hole: points)
                    .fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .allowsHitTesting(false)

                QuadShape(points: points)
                    .contrastStroke()
                    .allowsHitTesting(false)

                ForEach(DocumentQuad.Corner.allCases, id: \.self) { corner in
                    CornerHandle(point: canvas.point(quad[corner]))
                        .onHover { hoveredCorner = $0 ? corner : (hoveredCorner == corner ? nil : hoveredCorner) }
                        .gesture(dragGesture(corner, on: canvas))
                }

                if let corner = draggedCorner ?? hoveredCorner {
                    CornerLoupe(image: image, corner: corner, quad: quad, canvas: canvas)
                }
            }
        }
    }

    private func dragGesture(_ corner: DocumentQuad.Corner, on canvas: CanvasGeometry) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let start = gestureStart ?? quad
                gestureStart = start
                draggedCorner = corner
                onChange(canvas.dragging(corner, of: start, by: value.translation))
            }
            .onEnded { _ in
                gestureStart = nil
                draggedCorner = nil
            }
    }
}
