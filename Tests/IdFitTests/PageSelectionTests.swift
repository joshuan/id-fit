import Foundation
import Testing

@testable import IdFit

/// Picking pages the way Finder does it, shared by the grid and the editor.
@Suite struct PageSelectionTests {
    private let order = (0..<6).map { _ in UUID() }

    @Test func aClickPicksOnePageAndStandsOnIt() {
        var selection = PageSelection()
        selection.select(order)
        selection.select(order[2])
        #expect(selection.ids == [order[2]])
        #expect(selection.anchor == order[2])
        #expect(selection.cursor == order[2])
    }

    @Test func shiftStretchesFromTheAnchorBothWays() {
        var selection = PageSelection()
        selection.select(order[3])
        selection.stretch(to: order[5], in: order)
        #expect(selection.ids == Set(order[3...5]))
        // Back over the anchor: the run turns round it rather than growing.
        selection.stretch(to: order[1], in: order)
        #expect(selection.ids == Set(order[1...3]))
        #expect(selection.anchor == order[3])
        #expect(selection.cursor == order[1])
    }

    @Test func shiftClickAddsToWhatIsPicked() {
        var selection = PageSelection()
        selection.select(order[0])
        selection.toggle(order[3])
        selection.add(upTo: order[4], in: order)
        #expect(selection.ids == [order[0], order[3], order[4]])
    }

    @Test func commandClickTakesAPageOutAgain() {
        var selection = PageSelection()
        selection.select(order[0])
        selection.toggle(order[1])
        selection.toggle(order[0])
        #expect(selection.ids == [order[1]])
    }

    @Test func showingAPageKeepsTheSelectionItIsPartOf() {
        var selection = PageSelection()
        selection.select(Array(order[1...3]))
        selection.show(order[2])
        #expect(selection.ids == Set(order[1...3]))
        #expect(selection.cursor == order[2])

        // A page outside it becomes the selection: a shortcut must never act
        // on pages nobody can see picked.
        selection.show(order[5])
        #expect(selection.ids == [order[5]])
    }

    @Test func anActionGoesToTheSelectionOnlyFromInsideIt() {
        var selection = PageSelection()
        selection.select([order[4], order[1]])
        #expect(selection.targets(for: order[4], in: order) == [order[1], order[4]])
        #expect(selection.targets(for: order[0], in: order) == [order[0]])
    }

    @Test func pagesThatLeftTheDocumentAreLetGo() {
        var selection = PageSelection()
        selection.select(Array(order[0...2]))
        selection.keep(only: Array(order[1...]))
        #expect(selection.ids == Set(order[1...2]))
        #expect(selection.anchor == nil)
        #expect(selection.cursor == nil)
        // With nowhere to stretch from, Shift picks the page itself.
        selection.stretch(to: order[4], in: order)
        #expect(selection.ids == [order[4]])
    }

    @Test func selectingNoPagesChangesNothing() {
        var selection = PageSelection()
        selection.select(order[0])
        selection.select([])
        #expect(selection.ids == [order[0]])
    }
}
