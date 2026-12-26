import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// Layout constants shared by the leaf row (`SidebarItemView`) and the group
/// header row so indentation stays in lock-step across both view files.
enum SidebarNestLayout {
  /// Pixel step a row indents per branch-nesting depth level.
  static let indentStep: CGFloat = 14
  /// Width of a row's leading slot, so group chevrons and leaf icons put their
  /// titles on the same baseline.
  static let leadingSlotWidth: CGFloat = 16
  /// Width of a group header's disclosure chevron, narrower than the slot it
  /// sits in; the remainder is padded out after it.
  static let groupChevronWidth: CGFloat = 12
  /// Gap from the leading edge to a row's content, clearing the repo row's
  /// accent stripe and keeping worktree titles aligned under it. The stripe
  /// lives in the row background, which `listRowInsets` doesn't touch, so this
  /// only moves the content.
  static let rowLeadingInset: CGFloat = 12
  /// Matching gap on the trailing edge, before badges and section controls.
  static let rowTrailingInset: CGFloat = 12
  /// Vertical breathing room on a worktree row.
  static let rowVerticalInset: CGFloat = 10
  /// Repo header rows run a little taller than the worktrees under them, which
  /// is what separates the two tiers now that neither draws a native header.
  static let headerVerticalInset: CGFloat = 12
}

/// Repo identity carried alongside a sidebar row so the highlight sections
/// can render a colored `repo · worktree` subtitle that mirrors the window
/// toolbar. `nil` on a row keeps the standard per-repo subtitle.
struct SidebarHighlightRepoTag: Equatable, Hashable, Sendable {
  let repoName: String
  let repoColor: RepositoryColor?
  /// `[user@]host[:port]` when the repo is remote, else nil; shown as `· host`
  /// plus a `wifi` glyph in the subtitle.
  let hostInfo: String?
}

struct SidebarItemView: View {
  let store: StoreOf<SidebarItemFeature>
  let hideSubtitle: Bool
  let hideSubtitleOnMatch: Bool
  let showsPullRequestInfo: Bool
  let shortcutHint: String?
  /// Trailing branch-component label injected by the branch-nesting renderer so
  /// a row nested under a `feature/tools` header reads as `a` instead of the
  /// full `feature/tools/a`. `nil` keeps the original branch name.
  var displayNameOverride: String?
  /// Number of group-header ancestors above this row, used by the renderer
  /// to apply a per-level leading indent. `0` keeps the existing baseline.
  var nestDepth: Int = 0
  /// Non-nil only inside the global Pinned / Active sections.
  var highlightSubtitle: SidebarHighlightRepoTag?
  @State private var isHovering = false
  @Environment(\.sidebarRowTopSeparator) private var sidebarRowTopSeparator

  var body: some View {
    let resolved = ResolvedRowDisplay(
      kind: store.kind,
      branchName: displayNameOverride ?? store.branchName,
      worktreeName: store.sidebarDisplayName,
      isMainWorktree: store.isMainWorktree,
      isPinned: store.isPinned,
      hideSubtitle: hideSubtitle,
      hideSubtitleOnMatch: hideSubtitleOnMatch,
      highlightSubtitle: highlightSubtitle,
      customTitle: store.customTitle,
      customTint: store.customTint
    )

    Label {
      HStack(spacing: 8) {
        TitleView(
          name: resolved.name,
          subtitle: resolved.subtitle,
          accent: resolved.accent,
          customTint: store.customTint,
          isLifecycleBusy: store.lifecycle.isBusy
        )
        .equatable()
        Spacer(minLength: 0)
        TrailingView(
          store: store,
          shortcutHint: shortcutHint,
          showsPullRequestInfo: showsPullRequestInfo
        )
      }
    } icon: {
      IconView(
        isFolder: store.kind == .folder,
        isRemote: store.isRemote,
        isMissing: store.isMissing,
        isWorking: store.isTaskRunning,
        branchName: store.branchName,
        pullRequest: store.pullRequest,
        showsPullRequestInfo: showsPullRequestInfo,
        lifecycle: store.lifecycle
      )
    }
    .labelStyle(.verticallyCentered)
    .listRowInsets(
      .leading,
      SidebarNestLayout.rowLeadingInset + CGFloat(nestDepth) * SidebarNestLayout.indentStep
    )
    .listRowInsets(.trailing, SidebarNestLayout.rowTrailingInset)
    .listRowInsets(.vertical, SidebarNestLayout.rowVerticalInset)
    .listRowBackground(
      SidebarRowChrome(
        stripe: .none,
        isHovering: isHovering,
        showsTopSeparator: sidebarRowTopSeparator
      )
    )
    .pointerStyle(.link)
    .onHover { isHovering = $0 }
  }
}

/// Row chrome shared by worktree rows and repo section headers: an optional
/// 3px repo-accent stripe on the leading edge plus a 7%-primary hover fill
/// (the `color-mix(foreground 7%)` formula, system-color compliant). Only a
/// repository row draws a stripe — it marks where a repo begins, so the
/// worktrees beneath it read as its children. Sits in `.listRowBackground`,
/// beneath the native selection highlight.
struct SidebarRowChrome: View {
  /// Leading accent stripe. `.accent(nil)` is a repo the user never tinted; it
  /// still gets a quiet neutral stripe.
  enum Stripe: Equatable {
    case none
    case accent(RepositoryColor?)
  }

  let stripe: Stripe
  let isHovering: Bool
  /// Hairline along the top edge, marking where a repo section begins. Drawn
  /// here rather than as its own list row so the rule costs no extra height.
  var showsTopSeparator: Bool = false
  @Environment(\.pixelLength) private var pixelLength

  var body: some View {
    // The outer `.frame` is load-bearing: a `ZStack` sizes to its children, so
    // without it a stripe-only row would shrink to 3pt wide and center itself
    // in the row instead of hugging the leading edge.
    ZStack(alignment: .leading) {
      if isHovering {
        // Square and full-bleed so hover covers the whole row and reads as the
        // same shape as the selection fill beneath it.
        Color.primary.opacity(0.07)
      }
      if case .accent(let tint) = stripe {
        UnevenRoundedRectangle(cornerRadii: .init(bottomTrailing: 1.5, topTrailing: 1.5))
          .fill(tint?.color ?? Color.secondary.opacity(0.3))
          .frame(width: 3)
          .padding(.vertical, 4)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .overlay(alignment: .top) {
      if showsTopSeparator {
        Rectangle()
          .fill(Color(nsColor: .separatorColor))
          .frame(height: pixelLength)
      }
    }
  }
}

struct ResolvedRowDisplay: Equatable {
  enum Subtitle: Equatable {
    case none
    /// Standard per-repo subtitle. Rendered in the row's accent color.
    case plain(String)
    /// Main worktree: a neutral outline pill reading "Default"
    /// instead of accent-colored text — the repo accent lives on the stripe.
    case mainMarker
    /// Highlight-section subtitle: `repo · host · trail`. `repo` paints with
    /// `repoColor`, `trail` with the row's accent; `hostInfo` (when set) inserts
    /// `· host` plus a `wifi` glyph. `trail == nil` collapses to just the repo.
    case highlight(repo: String, repoColor: RepositoryColor?, trail: String?, hostInfo: String?)
  }

  let name: String
  let subtitle: Subtitle
  let accent: WorktreeAccent

  init(
    kind: SidebarItemFeature.State.Kind,
    branchName: String,
    worktreeName: String?,
    isMainWorktree: Bool,
    isPinned: Bool,
    hideSubtitle: Bool,
    hideSubtitleOnMatch: Bool,
    highlightSubtitle: SidebarHighlightRepoTag? = nil,
    customTitle: String? = nil,
    customTint: RepositoryColor? = nil
  ) {
    self.accent =
      if isMainWorktree { .main } else if isPinned { .pinned } else { .default }

    // User override (trimmed) takes precedence over derived names.
    let resolvedCustom = SidebarDisplayName.resolved(custom: customTitle, fallback: nil)
    let hasCustomTitle = resolvedCustom != nil

    if kind == .folder {
      self.name = resolvedCustom ?? branchName
      // Folder rows ARE the repo; a remote folder's `wifi` glyph rides the title
      // line (via `TitleView`), so there's no subtitle.
      self.subtitle = .none
      return
    }

    let resolvedWorktreeName = worktreeName ?? "Default"
    let effectiveWorktreeName = resolvedWorktreeName.isEmpty ? branchName : resolvedWorktreeName
    self.name = resolvedCustom ?? branchName

    let branchLastComponent = branchName.split(separator: "/").last.map(String.init) ?? branchName
    let isMatch = effectiveWorktreeName == branchLastComponent
    // Once a user types a custom title, they've lost the visual cue that the auto-derived name was
    // providing, so we always render the subtitle even when it would otherwise collapse on match.
    let shouldHideOnMatch = hideSubtitleOnMatch && !hasCustomTitle && isMatch

    if let highlightSubtitle {
      let trail: String?
      if shouldHideOnMatch {
        trail = nil
      } else if isMainWorktree {
        trail = "Default"
      } else if let worktreeName, !worktreeName.isEmpty {
        trail = worktreeName
      } else {
        trail = nil
      }
      self.subtitle = .highlight(
        repo: highlightSubtitle.repoName,
        repoColor: highlightSubtitle.repoColor,
        trail: trail,
        hostInfo: highlightSubtitle.hostInfo
      )
      return
    }

    if hideSubtitle || shouldHideOnMatch {
      self.subtitle = .none
    } else if isMainWorktree {
      self.subtitle = .mainMarker
    } else {
      self.subtitle = .plain(effectiveWorktreeName)
    }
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

private struct TitleView: View, Equatable {
  let name: String
  let subtitle: ResolvedRowDisplay.Subtitle
  let accent: WorktreeAccent
  /// User-supplied row tint. When set, paints the title; otherwise the title uses the default.
  let customTint: RepositoryColor?
  let isLifecycleBusy: Bool
  // `==` ignores @Environment; SwiftUI tracks env changes separately.
  @Environment(\.backgroundProminence) private var backgroundProminence
  @Environment(\.pixelLength) private var pixelLength

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.name == rhs.name
      && lhs.subtitle == rhs.subtitle
      && lhs.accent == rhs.accent
      && lhs.customTint == rhs.customTint
      && lhs.isLifecycleBusy == rhs.isLifecycleBusy
  }

  var body: some View {
    // Agent / shell work shows as the leading `SidebarWorkingSpinner` now; the
    // shimmer is left to the lifecycle transitions, which have no spinner.
    let isBusy = isLifecycleBusy
    let isEmphasized = backgroundProminence == .increased
    let accentStyle = accent.shapeStyle(emphasized: isEmphasized)
    VStack(alignment: .leading, spacing: 0) {
      let titleText = Text(name)
        .appFont(.body)
        .lineLimit(1)
      if let customTint, !isEmphasized {
        titleText.foregroundStyle(customTint.color).shimmer(isActive: isBusy)
      } else {
        titleText.shimmer(isActive: isBusy)
      }
      switch subtitle {
      case .none:
        EmptyView()
      case .plain(let text):
        Text(text)
          .appFont(.footnote)
          .foregroundStyle(accentStyle)
          .lineLimit(1)
      case .mainMarker:
        Text("Default")
          .appFont(.caption2)
          .foregroundStyle(.secondary)
          .padding(.horizontal, 5)
          .padding(.vertical, 1)
          .overlay {
            Capsule()
              .strokeBorder(Color(nsColor: .separatorColor), lineWidth: pixelLength)
          }
      case .highlight(let repo, let repoColor, let trail, let hostInfo):
        let repoStyle: AnyShapeStyle =
          isEmphasized
          ? AnyShapeStyle(.secondary)
          : repoColor.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.secondary)
        // `.layoutPriority(1)` on the repo / host makes the trail yield first under a narrow sidebar.
        HStack(spacing: 0) {
          Text(repo)
            .foregroundStyle(repoStyle)
            .lineLimit(1)
            .layoutPriority(1)
          if let hostInfo {
            Image(systemName: "wifi")
              .imageScale(.small)
              .foregroundStyle(.secondary)
              .help(hostInfo)
              .accessibilityLabel("Remote host \(hostInfo)")
              .padding(.leading, 3)
              .layoutPriority(1)
          }
          if let trail {
            Text(" · ")
              .foregroundStyle(.secondary)
              .lineLimit(1)
            Text(trail)
              .foregroundStyle(accentStyle)
              .lineLimit(1)
          }
        }
        .appFont(.footnote)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(trail.map { "\(repo), \($0)" } ?? repo)
      }
    }
  }
}

private struct IconView: View {
  let isFolder: Bool
  let isRemote: Bool
  let isMissing: Bool
  let isWorking: Bool
  let branchName: String
  let pullRequest: ForgePullRequest?
  let showsPullRequestInfo: Bool
  let lifecycle: SidebarItemFeature.State.Lifecycle

  var body: some View {
    let rowState = IconRowState(lifecycle)
    // The spinner stands in for the resting glyph only. A row mid-lifecycle or
    // with a missing working directory has something more urgent to show, and
    // keeps its own icon. Branching here rather than inside `IconContent` keeps
    // the spinner out of the equatable subtree, which never let its frames tick.
    if isWorking, rowState == .idle, !isMissing {
      SidebarWorkingSpinner()
        .frame(width: SidebarNestLayout.leadingSlotWidth, height: 16)
    } else {
      let display = WorktreePullRequestDisplay(
        worktreeName: branchName,
        pullRequest: showsPullRequestInfo ? pullRequest : nil,
      )
      IconContent(
        isFolder: isFolder,
        isRemote: isRemote,
        isMissing: isMissing,
        icon: SidebarPullRequestIcon.resolve(display.pullRequest),
        checkBadgeState: SidebarCheckBadgeState.resolve(display.pullRequest),
        rowState: rowState,
      )
      .equatable()
    }
  }
}

enum IconRowState: Equatable {
  case idle
  case pending
  case archiving
  case deleting

  init(_ lifecycle: SidebarItemFeature.State.Lifecycle) {
    switch lifecycle {
    case .idle: self = .idle
    case .pending: self = .pending
    case .archiving: self = .archiving
    case .deleting, .deletingScript: self = .deleting
    }
  }
}

private struct IconContent: View, Equatable {
  let isFolder: Bool
  let isRemote: Bool
  let isMissing: Bool
  let icon: SidebarPullRequestIcon
  let checkBadgeState: SidebarCheckBadgeState?
  let rowState: IconRowState
  // `==` ignores @Environment; SwiftUI tracks env changes separately.
  @Environment(\.backgroundProminence) private var backgroundProminence

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.isFolder == rhs.isFolder
      && lhs.isRemote == rhs.isRemote
      && lhs.isMissing == rhs.isMissing
      && lhs.icon == rhs.icon
      && lhs.checkBadgeState == rhs.checkBadgeState
      && lhs.rowState == rhs.rowState
  }

  private var isEmphasized: Bool {
    backgroundProminence == .increased
  }

  private var isSystemImage: Bool {
    rowState != .idle || isFolder || isMissing
  }

  private var folderIconName: String {
    if isMissing { return "exclamationmark.triangle.fill" }
    switch rowState {
    case .pending: return "truck.box.badge.clock"
    case .archiving: return "archivebox"
    case .deleting: return "trash"
    case .idle: return "folder"
    }
  }

  private var folderColor: AnyShapeStyle {
    guard !isEmphasized else { return AnyShapeStyle(.secondary) }
    if isMissing { return AnyShapeStyle(.orange) }
    switch rowState {
    case .pending: return AnyShapeStyle(.blue)
    case .archiving: return AnyShapeStyle(.orange)
    case .deleting: return AnyShapeStyle(.red)
    case .idle: return AnyShapeStyle(.secondary)
    }
  }

  private var accessibilityLabel: String? {
    if isMissing { return "Working directory missing" }
    switch rowState {
    case .pending: return "Creating"
    case .archiving: return "Archiving"
    case .deleting: return "Deleting"
    case .idle: return nil
    }
  }

  /// Single hover tooltip for the whole icon + badge composite. The PR/branch
  /// icon and the check badge are tiny, separate hover targets, so one `.help`
  /// on the composite surfaces both the pull request state and the check status
  /// together (e.g. "Pull request open · Checks passed"). Falls back to the
  /// folder / lifecycle label for the system-image variants; idle folders map
  /// to an empty string, which shows no tooltip.
  private var helpText: String {
    if isSystemImage { return accessibilityLabel ?? "" }
    guard let checkBadgeState else { return icon.statusDescription }
    return "\(icon.statusDescription) · \(checkBadgeState.statusDescription)"
  }

  var body: some View {
    Group {
      if isSystemImage {
        Image(systemName: folderIconName)
          .resizable()
          .aspectRatio(contentMode: .fit)
          .fontWeight(.semibold)
          .foregroundStyle(folderColor)
      } else {
        Image(icon.assetName)
          .renderingMode(.template)
          .resizable()
          .aspectRatio(contentMode: .fit)
          .foregroundStyle(isEmphasized ? AnyShapeStyle(.secondary) : icon.color)
      }
    }
    .frame(width: SidebarNestLayout.leadingSlotWidth, height: 16)
    .overlay(alignment: .bottomTrailing) {
      if let checkBadgeState, !isSystemImage {
        let badgeColor = AnyShapeStyle(checkBadgeState.color)
        let background = AnyShapeStyle(.windowBackground)
        Image(systemName: checkBadgeState.symbolName)
          .resizable()
          .aspectRatio(contentMode: .fit)
          .symbolVariant(.circle.fill)
          .symbolRenderingMode(.palette)
          .fontWeight(.black)
          .frame(width: 10, height: 10)
          .foregroundStyle(
            isEmphasized ? badgeColor : background,
            isEmphasized ? background : badgeColor,
          )
          .background(in: Circle())
          .accessibilityLabel(checkBadgeState.statusDescription)
          .offset(x: 2, y: 2)
      }
    }
    // Fades the glyph and its badge together. Sitting on the glyph alone, this
    // left the badge in the overlay at full strength over a 60% icon, so the
    // check circle outshouted the icon it annotates on every row. One
    // transparency layer for the composite also lets the badge's own circle
    // cover the glyph beneath it instead of letting it bleed through.
    .opacity(isEmphasized ? 1 : 0.75)
    .help(helpText)
    .accessibilityLabel(accessibilityLabel ?? "")
    .accessibilityHidden(accessibilityLabel == nil)
  }
}

private struct TrailingView: View {
  let store: StoreOf<SidebarItemFeature>
  let shortcutHint: String?
  let showsPullRequestInfo: Bool
  @Environment(CommandKeyObserver.self) private var commandKeyObserver: CommandKeyObserver?

  var body: some View {
    // Read here, not higher up: a modifier press re-runs only rows that have a shortcut.
    let visibleHint = shortcutHint.flatMap { commandKeyObserver?.visibleHint($0) }
    let hasHint = visibleHint != nil
    let display = WorktreePullRequestDisplay(
      worktreeName: store.branchName,
      pullRequest: showsPullRequestInfo ? store.pullRequest : nil,
    )
    let prText = display.pullRequestBadgeStyle?.text
    let agents = store.agents
    let scriptColors = store.runningScripts.map(\.tint)
    let showsNotificationIndicator = store.hasUnseenNotifications
    let showsDormantIndicator = store.allTabsDormant
    let notifications = Array(store.notifications)
    let added = store.addedLines ?? 0
    let removed = store.removedLines ?? 0
    let hasStats = added + removed > 0
    let hasStatus = !scriptColors.isEmpty || showsNotificationIndicator

    // Cross-fade via opacity so flipping ⌘ doesn't snap the row.
    ZStack(alignment: .trailing) {
      HStack(spacing: 6) {
        if store.kind == .folder, let host = store.host {
          Image(systemName: "wifi")
            .imageScale(.small)
            .appFont(.subheadline)
            .foregroundStyle(.secondary)
            .help(host.displayAuthority)
            .accessibilityLabel("Remote host \(host.displayAuthority)")
        }
        if showsDormantIndicator {
          SidebarDormantIndicator()
        }
        if hasStats {
          DiffStatsContent(addedLines: added, removedLines: removed)
            .equatable()
        }
        if let prText {
          PullRequestBadgeContent(text: prText)
            .equatable()
        }
        if !agents.isEmpty {
          RunningAgentsBadgeContent(agents: agents)
            .equatable()
        }
        if hasStatus {
          StatusIndicator(
            runningScriptColors: scriptColors,
            showsNotificationIndicator: showsNotificationIndicator,
            notifications: notifications,
          )
          .equatable()
        }
      }
      // Title takes the squeeze under narrow widths, not the counters.
      .fixedSize(horizontal: true, vertical: false)
      .opacity(hasHint ? 0 : 1)
      .allowsHitTesting(!hasHint)

      Text(visibleHint ?? "")
        .appFont(.caption)
        .foregroundStyle(.secondary)
        .opacity(hasHint ? 1 : 0)
    }
    .animation(.easeInOut(duration: 0.15), value: hasHint)
  }
}

/// Sleep marker shown when every tab in the worktree is hibernated. Clears via
/// the normal row projection once any tab wakes.
private struct SidebarDormantIndicator: View, Equatable {
  var body: some View {
    // The zzz glyph draws thinner than its neighbors at regular weight and its
    // descending tail skews the optical center; compensate to match the wifi glyph.
    Image(systemName: "zzz")
      .imageScale(.small)
      .appFont(.subheadline, weight: .semibold)
      .offset(y: 0.5)
      .foregroundStyle(.secondary)
      .help("Hibernated to save resources. Select to reconnect.")
      .accessibilityLabel("Hibernated")
  }
}

private struct PullRequestBadgeContent: View, Equatable {
  let text: String

  var body: some View {
    Text(text)
      .appFont(.caption)
      .foregroundStyle(.secondary)
      .transition(.blurReplace)
  }
}

private struct RunningAgentsBadgeContent: View, Equatable {
  let agents: [AgentPresenceFeature.AgentInstance]

  var body: some View {
    AgentAvatarGroupView(instances: agents, size: 16)
  }
}

private struct DiffStatsContent: View, Equatable {
  let addedLines: Int
  let removedLines: Int
  // `==` ignores @Environment; SwiftUI tracks env changes separately.
  @Environment(\.backgroundProminence) private var backgroundProminence

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.addedLines == rhs.addedLines && lhs.removedLines == rhs.removedLines
  }

  var body: some View {
    let isEmphasized = backgroundProminence == .increased
    HStack(spacing: 2) {
      Text("+\(addedLines)")
        .foregroundStyle(isEmphasized ? AnyShapeStyle(.secondary) : AnyShapeStyle(.green))
      Text("-\(removedLines)")
        .foregroundStyle(isEmphasized ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
    }
    .appFont(.caption)
    .monospacedDigit()
    .transition(.blurReplace)
  }
}

private struct StatusIndicator: View, Equatable {
  let runningScriptColors: [RepositoryColor]
  let showsNotificationIndicator: Bool
  let notifications: [WorktreeTerminalNotification]
  // `==` ignores @Environment; SwiftUI tracks env changes separately.
  @Environment(\.backgroundProminence) private var backgroundProminence
  @Environment(\.focusNotificationAction) private var focusNotificationAction: (WorktreeTerminalNotification) -> Void

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.runningScriptColors == rhs.runningScriptColors
      && lhs.showsNotificationIndicator == rhs.showsNotificationIndicator
      && lhs.notifications == rhs.notifications
  }

  var body: some View {
    let isEmphasized = backgroundProminence == .increased
    let isRunning = !runningScriptColors.isEmpty
    if isRunning || showsNotificationIndicator {
      ZStack {
        if isRunning {
          SidebarPingMultiColorDot(
            colors: runningScriptColors,
            isEmphasized: isEmphasized,
            size: 6,
            showsSolidCenter: !showsNotificationIndicator
          )
        }
        if showsNotificationIndicator {
          NotificationPopoverButton(notifications: notifications) {
            Circle()
              .fill(.orange)
              .frame(width: 6, height: 6)
              .accessibilityLabel("Unread notifications")
          }
          .zIndex(1)
        }
      }
      .transition(.blurReplace)
    }
  }
}

private nonisolated let notificationEnvironmentLogger = SupaLogger("Notifications")

extension EnvironmentValues {
  @Entry var focusNotificationAction: (WorktreeTerminalNotification) -> Void = { _ in
    notificationEnvironmentLogger.warning("focusNotificationAction called but was never set in the environment.")
  }

  /// Set on a section whose single row opens a new repository, so the row draws
  /// the inter-repo rule that a git repo's header row draws for itself. Only
  /// ever set on one-row sections — on a multi-row section every row would
  /// draw it.
  @Entry var sidebarRowTopSeparator: Bool = false
}
