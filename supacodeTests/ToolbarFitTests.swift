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
    #expect(ToolbarFit(width: 300) == .tight)

    let steps: [ToolbarFit] = [.full, .medium, .short, .narrow, .narrowest, .tight]
    #expect(steps.map(\.showsQuestion) == [true, false, false, false, false, false])
    #expect(steps.map(\.showsLineCounts) == [true, true, false, false, false, false])
    #expect(steps.map(\.showsButtons) == [true, true, true, false, false, false])
    #expect(steps.map(\.showsRepository) == [true, true, true, true, false, false])
    #expect(steps.map(\.showsEveryCount) == [true, true, true, true, true, false])
  }

  /// Mark, state with its age and gaps take about 140 points, three more states 136, the right part 150.
  @Test(arguments: [500.0, 577]) func fourAgentsInANarrowWindow(width: Double) {
    let fit = ToolbarFit(width: width, otherStates: 3)
    #expect(fit == .narrowest)
    let name = fit.leadingWidth(in: width) - 140 - 136
    #expect(name >= 70)
  }

  @Test func whatRunsTakesRoomOnlyBesideTheOtherButtons() {
    #expect(ToolbarFit(width: 700, runLabel: 80) == .narrow)
    #expect(ToolbarFit(width: 560, runLabel: 80) == .narrow)
    #expect(ToolbarFit.short.leadingWidth(in: 750, runLabel: 80) == 395)
    #expect(ToolbarFit.narrow.leadingWidth(in: 560, runLabel: 80) == 410)
    #expect(ToolbarFit.tight.leadingWidth(in: 200) == 160)
  }

  @MainActor
  @Test func roomFollowsTextSizeInSteps() {
    let room = ToolbarRoom()
    #expect(room.width == nil)
    #expect(!room.isNarrow)
    room.update(width: 1_067, scale: 1)
    #expect(room.width == 1_060)
    #expect(!room.isNarrow)
    room.update(width: 1_067, scale: 2)
    #expect(room.isNarrow)
  }
}
