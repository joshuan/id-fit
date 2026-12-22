import AppKit
import SwiftUI

/// The whole document along the bottom of the editor: the folder stays in
/// sight while one page is being framed, and moving on is one click away.
struct PageFilmstrip: View {
    let store: DocumentStore
    @Binding var selection: PageSelection

    var body: some View {
        let mergeNumbers = store.state.mergeNumbers
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    ForEach(Array(store.state.pages.enumerated()), id: \.element.id) { index, page in
                        cell(page, number: index + 1, mergeNumber: page.mergeGroup.flatMap { mergeNumbers[$0] })
                            .id(page.id)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .scrollIndicators(.visible)
            .frame(height: 116)
            .background(.bar)
            .onChange(of: selection.cursor, initial: true) { _, id in
                // Following the page keeps the strip usable in a folder far
                // wider than the window — including the very first time it
                // appears, when the edited page may be well off to the right.
                guard let id else { return }
                withAnimation(.snappy(duration: 0.2)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
    }

    private func cell(_ page: Page, number: Int, mergeNumber: Int?) -> some View {
        Button {
            if NSEvent.modifierFlags.contains(.shift) {
                selection.stretch(to: page.id, in: store.state.pages.map(\.id))
            } else {
                selection.select(page.id)
            }
        } label: {
            PageCell(page, in: store, number: number, layout: .filmstrip, mergeNumber: mergeNumber)
                .frame(width: 108)
                .overlay { outline(of: page.id) }
        }
        .buttonStyle(.plain)
        .help("\(page.source.displayName) (Shift-click selects up to it)")
        .contextMenu {
            Button("Duplicate Page") { store.duplicatePages(ids: [page.id]) }
            Button("Rotate Left") { store.rotatePage(id: page.id, by: -90) }
            Button("Rotate Right") { store.rotatePage(id: page.id, by: 90) }
        }
    }

    /// Solid around the page being framed, dashed around the others selected
    /// along with it.
    @ViewBuilder
    private func outline(of id: UUID) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        if id == selection.cursor {
            shape.strokeBorder(Color.accentColor, lineWidth: 2.5)
        } else if selection.contains(id) {
            shape.strokeBorder(Color.accentColor.opacity(0.55), style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
        }
    }
}
