import AppKit
import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// Single inspector column whose content switches on the active pane.
struct WorktreeStatusInspectorContainer: View {
  let pane: WorktreeInspectorPane
  let isFolder: Bool
  let isCheckingPullRequest: Bool
  let pullRequest: ForgePullRequest?
  let repositoriesStore: StoreOf<RepositoriesFeature>
  let capabilities: ForgeCapabilities
  let terminalManager: WorktreeTerminalManager
  let fileOpenActions: [OpenWorktreeAction]
  let resolvedOpenAction: OpenWorktreeAction?
  let onPullRequestAction: (RepositoriesFeature.PullRequestAction) -> Void
  let onOpenFile: (URL, OpenWorktreeAction?) -> Void
  let onActivateFile: (URL) -> Void
  /// Opens Settings > Git Hosting. Without it the pane offers no way there.
  var onOpenForgeSettings: (() -> Void)?

  @Shared(.settingsFile) private var settingsFile
  @Environment(\.kitTheme) private var theme

  var body: some View {
    Group {
      switch pane {
      case .git:
        WorktreeGitInspectorView(
          pullRequest: pullRequest,
          isFolder: isFolder,
          isCheckingPullRequest: isCheckingPullRequest,
          capabilities: capabilities,
          repositoriesStore: repositoriesStore,
          openShortcut: AppShortcuts.openPullRequest.effective(from: settingsFile.global.shortcutOverrides)?.display,
          onPullRequestAction: onPullRequestAction,
          onOpenForgeSettings: onOpenForgeSettings
        )
      case .files:
        WorktreeFilesInspectorView(
          store: repositoriesStore.scope(state: \.fileExplorer, action: \.fileExplorer),
          fileOpenActions: fileOpenActions,
          resolvedOpenAction: resolvedOpenAction,
          onOpenFile: onOpenFile,
          onActivateFile: onActivateFile,
          onFocusTerminal: { [terminalManager, repositoriesStore] in
            guard let selected = repositoriesStore.selectedWorktreeID else { return }
            terminalManager.hostIfExists(for: selected)?.focusSelectedTab()
          },
          agentForPath: { [terminalManager, repositoriesStore] in
            AgentPath.target(in: repositoriesStore, terminals: terminalManager)
          },
          onSendPath: { [terminalManager, repositoriesStore] in
            AgentPath.send($0, to: $1, in: repositoriesStore, terminals: terminalManager)
          }
        )
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .kitPanel(isFocused: pane == .files && repositoriesStore.fileExplorer.listHasFocus)
    .padding([.trailing, .bottom], 6)
    .background(theme.frame)
    // The files pane has labels without a font of their own; raise the base
    // font so they scale like the explicit chrome.
    .appChromeBaseFont(settingsFile.global.chromeTextSize)
    .inspectorForcedAppearance(terminalManager.surfaceBackgroundColorScheme())
  }
}

/// Forces the inspector subtree to the terminal background's appearance so its
/// cards and controls match the chrome, not the app appearance. Set on the host
/// of `.background` to preserve the SwiftUI environment (no re-hosting).
private struct InspectorForcedAppearance: NSViewRepresentable {
  let colorScheme: ColorScheme

  func makeNSView(context: Context) -> NSView { NSView() }

  func updateNSView(_ nsView: NSView, context: Context) {
    let name: NSAppearance.Name = colorScheme == .dark ? .darkAqua : .aqua
    guard nsView.superview?.appearance?.name != name else { return }
    nsView.superview?.appearance = NSAppearance(named: name)
  }
}

extension View {
  fileprivate func inspectorForcedAppearance(_ colorScheme: ColorScheme) -> some View {
    background(InspectorForcedAppearance(colorScheme: colorScheme))
  }
}

// MARK: - Pull request pane

/// The pull request of the selected worktree: what state it is in, whether it can be merged and what is in the way.
struct WorktreeGitInspectorView: View {
  let pullRequest: ForgePullRequest?
  let isFolder: Bool
  let isCheckingPullRequest: Bool
  let capabilities: ForgeCapabilities
  let repositoriesStore: StoreOf<RepositoriesFeature>
  let openShortcut: String?
  let onPullRequestAction: (RepositoriesFeature.PullRequestAction) -> Void
  let onOpenForgeSettings: (() -> Void)?
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics

  var body: some View {
    let row = repositoriesStore.selectedWorktreeSlice
    if isFolder {
      KitEmptyState("Not a Git repository", text: "This folder has no branches and no pull requests.", icon: .folder)
    } else if let pullRequest {
      let verdict = PullRequestVerdict(pullRequest: pullRequest, now: .now)
      VStack(spacing: 0) {
        header(pullRequest, worktreeID: row?.id)
        ScrollView {
          VStack(alignment: .leading, spacing: metrics.space4) {
            PullRequestAbout(pullRequest: pullRequest)
            PullRequestVerdictBox(
              verdict: verdict, failureActions: failureActions(pullRequest), onPullRequestAction: onPullRequestAction)
            if pullRequest.state == .open, let checks = pullRequest.statusCheckRollup?.checks, !checks.isEmpty {
              PullRequestChecks(checks: checks, pullRequestURL: pullRequest.url)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.top, metrics.space1)
          .padding([.horizontal, .bottom], metrics.scaled(14))
        }
        .kitScrollLine()
        footer(pullRequest, canMerge: verdict.canMerge)
      }
      .kitFont(.body)
      .foregroundStyle(theme.text)
    } else {
      PullRequestEmptyPane(
        noun: capabilities.vocabulary.noun.lowercased(),
        worktreeID: row?.id,
        isRemote: row.flatMap { repositoriesStore.repositories[id: $0.repositoryID]?.host } != nil,
        isDisabled: repositoriesStore.githubIntegrationAvailability == .disabled,
        isChecking: isCheckingPullRequest || repositoriesStore.githubIntegrationAvailability == .checking,
        checkAgain: checkAgain,
        openRepositorySettings: {
          if let row { repositoriesStore.send(.openRepositorySettings(row.repositoryID)) }
        },
        onOpenForgeSettings: onOpenForgeSettings
      )
    }
  }

  private func header(_ pullRequest: ForgePullRequest, worktreeID: Worktree.ID?) -> some View {
    HStack(spacing: metrics.scaled(7)) {
      KitIcon(pullRequest.state == .merged ? .merge : .pull).foregroundStyle(theme.text2)
      Text(stateTitle(pullRequest)).kitFont(.body, weight: .semibold).lineLimit(1)
      KitPullRequestNumber(pullRequest.number, sigil: pullRequest.numberSigil)
      Spacer(minLength: 0)
      HStack(spacing: metrics.scaled(7)) {
        PullRequestRefreshButton(worktreeID: worktreeID, checkAgain: checkAgain)
        KitToolButton(.external, label: "Open in Browser", key: openShortcut) { onPullRequestAction(.openOnGithub) }
        InspectorCloseRoom()
      }
    }
    .padding(.leading, metrics.scaled(14))
    .padding(.trailing, metrics.scaled(7))
    .frame(height: metrics.scaled(40))
  }

  private func stateTitle(_ pullRequest: ForgePullRequest) -> String {
    if pullRequest.state == .open, pullRequest.isDraft { return "Draft" }
    if PullRequestMergeQueueStatus(pullRequest: pullRequest) != nil { return "In merge queue" }
    return pullRequest.state.displayLabel.capitalized
  }

  private func failureActions(_ pullRequest: ForgePullRequest) -> [RepositoriesFeature.PullRequestAction] {
    let checks = pullRequest.statusCheckRollup?.checks ?? []
    guard pullRequest.state == .open, checks.contains(where: { $0.checkState == .failure }) else { return [] }
    return (capabilities.canCopyCIFailureLogs ? [.copyCiFailureLogs] : [])
      + (capabilities.canRerunChecks ? [.rerunFailedJobs] : [])
  }

  @ViewBuilder private func footer(_ pullRequest: ForgePullRequest, canMerge: Bool) -> some View {
    switch pullRequest.state {
    case .open:
      footerBar {
        if pullRequest.isDraft {
          if capabilities.canMarkReady {
            KitButton("Mark as Ready", help: "Mark as ready for review") { onPullRequestAction(.markReadyForReview) }
          }
        } else if PullRequestMergeQueueStatus(pullRequest: pullRequest) == nil {
          KitButton(
            "Merge…", kind: canMerge ? .primary : .regular,
            help: canMerge ? "Merge, asks first" : "Merge: see above what blocks it"
          ) { onPullRequestAction(.merge) }
          .disabled(!canMerge)
        }
        Spacer(minLength: metrics.space2)
        KitButton("Close…", kind: .plain, help: "Close without merging, asks first") { onPullRequestAction(.close) }
      }
    case .merged:
      if let row = repositoriesStore.selectedWorktreeSlice, !row.isMainWorktree {
        footerBar {
          KitButton("Archive Worktree…", icon: .archive) {
            repositoriesStore.send(.requestArchiveWorktree(row.id, row.repositoryID))
          }
          Spacer(minLength: 0)
        }
      }
    case .closed, .unknown:
      EmptyView()
    }
  }

  private func footerBar(@ViewBuilder content: () -> some View) -> some View {
    HStack(spacing: 0) { content() }
      .padding(.vertical, metrics.scaled(9))
      .padding(.leading, metrics.scaled(14))
      .padding(.trailing, metrics.space2)
      .overlay(alignment: .top) { theme.line.frame(height: 1) }
  }

  private func checkAgain() {
    let state = repositoriesStore.state
    guard let row = state.selectedWorktreeSlice, let repository = state.repositories[id: row.repositoryID] else {
      return
    }
    if state.githubIntegrationAvailability == .unavailable {
      repositoriesStore.send(.refreshGithubIntegrationAvailability)
    }
    repositoriesStore.send(
      .worktreeInfoEvent(
        .repositoryPullRequestRefresh(
          repositoryRootURL: repository.rootURL, worktreeIDs: repository.worktrees.map(\.id), trigger: .manual)))
  }
}

/// Reads the time of the last look, so that a look in the background redraws this button and not the pane.
private struct PullRequestRefreshButton: View {
  let worktreeID: Worktree.ID?
  let checkAgain: () -> Void
  @SharedReader(.pullRequestLookups) private var lookups
  @State private var now = Date.now

  var body: some View {
    let last = worktreeID.flatMap { lookups[$0]?.succeededAt }
    KitToolButton(
      .refresh,
      label: "Check again" + (last.map { ", last checked \(PullRequestLookup.ago($0, now: now))" } ?? ""),
      action: checkAgain
    )
    // The age is read off when the pointer comes, so nothing has to tick.
    .onHover { if $0 { now = .now } }
  }
}

private struct PullRequestEmptyPane: View {
  let noun: String
  let worktreeID: Worktree.ID?
  let isRemote: Bool
  let isDisabled: Bool
  let isChecking: Bool
  let checkAgain: () -> Void
  let openRepositorySettings: () -> Void
  let onOpenForgeSettings: (() -> Void)?
  @SharedReader(.pullRequestLookups) private var lookups
  @State private var wasAsked = false

  var body: some View {
    // Asked for by hand, a look shows "Checking" again.
    let lookup = wasAsked && isChecking ? nil : worktreeID.flatMap { lookups[$0] }
    let page = PullRequestEmptyPage(
      noun: noun, isRemote: isRemote, isDisabled: isDisabled, isChecking: isChecking, lookup: lookup, now: .now)
    KitEmptyState(page.title, text: page.text, icon: page.isWarning ? .warning : .pull) {
      ForEach(page.actions, id: \.self) { button($0) }
    }
    .onChange(of: isChecking) { if !isChecking { wasAsked = false } }
  }

  @ViewBuilder private func button(_ action: PullRequestEmptyPage.Action) -> some View {
    switch action {
    case .checkAgain: KitButton("Check Again", icon: .refresh, action: ask)
    case .tryAgain: KitButton("Try Again", action: ask)
    case .signIn:
      if let onOpenForgeSettings {
        KitButton("Sign In…", kind: .primary, help: "Open the Git Hosting settings", action: onOpenForgeSettings)
      }
    case .repositorySettings:
      KitButton("Settings…", help: "Open this repository's settings", action: openRepositorySettings)
    case .settings:
      if let onOpenForgeSettings {
        KitButton("Settings…", help: "Open the Git Hosting settings", action: onOpenForgeSettings)
      }
    }
  }

  private func ask() {
    wasAsked = true
    checkAgain()
  }
}

private struct PullRequestAbout: View {
  let pullRequest: ForgePullRequest
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics

  var body: some View {
    VStack(alignment: .leading, spacing: metrics.scaled(5)) {
      Text(pullRequest.title).kitFont(.large, weight: .semibold).textSelection(.enabled)
      HStack(spacing: metrics.space2) {
        if let branch = pullRequest.headRefName { KitName(branch) }
        if let base = pullRequest.baseRefName {
          Text("into \(base)").foregroundStyle(theme.text2).lineLimit(1).layoutPriority(1)
        }
      }
      if let added = pullRequest.additions, let removed = pullRequest.deletions {
        KitLineCounts(added: added, removed: removed)
      }
    }
  }
}

private struct PullRequestVerdictBox: View {
  let verdict: PullRequestVerdict
  let failureActions: [RepositoriesFeature.PullRequestAction]
  let onPullRequestAction: (RepositoriesFeature.PullRequestAction) -> Void
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics

  var body: some View {
    VStack(alignment: .leading, spacing: metrics.scaled(7)) {
      Text(verdict.title).kitFont(.large, weight: .semibold)
      ForEach(verdict.lines, id: \.text) { line in
        HStack(alignment: .top, spacing: metrics.space2) {
          if let mark = line.mark { KitMarkView(mark) }
          Text(line.text)
            .foregroundStyle(line.mark == nil ? theme.text2 : theme.text)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
      }
      if !failureActions.isEmpty {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: metrics.scaled(6)) { buttons }
          VStack(alignment: .leading, spacing: metrics.scaled(6)) { buttons }
        }
        .padding(.top, metrics.scaled(5))
      }
    }
    .padding(.top, metrics.scaled(11))
    .padding([.horizontal, .bottom], metrics.space3)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(theme.hover, in: .rect(cornerRadius: KitMetrics.controlRadius))
  }

  @ViewBuilder private var buttons: some View {
    if failureActions.contains(.copyCiFailureLogs) {
      KitButton("Copy Failure Log", icon: .copy) { onPullRequestAction(.copyCiFailureLogs) }
    }
    if failureActions.contains(.rerunFailedJobs) {
      KitButton("Run Again", icon: .refresh, help: "Run the failed checks again") {
        onPullRequestAction(.rerunFailedJobs)
      }
    }
  }
}

/// Every check that did not pass, and one line for those that did.
private struct PullRequestChecks: View {
  let checks: [ForgePullRequestStatusCheck]
  let pullRequestURL: String
  /// The pull request whose passed checks are open, so that another one starts closed.
  @State private var expandedURL: String?
  @Environment(\.kitMetrics) private var metrics

  var body: some View {
    let passed = checks.filter { $0.checkState == .success }
    let isExpanded = expandedURL == pullRequestURL
    VStack(alignment: .leading, spacing: 0) {
      KitHeading("Checks", count: checks.count, isOpaque: false)
      rows(checks.filter { $0.checkState != .success })
      if !passed.isEmpty {
        Button {
          expandedURL = isExpanded ? nil : pullRequestURL
        } label: {
          KitRow(
            .text("\(passed.count) passed"), mark: .icon(isExpanded ? .down : .right), height: metrics.scaled(25))
        }
        .buttonStyle(.plain)
        .help(isExpanded ? "Hide the passed checks" : "Show the passed checks")
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        if isExpanded { rows(passed) }
      }
    }
    .padding(.horizontal, -metrics.space2)
  }

  private func rows(_ checks: [ForgePullRequestStatusCheck]) -> some View {
    // Two runs of one check can be equal in every field.
    ForEach(Array(Self.sorted(checks).enumerated()), id: \.offset) { PullRequestCheckRow(check: $0.element) }
  }

  private static func sorted(_ checks: [ForgePullRequestStatusCheck]) -> [ForgePullRequestStatusCheck] {
    checks.sorted {
      let (left, right) = (rank($0.checkState), rank($1.checkState))
      return left == right
        ? $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending : left < right
    }
  }

  private static func rank(_ state: ForgePullRequestCheckState) -> Int {
    switch state {
    case .failure: 0
    case .inProgress: 1
    case .expected: 2
    case .skipped: 3
    case .success: 4
    }
  }
}

private struct PullRequestCheckRow: View {
  let check: ForgePullRequestStatusCheck
  @Environment(\.openURL) private var openURL
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics

  var body: some View {
    if let url = check.detailsUrl.flatMap(URL.init(string:)) {
      Button {
        openURL(url)
      } label: {
        row
      }
      .buttonStyle(.plain)
      .help("Open \(check.displayName) in the browser")
    } else {
      row.help(check.displayName)
    }
  }

  private var row: some View {
    KitRow(.text(check.displayName), mark: look.mark, height: metrics.scaled(25)) {
      HStack(spacing: metrics.scaled(7)) {
        Text(look.word)
        Text(check.duration(now: .now) ?? "").kitFont(.mono)
          .frame(minWidth: metrics.scaled(42), alignment: .trailing)
      }
      .foregroundStyle(theme.text2)
      .lineLimit(1)
      .fixedSize()
    }
  }

  private var look: (mark: KitMark, word: String) {
    switch check.checkState {
    case .failure: (.status(.failed), "Failed")
    case .inProgress: (.status(.working), "Running")
    case .expected: (.icon(.clock), "Expected")
    case .skipped: (.icon(.minus), "Skipped")
    case .success: (.icon(.check), "Passed")
    }
  }
}
