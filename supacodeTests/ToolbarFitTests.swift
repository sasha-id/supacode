import CoreGraphics
import Testing

@testable import supacode

struct ToolbarFitTests {
  /// The widths of the drawing: everything, without question and counts, one menu, without repository.
  @Test func fitOrder() {
    #expect(ToolbarFit(width: 1_060) == .full)
    #expect(ToolbarFit(width: 800) == .medium)
    #expect(ToolbarFit(width: 700) == .short)
    #expect(ToolbarFit(width: 560) == .narrow)
    #expect(ToolbarFit(width: 400) == .narrowest)

    let steps: [ToolbarFit] = [.full, .medium, .short, .narrow, .narrowest]
    #expect(steps.map(\.showsQuestion) == [true, false, false, false, false])
    #expect(steps.map(\.showsLineCounts) == [true, true, false, false, false])
    #expect(steps.map(\.showsButtons) == [true, true, true, false, false])
    #expect(steps.map(\.showsRepository) == [true, true, true, true, false])
  }

  @Test func leadingPartLeavesRoomForTheRest() {
    #expect(ToolbarFit.leadingWidth(in: nil, scale: 1) == 240)
    #expect(ToolbarFit.leadingWidth(in: 1_060, scale: 1) == 590)
    #expect(ToolbarFit.leadingWidth(in: 700, scale: 1) == 300)
    #expect(ToolbarFit.leadingWidth(in: 400, scale: 1) == 230)
    #expect(ToolbarFit.leadingWidth(in: 200, scale: 1) == 160)
    // Bigger text needs more room, so things leave earlier.
    #expect(ToolbarFit.leadingWidth(in: 1_120, scale: 2) == 780)
  }

  @MainActor
  @Test func roomFollowsTextSize() {
    let room = ToolbarRoom()
    #expect(room.fit == nil)
    room.update(width: 1_060, scale: 1)
    #expect(room.fit == .full)
    room.update(width: 1_060, scale: 2)
    #expect(room.fit == .narrow)
  }
}
