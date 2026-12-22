import SwiftUI

/// One page drawn the way it will be exported: rotated, straightened, cropped.
///
/// The same cell serves the grid, the filmstrip under the editor and the
/// editor's preview of the result — only the size and what it carries differ.
struct PageCell: View {
    enum Layout {
        case grid
        case filmstrip
        case result

        var pictureHeight: CGFloat {
            switch self {
            case .grid: 190
            case .filmstrip: 76
            case .result: 150
            }
        }

        var cornerRadius: CGFloat { self == .grid ? 8 : 6 }
        /// The file's name under the picture.
        var showsCaption: Bool { self == .grid }
        /// The number, the format and what the page is marked for.
        var showsMarks: Bool { self != .result }
    }

    let page: Page
    var number = 0
    let folder: URL?
    let isMissing: Bool
    let sourceRevision: Int
    var layout: Layout = .grid
    /// Which combined PDF-to-be this page belongs to, if any.
    var mergeNumber: Int?
    /// How much larger than usual the grid is drawing its pages (⌘+ / ⌘−).
    var scale: CGFloat = 1

    init(
        _ page: Page, in store: DocumentStore, number: Int = 0, layout: Layout = .grid,
        mergeNumber: Int? = nil, scale: CGFloat = 1
    ) {
        self.page = page
        self.number = number
        self.layout = layout
        self.mergeNumber = mergeNumber
        self.scale = scale
        folder = store.folderURL
        isMissing = store.missingSources.contains(page.source)
        sourceRevision = store.sourceRevision
    }

    @State private var thumbnail: CGImage?

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: layout.cornerRadius)
                    .fill(.quaternary.opacity(0.5))
                picture
            }
            .frame(height: layout.pictureHeight * scale)
            // Marked for deletion: still there until the apply, so still shown,
            // but faded and labelled so it reads as on its way out.
            .opacity(page.isDeleted && layout.showsMarks ? 0.35 : 1)
            .overlay {
                if layout.showsMarks { PageMarks(page: page, number: number, mergeNumber: mergeNumber, layout: layout) }
            }

            if layout.showsCaption {
                Text(page.source.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    // Clear of the outline a selected page is given.
                    .padding([.horizontal, .bottom], 6)
            }
        }
        .contentShape(Rectangle())
        .task(id: request) { await loadThumbnail() }
    }

    @ViewBuilder
    private var picture: some View {
        if let thumbnail {
            CroppedImage(
                image: thumbnail,
                // A straightened or tilted page is already exactly its own
                // content; there is nothing left to crop off.
                crop: page.isWarped ? nil : page.crop.map { CropGeometry.rotated($0, by: page.rotation) },
                outputRatio: page.outputRatio
            )
            .clipShape(RoundedRectangle(cornerRadius: layout.cornerRadius))
            .padding(4)
        } else if let composition = page.composition, !composition.isComplete {
            Text("Draw part \(composition.regions.count + 1) of \(composition.partCount)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(8)
        } else if isMissing {
            VStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle")
                    .font(layout == .grid ? .title : .body)
                    .foregroundStyle(.orange)
                if layout.showsCaption {
                    Text("File missing")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            ProgressView()
                .controlSize(.small)
        }
    }

    // MARK: - The picture

    private struct Request: Equatable {
        let page: PageThumbnailKey
        let maxPixel: CGFloat
        let isMissing: Bool
    }

    private var request: Request {
        Request(
            page: PageThumbnailKey(page, sourceRevision: sourceRevision),
            // A page drawn larger is read from a larger thumbnail, so zooming
            // in sharpens it rather than blowing up the small one.
            maxPixel: scale > 1 ? 1024 : 512,
            isMissing: isMissing
        )
    }

    private func loadThumbnail() async {
        guard let folder, !isMissing, !page.isUnfinished else {
            thumbnail = nil
            return
        }
        // Corners and the tilt slider are dragged with this cell on screen, and
        // every step of that drag arrives here as a new request. A page that
        // already has a picture waits for the drag to settle rather than
        // warping itself dozens of times a second; a page showing nothing yet
        // is loaded at once.
        if layout != .result, page.isWarped, thumbnail != nil {
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled else { return }
        }
        let image = await ThumbnailProvider.shared.thumbnail(for: page.source, in: folder, maxPixel: request.maxPixel)
        guard let image, !Task.isCancelled else { return }
        guard page.isWarped else {
            thumbnail = PageRenderer.rotate(image, by: page.rotation)
            return
        }
        let rendered = await Task.detached(priority: .userInitiated) { [page] in
            PageRenderer.render(image, for: page)
        }.value
        guard !Task.isCancelled else { return }
        thumbnail = rendered
    }
}

/// What is written over a page's picture: its number, its format, and whether
/// it is on its way out of the document or into a combined PDF.
private struct PageMarks: View {
    let page: Page
    let number: Int
    let mergeNumber: Int?
    let layout: PageCell.Layout

    private var isLarge: Bool { layout == .grid }
    private var inset: CGFloat { isLarge ? 6 : 4 }

    var body: some View {
        Color.clear
            .overlay {
                if page.isDeleted {
                    Image(systemName: "trash.fill")
                        .font(isLarge ? .title : .body)
                        .foregroundStyle(.white)
                        .padding(isLarge ? 10 : 5)
                        .background(.red.opacity(0.85), in: Circle())
                        .help("Deleted when changes are applied")
                }
            }
            .overlay(alignment: .topLeading) {
                Text("\(number)")
                    .monospacedDigit()
                    .modifier(Badge(isLarge: isLarge))
                    .background(.thinMaterial, in: Capsule())
                    .padding(inset)
            }
            .overlay(alignment: .topTrailing) {
                if let mergeNumber, !page.isDeleted {
                    Label("PDF \(mergeNumber)", systemImage: "doc.on.doc.fill")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(.white)
                        .modifier(Badge(isLarge: isLarge))
                        .background(Color.combinedPDF(mergeNumber), in: Capsule())
                        .padding(inset)
                        .help("Combined into one PDF when changes are applied")
                }
            }
            // Small in a corner, so which pages are held to A4 and which are
            // free reads at a glance.
            .overlay(alignment: .bottomLeading) {
                if page.composition == nil, let format = page.aspectRatio {
                    Text(format.badge)
                        .font(isLarge ? .caption2.weight(.semibold) : .system(size: 9, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, isLarge ? 5 : 3)
                        .padding(.vertical, isLarge ? 2 : 1)
                        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                        .padding(inset)
                        .help(
                            "Cropped to \(AspectRatioPreset.matching(format)?.title ?? "a custom format (\(format.badge))")"
                        )
                }
            }
    }

    private struct Badge: ViewModifier {
        let isLarge: Bool

        func body(content: Content) -> some View {
            content
                .font(isLarge ? .caption.bold() : .caption2.bold())
                .padding(.horizontal, isLarge ? 7 : 5)
                .padding(.vertical, isLarge ? 3 : 2)
        }
    }
}

extension Color {
    /// One colour per combination, so two PDFs-to-be side by side are told
    /// apart at a glance.
    static func combinedPDF(_ number: Int) -> Color {
        let colors: [Color] = [.blue, .purple, .teal, .indigo, .pink]
        return colors[max(number - 1, 0) % colors.count]
    }
}

/// Renders only the cropped region of an image, at the proportions it will
/// export with.
private struct CroppedImage: View {
    let image: CGImage
    let crop: CropRect?
    let outputRatio: Double?

    var body: some View {
        if let crop, crop.width > 0, crop.height > 0 {
            GeometryReader { geometry in
                let fullWidth = geometry.size.width / crop.width
                let fullHeight = geometry.size.height / crop.height
                Image(decorative: image, scale: 1)
                    .resizable()
                    .frame(width: fullWidth, height: fullHeight)
                    .offset(x: -crop.x * fullWidth, y: -crop.y * fullHeight)
            }
            // White paper where the crop reaches past the scan.
            .background(crop.extendsBeyondScan ? Color.white : Color.clear)
            // Without a format the crop's own proportions are the page's,
            // measured on the picture the crop was drawn over.
            .aspectRatio(outputRatio ?? shownRatio(crop), contentMode: .fit)
            .clipped()
        } else {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
        }
    }

    private func shownRatio(_ crop: CropRect) -> Double {
        CropGeometry.exportedRatio(crop, sourceSize: CGSize(width: image.width, height: image.height))
    }
}
