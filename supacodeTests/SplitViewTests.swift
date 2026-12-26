import CoreGraphics
import SwiftUI
import Testing

@testable import supacode

@MainActor
struct SplitViewTests {
  private func split(_ direction: SplitDirection, ratio: Double = 0.5) -> SplitView<EmptyView, EmptyView> {
    SplitView(
      direction, ratio: ratio, left: { EmptyView() }, right: { EmptyView() }, onResize: { _ in }, onEqualize: {})
  }

  @Test func thePanesEndWhereTheGapBegins() {
    let size = CGSize(width: 400, height: 200)
    let beside = split(.horizontal)
    let left = beside.leftRect(for: size)
    #expect(left == CGRect(x: 0, y: 0, width: 197, height: 200))
    #expect(beside.rightRect(for: size, leftRect: left) == CGRect(x: 203, y: 0, width: 197, height: 200))
    #expect(beside.splitterPoint(for: size, leftRect: left) == CGPoint(x: 200, y: 100))

    let stacked = split(.vertical)
    let top = stacked.leftRect(for: size)
    #expect(top == CGRect(x: 0, y: 0, width: 400, height: 97))
    #expect(stacked.rightRect(for: size, leftRect: top) == CGRect(x: 0, y: 103, width: 400, height: 97))
    #expect(stacked.splitterPoint(for: size, leftRect: top) == CGPoint(x: 200, y: 100))
  }

  @Test func aSplitWithoutRoomHasNoNegativeSizes() {
    let beside = split(.horizontal, ratio: 0.1)
    let left = beside.leftRect(for: CGSize(width: 4, height: 100))
    #expect(left.width == 0)
    #expect(beside.rightRect(for: CGSize(width: 4, height: 100), leftRect: left).size.width == 0)
  }
}
