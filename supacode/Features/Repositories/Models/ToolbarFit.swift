import CoreGraphics

/// What the toolbar shows in the room it has. Things leave in one fixed order; the agent state and the numbers never
/// do. All widths are in drawn points: divided by the text scale.
nonisolated enum ToolbarFit: Int, Comparable {
  /// The other agents are one number.
  case tight
  /// The repository's name is gone.
  case narrowest
  /// Pull request, Run and Files are one menu.
  case narrow
  /// The agent's question and the line counts are gone.
  case short
  /// Only the question is gone.
  case medium
  case full

  /// `otherStates` are the counts beside the agent state, `runLabel` the words on the Run button. The steps leave
  /// about 240 points for the repository and the name.
  init(width: CGFloat, otherStates: Int = 0, runLabel: CGFloat = 0) {
    let width = otherStates == 0 ? width : width - 28 - 36 * CGFloat(otherStates)
    let withButtons = width - runLabel
    if withButtons >= 930 {
      self = .full
    } else if withButtons >= 780 {
      self = .medium
    } else if withButtons >= 660 {
      self = .short
    } else if width >= 520 {
      self = .narrow
    } else {
      self = width >= 340 ? .narrowest : .tight
    }
  }

  static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

  var showsQuestion: Bool { self >= .full }
  var showsLineCounts: Bool { self >= .medium }
  var showsButtons: Bool { self >= .short }
  var showsRepository: Bool { self >= .narrow }
  var showsEveryCount: Bool { self >= .narrowest }

  /// What the right part leaves of `width`. An item wider than the space makes AppKit drop every item of the toolbar
  /// into its overflow menu, and they stay there.
  func leadingWidth(in width: CGFloat, runLabel: CGFloat = 0) -> CGFloat {
    let trailing = showsLineCounts ? 380 + runLabel : showsButtons ? 275 + runLabel : 150
    return max(160, width - trailing)
  }
}
