import SwiftUI

/// The parts a page is put together from, drawn and dragged on their scan. All
/// of them stay in sight, numbered in the order they come out.
struct PartsCanvas: View {
    let image: CGImage
    let displayedSize: CGSize
    let regions: [DocumentQuad]
    let partCount: Int
    let isChoosingOrder: Bool
    let onSelect: (Int?) -> Void
    let onAdd: (DocumentQuad) -> Void
    let onChange: (Int, DocumentQuad) -> Void

    @State private var drawn: CropRect?
    @State private var gestureStart: DocumentQuad?
    @State private var focusedHandle: Handle?

    private struct Handle: Equatable {
        let part: Int
        let corner: DocumentQuad.Corner
    }

    private static let colors: [Color] = [.cyan, .orange, .green, .pink]

    var body: some View {
        GeometryReader { geometry in
            let canvas = CanvasGeometry(scanSize: displayedSize, in: geometry.size)

            ZStack(alignment: .topLeading) {
                ScanPicture(image: image, frame: canvas.frame)

                if !regions.isEmpty {
                    dimming(on: canvas, size: geometry.size)
                }
                if regions.count < partCount {
                    TouchArea(frame: canvas.frame, pointer: .rectSelection)
                        .gesture(drawGesture(on: canvas))
                }
                if let drawn {
                    QuadShape(points: canvas.points(DocumentQuad(drawn)))
                        .contrastStroke(dash: [6, 4])
                        .allowsHitTesting(false)
                }
                ForEach(regions.indices, id: \.self) { index in
                    part(index, on: canvas)
                }
                if let handle = focusedHandle, regions.indices.contains(handle.part) {
                    CornerLoupe(image: image, corner: handle.corner, quad: regions[handle.part], canvas: canvas)
                }
                if isChoosingOrder {
                    TouchArea(frame: canvas.frame)
                        .gesture(orderGesture(on: canvas))
                }
            }
        }
    }

    /// Darkens what belongs to no part. A mask rather than one even-odd path:
    /// parts may overlap, and where two did that rule would darken them again.
    private func dimming(on canvas: CanvasGeometry, size: CGSize) -> some View {
        Rectangle()
            .fill(.black.opacity(0.5))
            .frame(width: size.width, height: size.height)
            .mask {
                ZStack(alignment: .topLeading) {
                    Path { $0.addRect(canvas.frame) }.fill(.white)
                    ForEach(regions.indices, id: \.self) { index in
                        QuadShape(points: canvas.points(regions[index]))
                            .fill(.black)
                            .blendMode(.destinationOut)
                    }
                }
                .compositingGroup()
            }
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private func part(_ index: Int, on canvas: CanvasGeometry) -> some View {
        let region = regions[index]
        let color = Self.colors[index % Self.colors.count]
        let box = canvas.rect(region.boundingCrop)

        QuadShape(points: canvas.points(region))
            .contrastStroke(lineWidth: 2, color: color)
            .allowsHitTesting(false)
        Text("\(index + 1)")
            .font(.caption.bold())
            .foregroundStyle(.black)
            .padding(5)
            .background(color, in: Circle())
            .position(x: box.midX, y: box.midY)
            .allowsHitTesting(false)

        ForEach(DocumentQuad.Corner.allCases, id: \.self) { corner in
            CornerHandle(point: canvas.point(region[corner]), color: color)
                .onHover { hovering in
                    guard gestureStart == nil else { return }
                    focusedHandle = hovering ? Handle(part: index, corner: corner) : nil
                }
                .gesture(cornerGesture(part: index, corner: corner, on: canvas))
        }
    }

    // MARK: - Gestures

    private func drawGesture(on canvas: CanvasGeometry) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { drawn = canvas.drawn(from: $0.startLocation, to: $0.location) }
            .onEnded { value in
                drawn = nil
                let region = canvas.drawn(from: value.startLocation, to: value.location)
                // A stray click is not a part.
                guard region.width > 0.02, region.height > 0.02 else { return }
                onAdd(DocumentQuad(region))
            }
    }

    private func cornerGesture(
        part: Int, corner: DocumentQuad.Corner, on canvas: CanvasGeometry
    ) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard regions.indices.contains(part) else { return }
                let start = gestureStart ?? regions[part]
                gestureStart = start
                focusedHandle = Handle(part: part, corner: corner)
                onChange(part, canvas.dragging(corner, of: start, by: value.translation))
            }
            .onEnded { _ in
                gestureStart = nil
                focusedHandle = nil
            }
    }

    private func orderGesture(on canvas: CanvasGeometry) -> some Gesture {
        SpatialTapGesture().onEnded { value in
            let point = canvas.fraction(at: value.location)
            onSelect(regions.firstIndex { $0.contains(point) })
        }
    }
}
