import CoreGraphics
import Testing
@testable import ShelfTabsKit

struct WindowLayoutTests {
    let visible = CGRect(x: 100, y: 25, width: 1000, height: 600)
    let current = CGRect(x: 200, y: 100, width: 400, height: 300)

    @Test func halvesCoverTheVisibleAreaWithoutOverlap() throws {
        let left = try #require(WindowLayout.frame(for: .leftHalf, current: current, visible: visible))
        let right = try #require(WindowLayout.frame(for: .rightHalf, current: current, visible: visible))
        #expect(left.maxX == right.minX)
        #expect(left.union(right) == visible)
    }

    @Test func thirdsLeaveNoGapOnAnOddWidth() throws {
        let odd = CGRect(x: 0, y: 0, width: 1001, height: 600)
        let parts = try [LayoutAction.firstThird, .centerThird, .lastThird].map {
            try #require(WindowLayout.frame(for: $0, current: current, visible: odd))
        }
        #expect(parts[0].maxX == parts[1].minX)
        #expect(parts[1].maxX == parts[2].minX)
        #expect(parts[2].maxX == odd.maxX)
    }

    @Test func thirdsStackOnAPortraitScreen() throws {
        let portrait = CGRect(x: 0, y: 0, width: 600, height: 1000)
        let first = try #require(WindowLayout.frame(for: .firstThird, current: current, visible: portrait))
        #expect(first.width == 600)
        #expect(first.height == 333)
    }

    @Test func centerShrinksAWindowLargerThanTheScreen() throws {
        let huge = CGRect(x: 0, y: 0, width: 5000, height: 5000)
        #expect(WindowLayout.frame(for: .center, current: huge, visible: visible) == visible)
    }

    @Test func actionsWithoutAFixedTargetReturnNil() {
        for action in [LayoutAction.restore, .nextDisplay, .previousDisplay] {
            #expect(WindowLayout.frame(for: action, current: current, visible: visible) == nil)
        }
    }

    @Test func emptyRectIsTheOtherSide() throws {
        let placed = try #require(WindowLayout.frame(for: .leftHalf, current: current, visible: visible))
        let empty = WindowLayout.emptyRect(beside: placed, for: .leftHalf, visible: visible)
        #expect(empty == WindowLayout.frame(for: .rightHalf, current: current, visible: visible))
    }

    @Test func emptyRectIsNilForCornersAndSmallRemainders() {
        let corner = CGRect(x: 100, y: 25, width: 500, height: 300)
        #expect(WindowLayout.emptyRect(beside: corner, for: .topLeft, visible: visible) == nil)
        let wide = CGRect(x: 100, y: 25, width: 900, height: 600)
        #expect(WindowLayout.emptyRect(beside: wide, for: .firstTwoThirds, visible: visible) == nil)
    }

    @Test func movingBetweenDisplaysKeepsRelativePlacement() {
        let source = CGRect(x: 0, y: 0, width: 1000, height: 500)
        let destination = CGRect(x: 1000, y: 0, width: 2000, height: 1000)
        let window = CGRect(x: 100, y: 100, width: 500, height: 250)
        #expect(WindowLayout.frame(of: window, from: source, to: destination) == CGRect(x: 1200, y: 200, width: 1000, height: 500))
    }

    @Test func movingFromAnEmptySourceFillsTheDestination() {
        let destination = CGRect(x: 0, y: 0, width: 800, height: 600)
        #expect(WindowLayout.frame(of: current, from: .zero, to: destination) == destination)
    }
}
