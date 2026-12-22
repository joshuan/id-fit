import Foundation

/// The proportions a page is held to, e.g. 210×297 for A4.
struct AspectRatio: Codable, Equatable, Sendable {
    var width: Double
    var height: Double

    var ratio: Double { width / height }
}

/// Formats a page can be cropped to, plus the free mode where it is cropped
/// to none. Values are physical sizes in millimetres; only their proportion
/// matters.
///
/// There is no landscape twin of each entry: a page that lies the other way
/// round holds the same shape sideways instead.
enum AspectRatioPreset: String, CaseIterable, Identifiable {
    case free
    case a4
    case a5
    case passport
    case idCard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .free: "Free (any shape)"
        case .a4: "A4 (210 × 297)"
        case .a5: "A5 (148 × 210)"
        case .passport: "Passport Page (88 × 125)"
        case .idCard: "ID Card (85.6 × 54)"
        }
    }

    var aspectRatio: AspectRatio? {
        switch self {
        case .free: nil
        case .a4: AspectRatio(width: 210, height: 297)
        case .a5: AspectRatio(width: 148, height: 210)
        case .passport: AspectRatio(width: 88, height: 125)
        case .idCard: AspectRatio(width: 85.6, height: 54)
        }
    }

    /// The preset matching a stored ratio, if any — used to show the current
    /// selection when a folder is reopened. A ratio held sideways still
    /// counts, since that is the same shape.
    static func matching(_ ratio: AspectRatio?) -> AspectRatioPreset? {
        guard let ratio else { return .free }
        return allCases.first { preset in
            guard let candidate = preset.aspectRatio else { return false }
            return abs(candidate.ratio - ratio.ratio) < 0.0001
                || abs(1 / candidate.ratio - ratio.ratio) < 0.0001
        }
    }
}

extension AspectRatio {
    /// A few characters for the badge on a page's thumbnail: the preset's own
    /// name, or the proportions of a custom shape.
    var badge: String {
        switch AspectRatioPreset.matching(self) {
        case .a4: "A4"
        case .a5: "A5"
        case .passport: "Passport"
        case .idCard: "ID"
        case .free, nil: "\(Self.number(width))×\(Self.number(height))"
        }
    }

    static func number(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }
}
