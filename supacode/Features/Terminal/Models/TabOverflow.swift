import CoreGraphics
import SupacodeSettingsShared

/// What a strip cannot show: tabs scrolled out of view, or panes hidden by a zoom.
nonisolated struct TabOverflow: Equatable {
  let hidden: Int
  let waiting: Int
  let failed: Int

  init(_ statuses: some Sequence<ActivityStatus>) {
    let counts = StatusCounts(statuses)
    hidden = counts[.all]
    waiting = counts[.waiting]
    failed = counts[.failed]
  }

  /// Counts panes, each with its most urgent tab.
  init(panes: [Pane], status: (TabItem) -> ActivityStatus) {
    self.init(panes.map { pane in pane.tabs.map(status).min { $0.urgency < $1.urgency } ?? .idle })
  }

  var waitingText: String { waiting == 1 ? "1 needs you" : "\(waiting) need you" }
  var failedText: String { "\(failed) failed" }

  /// `word` is "more" for tabs and "hidden" for panes.
  func text(_ word: String) -> String {
    ["\(hidden) \(word)", waiting > 0 ? waitingText : nil, failed > 0 ? failedText : nil]
      .compactMap(\.self).joined(separator: ", ")
  }

  /// The tab does not show whole, nor does it fill the strip. `visible` is the strip's visible part in the
  /// tab's own coordinates, nil until the strip is measured.
  static func isOutOfView(_ tab: CGSize, visible: CGRect?) -> Bool {
    guard let visible else { return false }
    let shown = min(tab.width, visible.maxX) - max(0, visible.minX)
    return shown <= 0 || shown < min(tab.width, visible.width) - 1
  }

  /// A pane in its own window stays on screen, so it does not count.
  static func panesHiddenByZoom(in layout: PaneLayout, windowed: Set<PaneID> = []) -> [Pane] {
    guard layout.tree.zoomed != nil else { return [] }
    let shown = windowed.union(layout.tree.visibleLeaves())
    return layout.panes.filter { !shown.contains($0.id) }
  }
}

/// How wide the tabs of a strip are: their own width, capped to one common width where they do not fit.
/// Keeps what it measured, so one changed title measures one tab.
nonisolated struct TabWidths {
  /// Everything a tab's own width depends on.
  struct Key: Hashable {
    var title = ""
    var digits = 1
    var isEditing = false
    var scale: CGFloat = 1
    /// Said after the title.
    var note: String?
  }

  private var natural: [Key: CGFloat] = [:]
  private var keys: [Key] = []
  private var room: CGFloat = 0
  private var visible: CGFloat = 0
  private var fitted = Row()

  /// The tabs side by side.
  struct Row: Equatable {
    var widths: [CGFloat] = []
    var spacing: CGFloat = 0
    var width: CGFloat { widths.reduce(0, +) + spacing * CGFloat(max(0, widths.count - 1)) }
  }

  mutating func row(
    for keys: [Key], room: CGFloat, visible: CGFloat = .infinity, spacing: CGFloat, limits: ClosedRange<CGFloat>,
    measure: (Int) -> CGFloat
  ) -> Row {
    guard keys != self.keys || room != self.room || visible != self.visible else { return fitted }
    var measured: [Key: CGFloat] = [:]
    for (index, key) in keys.enumerated() where measured[key] == nil {
      measured[key] = natural[key] ?? measure(index)
    }
    natural = measured
    self.keys = keys
    self.room = room
    self.visible = visible
    fitted = Self.row(
      keys.map { measured[$0] ?? 0 }, room: room, visible: visible, spacing: spacing, limits: limits)
    return fitted
  }

  /// `visible` is what the overflow button leaves of `room`: no tab is wider, or it could never show whole.
  /// Whether the tabs overflow is settled before that, and the row stays wider than `room` to say so.
  static func row(
    _ natural: [CGFloat], room: CGFloat, visible: CGFloat, spacing: CGFloat, limits: ClosedRange<CGFloat>
  ) -> Row {
    var row = Row(widths: fit(natural, room: room, spacing: spacing, limits: limits), spacing: spacing)
    guard row.width > room, row.widths.count > 1 else { return row }
    row.widths = row.widths.map { min($0, visible) }
    let missing = room + 2 - row.widths.reduce(0, +)
    row.spacing = max(spacing, missing / CGFloat(row.widths.count - 1))
    return row
  }

  static func fit(
    _ natural: [CGFloat], room: CGFloat, spacing: CGFloat, limits: ClosedRange<CGFloat>
  ) -> [CGFloat] {
    let natural = natural.map { min($0, limits.upperBound) }
    // A tab alone has nothing to overflow to.
    if natural.count == 1 { return [min(natural[0], max(0, room))] }
    var left = room - spacing * CGFloat(max(0, natural.count - 1))
    guard natural.reduce(0, +) > left else { return natural }
    var cap = limits.lowerBound
    for (index, width) in natural.sorted().enumerated() {
      let share = left / CGFloat(natural.count - index)
      if width > share {
        cap = max(cap, share.rounded(.down))
        break
      }
      left -= width
    }
    return natural.map { min($0, cap) }
  }
}
