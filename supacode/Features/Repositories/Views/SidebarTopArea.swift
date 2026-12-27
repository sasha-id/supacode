import AppKit
import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// The groups that are switched on, above the list and with one scroll view of their own. `Equatable`, because `click`
/// alone would evaluate it with every change of the list.
struct SidebarTopArea: View, Equatable {
  @Environment(\.kitMetrics) private var metrics
  let sections: [SidebarStructure.Section]
  let context: SidebarListContext
  let repositoryHighlightByID: [Repository.ID: SidebarHighlightRepoTag]
  let marks: [KitScrollMark]
  let isPinnedClosed: Bool
  let isNarrow: Bool
  let nextAgentKey: String?
  let store: StoreOf<RepositoriesFeature>
  let click: (Worktree.ID) -> Void

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.sections == rhs.sections && lhs.context == rhs.context && lhs.marks == rhs.marks
      && lhs.repositoryHighlightByID == rhs.repositoryHighlightByID && lhs.isPinnedClosed == rhs.isPinnedClosed
      && lhs.isNarrow == rhs.isNarrow && lhs.nextAgentKey == rhs.nextAgentKey
  }

  var body: some View {
    VStack(spacing: 0) {
      ScrollView {
        VStack(spacing: 0) {
          ForEach(sections) { section in
            if case .highlight(let kind, let rowIDs) = section { group(kind, rowIDs: rowIDs) }
          }
        }
        .padding(.horizontal, metrics.space2)
      }
      .kitScrollLine(marks: marks)
      KitDivider().padding(.horizontal, metrics.space2)
    }
  }

  @ViewBuilder
  private func group(_ kind: SidebarStructure.HighlightKind, rowIDs: [Worktree.ID]) -> some View {
    if kind == .pinned {
      SidebarPinnedHeading(count: rowIDs.count, isClosed: isPinnedClosed)
    } else {
      SidebarGroupHeading(
        kind: kind, count: rowIDs.count, nextAgentKey: kind == .needsYou ? nextAgentKey : nil, isFiltered: false)
    }
    if kind != .pinned || !isPinnedClosed {
      ForEach(rowIDs, id: \.self) { rowID in
        let row = context.row(rowID)
        SidebarHighlightRow(
          rowID: rowID, context: row, repositoryHighlightByID: repositoryHighlightByID,
          isDimmed: kind == .working, isNarrow: isNarrow, store: store
        )
        // Not a `Button`: the row has buttons and a field of its own.
        .onTapGesture { if row.renaming == nil { click(rowID) } }
        .accessibilityAddTraits(.isButton)
      }
    }
  }
}

/// Which part of the sidebar has the keyboard.
enum SidebarArea {
  case top, list

  /// Where the keyboard belongs once the open worktree stands in `area`, which any status can bring about. It follows
  /// only within the sidebar: a terminal (`focused` is nil) keeps it, and so does a name that is being typed.
  static func focus(from focused: Self?, openWorktreeIn area: Self, isRenaming: Bool) -> Self? {
    focused == nil || isRenaming ? focused : area
  }
}

/// The top area, when there is one, above the list: as high as its rows, and at most a third of the whole.
struct SidebarTopLayout: Layout {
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

/// What a click or an arrow key selects above the list. Every answer lies in one area, so the other loses its marks.
struct SidebarTopSelection {
  /// Where a range chosen with ⇧ begins.
  private var anchor: Worktree.ID?

  mutating func click(
    _ rowID: Worktree.ID, modifiers: NSEvent.ModifierFlags, selected: Set<SidebarSelection>, in rowIDs: [Worktree.ID]
  ) -> Set<SidebarSelection> {
    let marked = rowIDs.filter { selected.contains(.worktree($0)) }
    if modifiers.contains(.shift) { return range(to: rowID, marked: marked, in: rowIDs) }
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
    let rowIDs = structure.openTopRowIDs
    let marked = rowIDs.filter { selected.contains(.worktree($0)) }
    guard marked.count == selected.count, let end = end(of: marked), let index = rowIDs.firstIndex(of: end) else {
      guard isUp, !extends, let last = rowIDs.last, let first = structure.firstListRow, selected == [first]
      else { return nil }
      anchor = last
      return [.worktree(last)]
    }
    let next = index + (isUp ? -1 : 1)
    guard rowIDs.indices.contains(next) else {
      guard !isUp, !extends, let first = structure.firstListRow else { return selected }
      return [first]
    }
    if extends { return range(to: rowIDs[next], marked: marked, in: rowIDs) }
    anchor = rowIDs[next]
    return [.worktree(rowIDs[next])]
  }

  /// The end of the marked rows that the arrows move, given from top to bottom.
  func end(of marked: [Worktree.ID]) -> Worktree.ID? { anchor == marked.last ? marked.first : marked.last }

  private mutating func range(
    to rowID: Worktree.ID, marked: [Worktree.ID], in rowIDs: [Worktree.ID]
  ) -> Set<SidebarSelection> {
    let start = anchor.flatMap { marked.contains($0) ? $0 : nil } ?? marked.first ?? rowID
    anchor = start
    guard let first = rowIDs.firstIndex(of: start), let last = rowIDs.firstIndex(of: rowID) else {
      return [.worktree(rowID)]
    }
    return Set(rowIDs[min(first, last)...max(first, last)].map(SidebarSelection.worktree))
  }
}
