import Foundation

/// The whole persisted state of one working folder — the content of its
/// `.idfit` document. Everything the user does (order, crops, ratio) lives
/// here; source files are never modified implicitly.
struct ProjectState: Codable, Equatable, Sendable {
    /// 2 repairs page orientations recorded by an earlier, unreliable guess.
    static let currentVersion = 2

    var version: Int
    var pages: [Page]
    /// Files this app wrote into the working folder — exported PDFs. They are
    /// skipped when scanning, so an export saved next to the scans does not
    /// come back as a stack of new pages.
    var exportedFiles: [String]
    /// Legacy sources kept by earlier versions when compositions became
    /// separate JPGs. Preserve these exclusions when opening old documents.
    var retainedSources: [SourceRef]
    /// Whether newly analysed pages are straightened.
    ///
    /// On by default: a document photographed at an angle is a trapezium on
    /// the sensor, and the box around it holds the slivers of desk beside it.
    /// Offering the corners is the answer that needs no undoing — the crop it
    /// would otherwise propose has to be taken apart by hand before the page
    /// can be squared up at all. Turning it off leaves every page taken as it
    /// lies.
    var straightenByDefault: Bool

    init(
        version: Int = Self.currentVersion,
        pages: [Page] = [],
        exportedFiles: [String] = [],
        straightenByDefault: Bool = true,
        retainedSources: [SourceRef] = []
    ) {
        self.version = version
        self.pages = pages
        self.exportedFiles = exportedFiles
        self.straightenByDefault = straightenByDefault
        self.retainedSources = retainedSources
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try container.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        self.pages = try container.decodeIfPresent([Page].self, forKey: .pages) ?? []
        // Documents from before formats were per page held one for the whole
        // document. Every page it constrained takes it as its own.
        if let shared = try container.decodeIfPresent(AspectRatio.self, forKey: .cropAspectRatio) {
            for index in pages.indices where !pages[index].isReset && pages[index].composition == nil {
                pages[index].aspectRatio = pages[index].aspectRatio ?? shared
            }
        }
        self.exportedFiles = try container.decodeIfPresent([String].self, forKey: .exportedFiles) ?? []
        self.retainedSources = try container.decodeIfPresent([SourceRef].self, forKey: .retainedSources) ?? []
        // A document written before there was a choice to record never said
        // no, so it is read the way a fresh folder is.
        self.straightenByDefault =
            try container.decodeIfPresent(Bool.self, forKey: .straightenByDefault) ?? true
    }

    private enum CodingKeys: String, CodingKey {
        case version, pages, exportedFiles, retainedSources, straightenByDefault
        /// Read only, to hand an old document's format to its pages.
        case cropAspectRatio
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(pages, forKey: .pages)
        try container.encode(exportedFiles, forKey: .exportedFiles)
        try container.encode(retainedSources, forKey: .retainedSources)
        try container.encode(straightenByDefault, forKey: .straightenByDefault)
    }

    /// Merges the state with the sources currently present in the folder:
    /// newly discovered sources are appended as fresh pages in the given
    /// order; existing pages are kept untouched — including pages whose source
    /// is currently absent, so edits survive a partially-synced folder.
    func reconciled(with discovered: [SourceRef]) -> ProjectState {
        let known = Set(pages.map(\.source))
            .union(retainedSources)
        var result = self
        for ref in discovered where !known.contains(ref) {
            result.pages.append(Page(source: ref))
        }
        return result
    }

    /// Sources referenced by pages but absent from the folder right now.
    func missingSources(given discovered: [SourceRef]) -> Set<SourceRef> {
        Set(pages.map(\.source)).subtracting(discovered)
    }
}
