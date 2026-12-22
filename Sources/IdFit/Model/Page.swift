import Foundation

/// One page of the document: which scan it stands on, how it is framed, and
/// what it is marked for.
struct Page: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var source: SourceRef
    /// Clockwise degrees: 0, 90, 180 or 270.
    var rotation: Int
    var crop: CropRect?
    /// Whether edge detection has already been requested or dismissed for this page.
    var autoDetected: Bool
    /// Set by Esc (and by an apply, which leaves nothing to frame): the page
    /// was put back to its scan as it is, so an apply keeps that scan rather
    /// than handing it to a framed page beside it. Framing it again clears it.
    var isReset: Bool
    /// The shape this page is cropped to — A4, a passport page, a custom one —
    /// or nil for a page framed freely at whatever shape suits it. Chosen per
    /// page, for the pages selected when it is picked.
    var aspectRatio: AspectRatio?
    /// The parts this page is put together from, chosen by hand or by explicit
    /// detection. Nil for the ordinary page with one framing.
    var composition: PartComposition?
    /// Lays the page's format on its side.
    ///
    /// A passport photographed partly upright and partly sideways cannot be
    /// framed by one fixed orientation, but every page can still share one
    /// *shape* — only which way round it lies differs.
    var transposedRatio: Bool
    /// Set when this page is straightened: the document's four corners in the
    /// photograph, mapped back onto a true rectangle on export. Nil means the
    /// page is taken as-is and only the upright `crop` applies.
    var quad: DocumentQuad?
    /// Fine rotation in clockwise degrees, for a scan that is off true by a
    /// degree or two.
    ///
    /// Mutually exclusive with `quad`, which already carries any tilt in its
    /// corners: while a page is straightened this stays 0.
    var tilt: Double
    /// Marked for deletion, which happens on the next apply rather than at
    /// once: a page often shares its scan with a duplicate, or its PDF with
    /// other pages, and only the apply can say what deleting it means for the
    /// file — the file to the Trash, the page cut out of its PDF, or nothing
    /// but the page leaving the document. Until then it is shown crossed out,
    /// left out of exports, and can be taken back.
    var isDeleted: Bool
    /// Pages sharing this value are combined into one new PDF on the next
    /// apply, in document order, and then leave the way deleted pages do —
    /// their scans to the Trash, their PDF pages cut out — so the PDF is what
    /// is left of them. Nil for a page that stays as it is.
    var mergeGroup: UUID?

    init(
        id: UUID = UUID(),
        source: SourceRef,
        rotation: Int = 0,
        crop: CropRect? = nil,
        autoDetected: Bool = false,
        transposedRatio: Bool = false,
        quad: DocumentQuad? = nil,
        tilt: Double = 0,
        isReset: Bool = false,
        aspectRatio: AspectRatio? = nil,
        composition: PartComposition? = nil,
        isDeleted: Bool = false,
        mergeGroup: UUID? = nil
    ) {
        self.id = id
        self.source = source
        self.rotation = QuarterTurn.normalized(rotation)
        self.crop = crop
        self.autoDetected = autoDetected
        self.transposedRatio = transposedRatio
        self.quad = quad
        self.tilt = tilt
        self.isReset = isReset
        self.aspectRatio = aspectRatio
        self.composition = composition
        self.isDeleted = isDeleted
        self.mergeGroup = mergeGroup
    }

    // Spelled out because writing both halves of Codable by hand stops the
    // compiler from working them out.
    private enum CodingKeys: String, CodingKey {
        case id, source, rotation, crop, autoDetected, transposedRatio, quad, tilt, composition
        case isReset = "ignoresSharedRatio"
        case aspectRatio = "format"
        case isDeleted = "deleted"
        case mergeGroup = "merge"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.source = try container.decode(SourceRef.self, forKey: .source)
        self.rotation = QuarterTurn.normalized(try container.decodeIfPresent(Int.self, forKey: .rotation) ?? 0)
        self.crop = try container.decodeIfPresent(CropRect.self, forKey: .crop)
        self.autoDetected = try container.decodeIfPresent(Bool.self, forKey: .autoDetected) ?? false
        self.transposedRatio = try container.decodeIfPresent(Bool.self, forKey: .transposedRatio) ?? false
        self.quad = try container.decodeIfPresent(DocumentQuad.self, forKey: .quad)
        self.tilt = try container.decodeIfPresent(Double.self, forKey: .tilt) ?? 0
        self.isReset = try container.decodeIfPresent(Bool.self, forKey: .isReset) ?? false
        self.aspectRatio = try container.decodeIfPresent(AspectRatio.self, forKey: .aspectRatio)
        self.composition = try container.decodeIfPresent(PartComposition.self, forKey: .composition)
        self.isDeleted = try container.decodeIfPresent(Bool.self, forKey: .isDeleted) ?? false
        self.mergeGroup = try container.decodeIfPresent(UUID.self, forKey: .mergeGroup)
    }

    /// Written by hand only so that an untilted page — which is nearly every
    /// page — does not gain a field saying so. The document is read by people.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(source, forKey: .source)
        try container.encode(rotation, forKey: .rotation)
        try container.encodeIfPresent(crop, forKey: .crop)
        try container.encode(autoDetected, forKey: .autoDetected)
        try container.encode(transposedRatio, forKey: .transposedRatio)
        try container.encodeIfPresent(quad, forKey: .quad)
        if tilt != 0 { try container.encode(tilt, forKey: .tilt) }
        if isReset { try container.encode(true, forKey: .isReset) }
        try container.encodeIfPresent(aspectRatio, forKey: .aspectRatio)
        try container.encodeIfPresent(composition, forKey: .composition)
        if isDeleted { try container.encode(true, forKey: .isDeleted) }
        try container.encodeIfPresent(mergeGroup, forKey: .mergeGroup)
    }
}

extension Page {
    /// The proportions this page must export at: its format, laid on its side
    /// when the page calls for it. Nil for a page free to be any shape.
    var outputRatio: Double? {
        guard composition == nil, let ratio = aspectRatio?.ratio, ratio > 0 else { return nil }
        return transposedRatio ? 1 / ratio : ratio
    }
}

extension Page {
    /// Whether the page asks anything of its file at all.
    var isEdited: Bool {
        if let composition { return composition.isComplete }
        return crop != nil || rotation != 0 || quad != nil || tilt != 0
    }

    /// Whether the page comes out by resampling — parts, corners, or a fine
    /// turn — rather than as a plain cut out of its scan.
    var isWarped: Bool { composition != nil || quad != nil || tilt != 0 }

    /// Still waiting for parts to be drawn, so there is nothing to show or
    /// write yet.
    var isUnfinished: Bool { composition?.isComplete == false }
}
