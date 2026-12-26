import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// The repository of a row in the groups at the top of the sidebar.
struct SidebarHighlightRepoTag: Equatable, Hashable, Sendable {
  let repoName: String
  let repoColor: RepositoryColor?
  /// `[user@]host[:port]` when the repo is remote, else nil.
  let hostInfo: String?
  /// A git repository with one worktree, so without a heading.
  var isOneLine = false
}

/// What the list knows about one row and the worktree itself does not.
struct SidebarRowContext: Equatable {
  /// As in `KitName`; nil for a name on its own.
  var nameTail: Int?
  var shortcutHint: String?
  var isSelected = false
  /// Selected while the list has the keyboard.
  var isFocused = false
  var renaming: SidebarRenaming?
}

/// The same for all rows. Reduced to each section, so that a new selection evaluates only the sections it touches.
struct SidebarListContext: Equatable {
  let nameTailByID: [Worktree.ID: Int]
  let shortcutHintByID: [Worktree.ID: String]
  private(set) var selectedRowIDs: Set<Worktree.ID>
  private(set) var isFocused: Bool
  var renaming: SidebarRenaming?

  func restricted(to rowIDs: [Worktree.ID]) -> Self {
    var context = self
    context.selectedRowIDs = selectedRowIDs.isEmpty ? [] : Set(rowIDs.filter(selectedRowIDs.contains))
    context.isFocused = isFocused && !context.selectedRowIDs.isEmpty
    if !rowIDs.contains(where: { $0 == renaming?.rowID }) { context.renaming = nil }
    return context
  }

  func row(_ rowID: Worktree.ID) -> SidebarRowContext {
    let isSelected = selectedRowIDs.contains(rowID)
    return SidebarRowContext(
      nameTail: nameTailByID[rowID], shortcutHint: shortcutHintByID[rowID],
      isSelected: isSelected, isFocused: isSelected && isFocused,
      renaming: renaming?.rowID == rowID ? renaming : nil)
  }
}

enum SidebarRowStyle: Equatable {
  /// In a group at the top, with its repository.
  case group(repository: String, isDimmed: Bool, isNarrow: Bool)
  /// Below its repository, or below `depth` name groups.
  case nested(depth: Int)
  /// The one row of a repository without a heading.
  case repository(SidebarRepositoryHeading)
}

struct SidebarItemView: View {
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<SidebarItemFeature>
  let parentStore: StoreOf<RepositoriesFeature>
  let style: SidebarRowStyle
  var context = SidebarRowContext()
  /// The part of the branch below its name groups.
  var nestedName: String?

  var body: some View {
    content
      .overlay(alignment: .leading) {
        if let hint = context.shortcutHint { SidebarRowNumber(hint: hint) }
      }
      .help(store.branchName)
  }

  @ViewBuilder private var content: some View {
    if let renaming = context.renaming {
      HStack(spacing: metrics.scaled(7)) {
        KitMarkView(.status(store.activity.status))
        SidebarRenameField(renaming: renaming, store: parentStore)
        SidebarRowAge(since: store.activity.since)
      }
      .padding(.leading, metrics.rowIndent(level: level))
      .padding(.trailing, metrics.space2)
      .frame(height: metrics.row)
      .kitRowGround(isSelected: context.isSelected)
    } else {
      row.overlay(alignment: .leading) {
        // Between mark and name, so that the names of all rows stay below each other.
        if let color = ownColor {
          KitStripe(color).padding(.leading, metrics.rowIndent(level: level) + metrics.icon + metrics.scaled(2))
        }
      }
    }
  }

  private var row: some View {
    KitRow(
      title,
      mark: .status(store.activity.status),
      subtitle: subtitle,
      repository: repository,
      level: level,
      isDimmed: isDimmed,
      isSelected: context.isSelected,
      isFocused: context.isFocused
    ) {
      if case .repository(let repository) = style, let host = repository.hostInfo {
        SidebarHostLabel(host: host)
      }
      SidebarRowEnd(row: store, store: parentStore)
    }
  }

  /// In the one row of a repository its colour stands there already.
  private var ownColor: RepositoryColor? {
    if case .repository = style { nil } else { store.customTint }
  }

  private var title: KitRowTitle {
    let custom = SidebarDisplayName.resolved(custom: store.customTitle, fallback: nil)
    if case .repository(let repository) = style {
      let branch = store.kind == .folder ? "" : custom ?? store.branchName
      return .repository(repository.name, color: repository.color, branch: branch)
    }
    return custom.map(KitRowTitle.text) ?? .name(nestedName ?? store.branchName, tail: context.nameTail)
  }

  private var level: Int {
    if case .nested(let depth) = style { depth + 1 } else { 0 }
  }

  private var isDimmed: Bool {
    if case .group(_, let isDimmed, _) = style { isDimmed } else { false }
  }

  private var repository: String? {
    if case .group(let repository, _, false) = style { repository } else { nil }
  }

  private var subtitle: String? {
    let repository: String? = if case .group(let repository, _, true) = style { repository } else { nil }
    let lines = [store.step, repository].compactMap(\.self)
    return lines.isEmpty ? nil : lines.joined(separator: " · ")
  }
}

/// The number of a pinned worktree while ⌃ is held. Its own view: the modifier keys evaluate nothing else of the row.
private struct SidebarRowNumber: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @Environment(CommandKeyObserver.self) private var commandKeyObserver: CommandKeyObserver?
  let hint: String

  var body: some View {
    if let hint = commandKeyObserver?.visibleHint(hint) {
      // Beside the mark there is room for the key alone.
      Text(hint.suffix(1))
        .kitFont(.mono)
        .foregroundStyle(theme.text)
        .fixedSize()
        .frame(width: metrics.scaled(7))
        .offset(x: -metrics.space1)
        .help(hint)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
  }
}

/// What can be done about the row's step, else how long its state lasts. Its own view: hover evaluates nothing else.
private struct SidebarRowEnd: View {
  let row: StoreOf<SidebarItemFeature>
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    let id = row.state.id
    if row.isFailedCreation {
      KitButton("Edit…", help: "Open the New Worktree sheet with what was typed") {
        store.send(.reopenFailedCreation(id))
      }
      KitToolButton(.close, label: "Discard") { store.send(.dismissFailedCreation(id)) }
    } else if row.lifecycle == .idle, !row.isMissing, let retry = row.failure?.retry {
      KitButton("Retry") { send(retry, for: id) }
      KitToolButton(.close, label: "Dismiss") {
        store.send(.sidebarItems(.element(id: id, action: .failureChanged(nil))))
      }
    } else if id.isPending, row.lifecycle == .pending, isHovered(id) {
      KitButton("Cancel", help: "Stop creating this worktree") { store.send(.cancelPendingWorktree(id)) }
    } else if row.isMissing, row.lifecycle == .idle, isHovered(id) {
      KitButton("Delete…") {
        store.send(.requestDeleteSidebarItems([.init(worktreeID: id, repositoryID: row.repositoryID)]))
      }
    } else {
      SidebarRowAge(since: row.activity.since)
    }
  }

  private func isHovered(_ id: Worktree.ID) -> Bool { SidebarViewState.shared.hoveredRowID == id }

  private func send(_ retry: RowFailure.Retry, for id: Worktree.ID) {
    switch retry {
    case .archive: store.send(.archiveWorktreeConfirmed(id, row.repositoryID))
    // Asks again: what would be lost can have changed since.
    case .delete: store.send(.requestDeleteSidebarItems([.init(worktreeID: id, repositoryID: row.repositoryID)]))
    }
  }
}

private struct SidebarRowAge: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let since: Date?

  var body: some View {
    Group {
      if let since {
        TimelineView(.everyMinute) { context in
          Text(SidebarRowText.age(since: since, now: context.date))
            .accessibilityLabel(SidebarRowText.spokenAge(since: since, now: context.date))
        }
      } else {
        // Keeps the repositories of all rows below each other.
        Color.clear.frame(height: 0).accessibilityHidden(true)
      }
    }
    .kitFont(.mono)
    .foregroundStyle(theme.text2)
    .lineLimit(1)
    .fixedSize()
    .frame(minWidth: metrics.scaled(26), alignment: .trailing)
  }
}

/// The computer of a remote repository.
struct SidebarHostLabel: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let host: String

  var body: some View {
    HStack(spacing: metrics.space1) {
      KitIcon(.remote, size: 12)
      Text(host).kitFont(.small).lineLimit(1)
    }
    .foregroundStyle(theme.text2)
    .accessibilityElement(children: .combine)
    .accessibilityLabel("On \(host)")
  }
}

extension View {
  /// Places a row in the sidebar's list as drawn: 8 points from both edges and nothing between rows.
  func sidebarListRow(isRaised: Bool = false) -> some View {
    modifier(SidebarListRowPlacement(isRaised: isRaised))
  }
}

private struct SidebarListRowPlacement: ViewModifier {
  @Environment(\.kitMetrics) private var metrics
  let isRaised: Bool

  func body(content: Content) -> some View {
    content
      .listRowInsets(
        EdgeInsets(
          top: isRaised ? metrics.scaled(3) : 0, leading: metrics.space2, bottom: 0, trailing: metrics.space2)
      )
      .listRowBackground(Color.clear)
  }
}

enum SidebarCheckBadgeState: Equatable {
  case passing
  case failing
  case inProgress

  var symbolName: String {
    switch self {
    case .passing: "checkmark"
    case .failing: "xmark"
    case .inProgress: "ellipsis"
    }
  }

  var color: Color {
    switch self {
    case .passing: .checkSuccess
    case .failing: .checkFailure
    case .inProgress: .checkRunning
    }
  }

  /// Human-readable status used for both the VoiceOver label and the hover tooltip.
  var statusDescription: String {
    switch self {
    case .passing: "Checks passed"
    case .failing: "Checks failed"
    case .inProgress: "Checks in progress"
    }
  }

  static func resolve(_ pullRequest: ForgePullRequest?) -> SidebarCheckBadgeState? {
    guard let checks = pullRequest?.statusCheckRollup?.checks, !checks.isEmpty else { return nil }
    let breakdown = PullRequestCheckBreakdown(checks: checks)
    if breakdown.failed > 0 { return .failing }
    if breakdown.inProgress > 0 || breakdown.expected > 0 { return .inProgress }
    return .passing
  }
}

enum SidebarPullRequestIcon: Equatable {
  case branch
  case open
  case draft
  case queued
  case merged
  case closed

  static func resolve(_ pullRequest: ForgePullRequest?) -> Self {
    guard let pullRequest else { return .branch }
    switch pullRequest.state {
    case .merged: return .merged
    case .closed: return .closed
    case .open where pullRequest.isDraft: return .draft
    case .open where PullRequestMergeQueueStatus(pullRequest: pullRequest) != nil: return .queued
    case .open: return .open
    case .unknown: return .branch
    }
  }

  var assetName: String {
    switch self {
    case .branch: "git-branch"
    case .open: "git-pull-request"
    case .draft: "git-pull-request-draft"
    case .queued: "git-merge-queue"
    case .merged: "git-merge"
    case .closed: "git-pull-request-closed"
    }
  }

  /// `.branch` and `.draft` stay hierarchical rather than taking a damped hue:
  /// "no pull request" and "not ready yet" are the absence of a state, and a
  /// colour would claim they are one.
  var color: AnyShapeStyle {
    switch self {
    case .branch: AnyShapeStyle(.secondary)
    case .open: AnyShapeStyle(.pullRequestOpen)
    case .draft: AnyShapeStyle(.tertiary)
    case .queued: AnyShapeStyle(.pullRequestQueued)
    case .merged: AnyShapeStyle(.pullRequestMerged)
    case .closed: AnyShapeStyle(.pullRequestClosed)
    }
  }

  /// Human-readable pull request status shown as the icon's hover tooltip.
  var statusDescription: String {
    switch self {
    case .branch: "No linked pull request"
    case .open: "Pull request open"
    case .draft: "Pull request in draft"
    case .queued: "Pull request in merge queue"
    case .merged: "Pull request merged"
    case .closed: "Pull request closed"
    }
  }
}

private nonisolated let notificationEnvironmentLogger = SupaLogger("Notifications")

extension EnvironmentValues {
  @Entry var focusNotificationAction: (WorktreeTerminalNotification) -> Void = { _ in
    notificationEnvironmentLogger.warning("focusNotificationAction called but was never set in the environment.")
  }
}
