import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// What the sidebar remembers for itself while the app runs: nothing of it is saved, and none of it goes through the
/// reducer.
@MainActor
@Observable
final class SidebarViewState {
  static let shared = SidebarViewState()

  /// The row under the pointer. Only the strip reads it, so moving over the list evaluates no row.
  private(set) var hoveredRowID: Worktree.ID?

  @ObservationIgnored private var rowUnderPointer: Worktree.ID?
  @ObservationIgnored private var isOverStrip = false

  func rowHovered(_ rowID: Worktree.ID, _ isInside: Bool) {
    if isInside {
      rowUnderPointer = rowID
      hoveredRowID = rowID
    } else if rowUnderPointer == rowID {
      rowUnderPointer = nil
      leaveRowUnlessEntered()
    }
  }

  func stripHovered(_ isInside: Bool) {
    isOverStrip = isInside
    if !isInside { leaveRowUnlessEntered() }
  }

  /// Waits for the other half of the same move. A long name makes the strip grow over the row it describes, and
  /// without the pause strip and row would take the pointer from each other forever.
  private func leaveRowUnlessEntered() {
    Task {
      guard rowUnderPointer == nil, !isOverStrip, hoveredRowID != nil else { return }
      hoveredRowID = nil
    }
  }
}

/// The words of a sidebar row that do not come as they are from the worktree.
enum SidebarRowText {
  /// How long a state lasts: "now", "6m", "3h", "3d"; empty when nobody saw it begin.
  static func age(since: Date?, now: Date) -> String {
    guard let (count, unit) = duration(since: since, now: now) else { return "" }
    return count == 0 ? "now" : "\(count)\(unit.first ?? "m")"
  }

  /// The same for VoiceOver.
  static func spokenAge(since: Date?, now: Date) -> String {
    guard let (count, unit) = duration(since: since, now: now) else { return "" }
    return count == 0 ? "now" : "\(count) \(unit)\(count == 1 ? "" : "s")"
  }

  /// "Codex needs you, 6m", or "3 agents: 1 needs you 9m, 2 working" with the longest wait of the most urgent ones.
  static func detail(
    activity: ActivityState, agents: [AgentStatus], failure: RowFailure?, now: Date
  ) -> String {
    let agents = agents.sorted { $0.isBefore($1) }
    if failure == nil, let first = agents.first, first.state.status == activity.status {
      guard agents.count > 1 else {
        return joined("\(first.agent.displayName) \(verb(first.state.status))", since: first.state.since, now: now)
      }
      let groups = Dictionary(grouping: agents, by: \.state.status).sorted { $0.key.urgency < $1.key.urgency }
      let parts = groups.map { status, members in
        let words = members.count > 1 && status == .waiting ? "need you" : status.title.lowercased()
        let age = status == first.state.status ? age(since: first.state.since, now: now) : ""
        return "\(members.count) \(words)" + (age.isEmpty || age == "now" ? "" : " \(age)")
      }
      return "\(agents.count) agents: \(parts.joined(separator: ", "))"
    }
    let title = activity.status == .failed ? failure?.title : nil
    return joined(title ?? activity.status.title, since: activity.since, now: now)
  }

  static func repository(_ name: String, host: String?) -> String {
    host.map { "\(name) on \($0)" } ?? name
  }

  private static func joined(_ words: String, since: Date?, now: Date) -> String {
    let age = age(since: since, now: now)
    return age.isEmpty || age == "now" ? words : "\(words), \(age)"
  }

  private static func verb(_ status: ActivityStatus) -> String {
    switch status {
    case .waiting: "needs you"
    case .failed: "failed"
    case .finished: "finished"
    case .idle: "is idle"
    case .working, .creating, .archiving, .deleting, .missing: "is working"
    }
  }

  private static func duration(since: Date?, now: Date) -> (Int, String)? {
    guard let since else { return nil }
    let minutes = max(0, Int(now.timeIntervalSince(since) / 60))
    if minutes < 60 { return (minutes, "minute") }
    if minutes < 24 * 60 { return (minutes / 60, "hour") }
    return (minutes / (24 * 60), "day")
  }
}

/// How long a state lasts, the same everywhere: all ages change together, on the minute.
struct StateAge: View {
  @Environment(\.kitTheme) private var theme
  let since: Date

  var body: some View {
    TimelineView(.everyMinute) { context in
      Text(SidebarRowText.age(since: since, now: context.date))
        .accessibilityLabel(SidebarRowText.spokenAge(since: since, now: context.date))
    }
    .kitFont(.mono)
    .foregroundStyle(theme.text2)
    .lineLimit(1)
    .fixedSize()
  }
}

/// The full name and the git details of the row under the pointer, else of the selected one.
struct SidebarDetailStrip: View {
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    let hovered = SidebarViewState.shared.hoveredRowID.flatMap(row)
    if let row = hovered ?? store.selectedWorktreeID.flatMap(row) {
      SidebarRowDetails(
        row: row,
        repository: store.sidebarStructure.headingByID[row.repositoryID],
        isHovered: hovered != nil
      )
    }
  }

  private func row(_ id: Worktree.ID) -> StoreOf<SidebarItemFeature>? {
    store.scope(state: \.sidebarItems[id: id], action: \.sidebarItems[id: id])
  }
}

private struct SidebarRowDetails: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let row: StoreOf<SidebarItemFeature>
  let repository: SidebarRepositoryHeading?
  let isHovered: Bool

  var body: some View {
    let activity = row.activity
    let agents = row.agentSnapshot.statuses
    let failure = row.failure
    VStack(alignment: .leading, spacing: metrics.space1) {
      HStack(alignment: isHovered ? .top : .center, spacing: metrics.scaled(7)) {
        KitMarkView(.status(activity.status))
        if isHovered {
          Text(row.branchName)
            .kitFont(.body, weight: .semibold)
            .fixedSize(horizontal: false, vertical: true)
        } else {
          KitName(row.branchName, weight: .semibold)
        }
      }
      TimelineView(.everyMinute) { context in
        Text(SidebarRowText.detail(activity: activity, agents: agents, failure: failure, now: context.date))
          .lineLimit(1)
      }
      .kitFont(.small)
      .foregroundStyle(theme.text2)
      HStack(spacing: metrics.scaled(7)) {
        if let repository {
          Text(SidebarRowText.repository(repository.name, host: repository.hostInfo))
            .kitFont(.mono)
            .foregroundStyle(theme.text2)
            .lineLimit(1)
        }
        let added = row.addedLines ?? 0
        let removed = row.removedLines ?? 0
        if added + removed > 0 { KitLineCounts(added: added, removed: removed) }
        if let pullRequest = WorktreePullRequestDisplay(
          worktreeName: row.branchName, pullRequest: row.pullRequest
        ).pullRequest {
          KitPullRequestNumber(pullRequest.number, sigil: pullRequest.numberSigil)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, metrics.space2)
    .padding(.top, metrics.space2)
    .padding(.bottom, metrics.scaled(10))
    .overlay(alignment: .top) { theme.line.frame(height: 1) }
    .padding(.horizontal, metrics.space2)
    .background(theme.frame)
    .contentShape(.rect)
    .onHover { SidebarViewState.shared.stripHovered($0) }
    .accessibilityElement(children: .combine)
  }
}
