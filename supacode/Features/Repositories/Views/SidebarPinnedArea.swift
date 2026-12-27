import AppKit
import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// "Pinned" above the list, with a scroll view of its own. `Equatable`, because `click` alone would evaluate it with
/// every change of the list.
struct SidebarPinnedArea: View, Equatable {
  @Environment(\.kitMetrics) private var metrics
  let rowIDs: [Worktree.ID]
  let context: SidebarListContext
  let repositoryHighlightByID: [Repository.ID: SidebarHighlightRepoTag]
  let marks: [KitScrollMark]
  let isClosed: Bool
  let isNarrow: Bool
  let store: StoreOf<RepositoriesFeature>
  let click: (Worktree.ID) -> Void

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.rowIDs == rhs.rowIDs && lhs.context == rhs.context && lhs.marks == rhs.marks
      && lhs.repositoryHighlightByID == rhs.repositoryHighlightByID && lhs.isClosed == rhs.isClosed
      && lhs.isNarrow == rhs.isNarrow
  }

  var body: some View {
    VStack(spacing: 0) {
      SidebarPinnedHeading(count: rowIDs.count, isClosed: isClosed).padding(.horizontal, metrics.space2)
      if !isClosed {
        ScrollView {
          VStack(spacing: 0) {
            ForEach(rowIDs, id: \.self) { rowID in
              let row = context.row(rowID)
              SidebarHighlightRow(
                rowID: rowID, context: row, repositoryHighlightByID: repositoryHighlightByID,
                isDimmed: false, isNarrow: isNarrow, store: store
              )
              // Not a `Button`: the row has buttons and a field of its own.
              .onTapGesture { if row.renaming == nil { click(rowID) } }
              .accessibilityAddTraits(.isButton)
            }
          }
          .padding(.horizontal, metrics.space2)
        }
        .kitScrollLine(marks: marks)
      }
      KitDivider().padding(.horizontal, metrics.space2)
    }
  }
}

/// The pinned area, when there is one, above the list: as high as its rows, and at most a third of the whole.
struct SidebarPinnedLayout: Layout {
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    proposal.replacingUnspecifiedDimensions()
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var top = bounds.minY
    if subviews.count > 1 {
      let rows = subviews[0].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
      let height = min(rows, bounds.height / 3)
      subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: height))
      top += height
    }
    subviews.last?.place(
      at: CGPoint(x: bounds.minX, y: top),
      proposal: ProposedViewSize(width: bounds.width, height: bounds.maxY - top))
  }
}

/// What a click or an arrow key selects in "Pinned". Every answer lies in one area, so the other loses its marks.
struct SidebarPinnedSelection {
  /// Where a range chosen with ⇧ begins.
  private var anchor: Worktree.ID?

  mutating func click(
    _ rowID: Worktree.ID, modifiers: NSEvent.ModifierFlags, selected: Set<SidebarSelection>, in pinned: [Worktree.ID]
  ) -> Set<SidebarSelection> {
    let marked = pinned.filter { selected.contains(.worktree($0)) }
    if modifiers.contains(.shift) { return range(to: rowID, marked: marked, in: pinned) }
    anchor = rowID
    guard modifiers.contains(.command) else { return [.worktree(rowID)] }
    let next = Set(marked).symmetricDifference([rowID])
    // The last mark stays: without one there is no open worktree.
    return next.isEmpty ? [.worktree(rowID)] : Set(next.map(SidebarSelection.worktree))
  }

  /// `nil` where the list moves its own selection.
  mutating func arrow(
    isUp: Bool, extends: Bool, selected: Set<SidebarSelection>, in structure: SidebarStructure
  ) -> Set<SidebarSelection>? {
    let pinned = structure.isPinnedClosed ? [] : structure.pinnedRowIDs
    let marked = pinned.filter { selected.contains(.worktree($0)) }
    guard marked.count == selected.count, let end = end(of: marked), let index = pinned.firstIndex(of: end) else {
      guard isUp, !extends, let last = pinned.last, let top = structure.firstListRow, selected == [top]
      else { return nil }
      anchor = last
      return [.worktree(last)]
    }
    let next = index + (isUp ? -1 : 1)
    guard pinned.indices.contains(next) else {
      guard !isUp, !extends, let top = structure.firstListRow else { return selected }
      return [top]
    }
    if extends { return range(to: pinned[next], marked: marked, in: pinned) }
    anchor = pinned[next]
    return [.worktree(pinned[next])]
  }

  /// The end of the marked rows that the arrows move, given from top to bottom.
  func end(of marked: [Worktree.ID]) -> Worktree.ID? { anchor == marked.last ? marked.first : marked.last }

  private mutating func range(
    to rowID: Worktree.ID, marked: [Worktree.ID], in pinned: [Worktree.ID]
  ) -> Set<SidebarSelection> {
    let start = anchor.flatMap { marked.contains($0) ? $0 : nil } ?? marked.first ?? rowID
    anchor = start
    guard let first = pinned.firstIndex(of: start), let last = pinned.firstIndex(of: rowID) else {
      return [.worktree(rowID)]
    }
    return Set(pinned[min(first, last)...max(first, last)].map(SidebarSelection.worktree))
  }
}
