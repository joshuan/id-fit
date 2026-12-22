import SwiftUI

/// The layers every canvas is built from.
///
/// Each is placed with `.offset`, which moves what is drawn but leaves the
/// layout frame at the canvas's origin. `.contentShape` and `.pointerStyle`
/// describe a region in the frame they are attached to, so they have to come
/// *before* the offset carries that region into place — after it, the region
/// stays behind at the origin and the layer answers to the pointer somewhere it
/// is not. A gesture, attached after the offset, then reports its locations in
/// the canvas's own coordinates.

/// The scan itself.
struct ScanPicture: View {
    let image: CGImage
    let frame: CGRect
    /// Clockwise degrees the picture is turned by, and the point it turns about.
    var tilt: Double = 0
    var anchor: UnitPoint = .center
    var castsShadow = true

    var body: some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .frame(width: frame.width, height: frame.height)
            .rotationEffect(.degrees(tilt), anchor: anchor)
            .shadow(color: .black.opacity(castsShadow ? 0.5 : 0), radius: 16, y: 6)
            .offset(x: frame.minX, y: frame.minY)
    }
}

/// An invisible area that answers to the pointer.
///
/// Filled, if with next to nothing: a stroked or clear shape only answers along
/// its outline or not at all, which made a crop feel undraggable.
struct TouchArea: View {
    let frame: CGRect
    var pointer: PointerStyle?

    var body: some View {
        Color.white.opacity(0.001)
            .frame(width: frame.width, height: frame.height)
            .contentShape(Rectangle())
            .pointerStyle(pointer)
            .offset(x: frame.minX, y: frame.minY)
    }
}

/// The dot a corner is dragged by, inside a generous invisible target that
/// makes it easy to grab.
struct CornerHandle: View {
    static let reach: CGFloat = 32

    let point: CGPoint
    var color: Color = .white
    var pointer: PointerStyle = .grabIdle
    /// How far across the target is — less on a crop too small to hold four.
    var reach: CGFloat = Self.reach

    var body: some View {
        Circle()
            .fill(color)
            .overlay(Circle().strokeBorder(.black.opacity(0.4), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            .frame(width: 14, height: 14)
            .frame(width: reach, height: reach)
            .contentShape(Rectangle())
            .pointerStyle(pointer)
            .offset(x: point.x - reach / 2, y: point.y - reach / 2)
    }
}
