import CoreGraphics

/// What a toolbar of a given width shows. Things leave in one fixed order; the agent state and the numbers that need
/// you never do.
nonisolated enum ToolbarFit: Int, Comparable {
  /// The repository's name is gone.
  case narrowest
  /// Pull request, Run and Files are one menu, and the Files pane lies over the terminal.
  case narrow
  /// The agent's question and the line counts are gone.
  case short
  /// Only the question is gone.
  case medium
  case full

  /// `width` is in drawn points: divided by the text scale.
  init(width: CGFloat) {
    switch width {
    case 900...: self = .full
    case 780...: self = .medium
    case 660...: self = .short
    case 460...: self = .narrow
    default: self = .narrowest
    }
  }

  static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

  var showsQuestion: Bool { self >= .full }
  var showsLineCounts: Bool { self >= .medium }
  var showsButtons: Bool { self >= .short }
  var showsRepository: Bool { self >= .narrow }

  /// The most the right part takes, in drawn points.
  private var trailingWidth: CGFloat {
    if showsLineCounts { return 470 }
    return showsButtons ? 400 : 170
  }

  /// The most the left part may take. An item wider than the space makes AppKit drop every item of the toolbar into
  /// its overflow menu, and they stay there.
  static func leadingWidth(in width: CGFloat?, scale: CGFloat) -> CGFloat {
    guard let width else { return 240 * scale }
    return max(160, width - Self(width: width / scale).trailingWidth * scale)
  }
}
