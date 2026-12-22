import CoreGraphics

/// Turns by a right angle, written once.
///
/// Rotations arrive as any whole number of degrees — minus ninety from a
/// button, four hundred and fifty from a sum — and everything that reads one
/// asks the same two questions: which of the four it is, and whether it swaps
/// the sides.
enum QuarterTurn {
    /// The same turn as one of 0, 90, 180 and 270, clockwise.
    static func normalized(_ degrees: Int) -> Int {
        ((degrees % 360) + 360) % 360
    }

    /// Whether width and height trade places.
    static func swapsSides(_ degrees: Int) -> Bool {
        normalized(degrees) % 180 != 0
    }
}

extension CGSize {
    /// The size of the same thing after a turn by a right angle.
    func turned(by degrees: Int) -> CGSize {
        QuarterTurn.swapsSides(degrees) ? CGSize(width: height, height: width) : self
    }
}
