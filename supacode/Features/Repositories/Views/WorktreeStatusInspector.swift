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

  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    Group {
      switch pane {
      case .git:
        WorktreeGitInspectorView(
          pullRequest: pullRequest,
          isFolder: isFolder,
          isCheckingPullRequest: isCheckingPullRequest,
          capabilities: capabilities,
          onPullRequestAction: onPullRequestAction
        )
      case .files:
        WorktreeFilesInspectorView(
          store: repositoriesStore.scope(state: \.fileExplorer, action: \.fileExplorer),
          fileOpenActions: fileOpenActions,
          resolvedOpenAction: resolvedOpenAction,
          onOpenFile: onOpenFile,
          onActivateFile: onActivateFile
        )
      }
    }
    // The panes are Forms of implicit-font labels (LabeledContent, checks,
    // actions); raise the base font so they scale like the explicit chrome.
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

// MARK: - Git / Pull request pane

/// Inspector pane mirroring the pull-request popover, re-laid out as a grouped
/// `Form` so it reads cleanly in a narrow inspector column.
struct WorktreeGitInspectorView: View {
  let pullRequest: ForgePullRequest?
  let isFolder: Bool
  let isCheckingPullRequest: Bool
  let capabilities: ForgeCapabilities
  let onPullRequestAction: (RepositoriesFeature.PullRequestAction) -> Void

  var body: some View {
    Group {
      if !isFolder, let pullRequest {
        GitInspectorContent(
          pullRequest: pullRequest,
          capabilities: capabilities,
          onPullRequestAction: onPullRequestAction
        )
      } else {
        Color.clear
      }
    }
    // The header bar sits only over the pull-request content, so the form scrolls
    // under it for the native top blur; the empty/checking states reserve no bar.
    .safeAreaBar(edge: .top) {
      if !isFolder, let pullRequest {
        GitInspectorHeader(pullRequest: pullRequest, vocabulary: capabilities.vocabulary)
      }
    }
    // Empty states as a background so they fill the whole pane (past the safe
    // area) instead of being offset by the reserved bar.
    .background {
      GitInspectorEmptyState(
        isFolder: isFolder,
        hasPullRequest: pullRequest != nil,
        isCheckingPullRequest: isCheckingPullRequest,
        vocabulary: capabilities.vocabulary
      )
    }
  }
}

/// The git pane's empty and loading states, rendered behind the content so they
/// center in the whole pane. Renders nothing once there's a pull request.
private struct GitInspectorEmptyState: View {
  let isFolder: Bool
  let hasPullRequest: Bool
  let isCheckingPullRequest: Bool
  let vocabulary: ForgeVocabulary

  var body: some View {
    if isFolder {
      ContentUnavailableView(
        "Not a Git Repository",
        systemImage: "folder",
        description: Text("This folder isn't a git repository.")
      )
    } else if !hasPullRequest {
      if isCheckingPullRequest {
        VStack(spacing: 10) {
          ProgressView()
          Text("Checking for pull request…")
            .foregroundStyle(.secondary)
        }
      } else {
        ContentUnavailableView(
          "No \(vocabulary.noun)",
          systemImage: "arrow.trianglehead.branch",
          description: Text("This worktree has no open \(vocabulary.noun.lowercased()).")
        )
      }
    }
  }
}

/// Pull-request pane header, shown only over the pull-request content. The Open
/// in Browser affordance appears when the pull request has a URL.
private struct GitInspectorHeader: View {
  let pullRequest: ForgePullRequest
  let vocabulary: ForgeVocabulary
  @Environment(\.openURL) private var openURL

  var body: some View {
    HStack {
      Text(vocabulary.noun)
        .appFont(.headline)
      Spacer()
      if let url = URL(string: pullRequest.url) {
        Button {
          openURL(url)
        } label: {
          Text("Open in Browser \u{2197}")
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.horizontal)
    .padding(.vertical)
  }
}

private struct GitInspectorContent: View {
  let pullRequest: ForgePullRequest
  let capabilities: ForgeCapabilities
  let onPullRequestAction: (RepositoriesFeature.PullRequestAction) -> Void

  var body: some View {
    let checks = pullRequest.statusCheckRollup?.checks ?? []
    let breakdown = PullRequestCheckBreakdown(checks: checks)
    let sortedChecks = Self.sortedChecks(checks)
    let readiness = PullRequestMergeReadiness(pullRequest: pullRequest)
    let mergeQueueStatus = PullRequestMergeQueueStatus(pullRequest: pullRequest)
    let badge = PullRequestBadgeStyle.style(
      state: pullRequest.state,
      number: pullRequest.number,
      isQueued: mergeQueueStatus != nil,
      numberSigil: pullRequest.numberSigil
    )

    Form {
      Section {
        LabeledContent("Author", value: pullRequest.authorLogin ?? "Someone")
        LabeledContent("Commits", value: (pullRequest.commitsCount ?? 0).formatted())
        if let additions = pullRequest.additions, let deletions = pullRequest.deletions {
          LabeledContent("Changes") {
            HStack(spacing: 6) {
              Text("+\(additions.formatted())").foregroundStyle(.green)
              Text("-\(deletions.formatted())").foregroundStyle(.red)
            }
          }
        }
        if readiness.isConflicting {
          Label {
            Text("Merge Conflicts")
          } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
              .foregroundStyle(.red)
          }
        }
      } header: {
        VStack(alignment: .leading, spacing: 6) {
          if let badge {
            PullRequestBadgeView(
              text: pullRequest.isDraft ? "DRAFT" : badge.text,
              color: badge.color)
          }
          Text(pullRequest.title)
            .appFont(.headline)
            .textSelection(.enabled)
          Text(
            "`\(pullRequest.baseRefName ?? "base")` ← `\(pullRequest.headRefName ?? "branch")`"
          )
          .appFont(.subheadline)
          .monospaced()
          .foregroundStyle(.secondary)
        }
        .textCase(nil)
        .padding(.top, 10)
        .padding(.bottom, 6)
      }

      if let mergeQueueStatus {
        Section {
          PullRequestMergeQueueRow(status: mergeQueueStatus)
        }
      }

      PullRequestActionsSection(
        pullRequest: pullRequest,
        breakdown: breakdown,
        capabilities: capabilities,
        onPullRequestAction: onPullRequestAction
      )

      if breakdown.total > 0 {
        Section("Checks") {
          HStack(spacing: 8) {
            PullRequestChecksRingView(breakdown: breakdown)
            Text(breakdown.summaryText)
              .foregroundStyle(.secondary)
              .appFont(.callout)
          }
          ForEach(sortedChecks, id: \.self) { check in
            CheckRow(check: check)
          }
        }
      }
    }
    .formStyle(.grouped)
    // Let the window's terminal background (set in WindowChromeApplier) show through.
    .scrollContentBackground(.hidden)
    .scrollEdgeEffectStyle(.soft, for: .all)
  }

  private static func sortedChecks(_ checks: [ForgePullRequestStatusCheck])
    -> [ForgePullRequestStatusCheck]
  {
    checks.sorted {
      let left = sortRank(for: $0.checkState)
      let right = sortRank(for: $1.checkState)
      if left == right {
        return $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
      }
      return left < right
    }
  }

  private static func sortRank(for state: ForgePullRequestCheckState) -> Int {
    switch state {
    case .failure: 0
    case .inProgress: 1
    case .expected: 2
    case .skipped: 3
    case .success: 4
    }
  }
}

/// Pull-request actions gated the same way as the command palette (mark ready
/// for drafts, merge when ready, CI helpers when failing, close while open).
private struct PullRequestActionsSection: View {
  let pullRequest: ForgePullRequest
  let breakdown: PullRequestCheckBreakdown
  let capabilities: ForgeCapabilities
  let onPullRequestAction: (RepositoriesFeature.PullRequestAction) -> Void

  var body: some View {
    let vocabulary = capabilities.vocabulary
    let isOpen = pullRequest.state == .open
    let isDraft = pullRequest.isDraft
    // Permissive on purpose: merge stays offered while mergeability is still
    // computing; only a confirmed block hides it.
    let canMerge = isOpen && !isDraft && PullRequestMergeReadiness(pullRequest: pullRequest).blockingReason == nil
    let hasFailingChecks = breakdown.failed > 0
    let checks = pullRequest.statusCheckRollup?.checks ?? []
    let hasFailingCheckWithDetails = checks.contains { $0.checkState == .failure && $0.detailsUrl != nil }

    if isOpen {
      Section("Actions") {
        if canMerge {
          PullRequestActionRow(
            title: "Merge \(vocabulary.noun)", icon: .asset(SidebarPullRequestIcon.merged.assetName)
          ) {
            onPullRequestAction(.merge)
          }
        }
        if isDraft, capabilities.canMarkReady {
          PullRequestActionRow(title: "Mark Ready for Review", icon: .asset(SidebarPullRequestIcon.open.assetName)) {
            onPullRequestAction(.markReadyForReview)
          }
        }
        if hasFailingChecks {
          if hasFailingCheckWithDetails {
            PullRequestActionRow(title: "Copy Failing Job URL", icon: .symbol("link")) {
              onPullRequestAction(.copyFailingJobURL)
            }
          }
          if capabilities.canCopyCIFailureLogs {
            PullRequestActionRow(title: "Copy CI Failure Logs", icon: .symbol("doc.on.clipboard")) {
              onPullRequestAction(.copyCiFailureLogs)
            }
          }
          if capabilities.canRerunChecks {
            PullRequestActionRow(title: "Re-run Failed Jobs", icon: .symbol("arrow.clockwise")) {
              onPullRequestAction(.rerunFailedJobs)
            }
          }
          if hasFailingCheckWithDetails {
            PullRequestActionRow(title: "Open Failing Check Details", icon: .symbol("arrow.up.right.square")) {
              onPullRequestAction(.openFailingCheckDetails)
            }
          }
        }
        PullRequestActionRow(
          title: "Close \(vocabulary.noun)",
          icon: .asset(SidebarPullRequestIcon.closed.assetName),
          isDestructive: true
        ) {
          onPullRequestAction(.close)
        }
      }
    }
  }
}

/// A pull-request action form row. Uses the app's git marks for lifecycle
/// actions (merge / close / ready) and SF Symbols for the CI helpers.
private struct PullRequestActionRow: View {
  enum Icon {
    case symbol(String)
    case asset(String)
  }

  let title: String
  let icon: Icon
  var isDestructive = false
  let action: () -> Void

  var body: some View {
    Button(role: isDestructive ? .destructive : nil, action: action) {
      Label {
        Text(title)
      } icon: {
        switch icon {
        case .symbol(let name):
          Image(systemName: name)
        case .asset(let name):
          Image(name)
            .renderingMode(.template)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: 14, height: 14)
        }
      }
      .foregroundStyle(isDestructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
      .contentShape(.rect)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .buttonStyle(.plain)
    .help(title)
  }
}

private struct CheckRow: View {
  let check: ForgePullRequestStatusCheck
  @Environment(\.openURL) private var openURL

  var body: some View {
    let style = PullRequestCheckStatusStyle(state: check.checkState)
    let url = check.detailsUrl.flatMap(URL.init(string:))
    if let url {
      Button {
        openURL(url)
      } label: {
        CheckRowLabel(check: check, style: style)
          .contentShape(.rect)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .buttonStyle(.plain)
      .help("Open check details on GitHub.")
    } else {
      CheckRowLabel(check: check, style: style)
    }
  }
}

private struct CheckRowLabel: View {
  let check: ForgePullRequestStatusCheck
  let style: PullRequestCheckStatusStyle

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: style.symbol)
        .foregroundStyle(style.color)
        .accessibilityHidden(true)
      Text(check.displayName)
        .lineLimit(1)
      Spacer()
      Text(style.label)
        .appFont(.caption)
        .foregroundStyle(.secondary)
    }
  }
}

private struct PullRequestMergeQueueRow: View {
  let status: PullRequestMergeQueueStatus

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 6) {
        Image("git-merge-queue")
          .renderingMode(.template)
          .resizable()
          .aspectRatio(contentMode: .fit)
          .frame(width: 14, height: 14)
          .foregroundStyle(.pullRequestQueued)
          .accessibilityHidden(true)
        Text(status.summary)
      }
      if let detail = status.detail {
        Text(detail)
          .appFont(.caption)
          .foregroundStyle(.secondary)
      }
    }
    .accessibilityElement(children: .combine)
  }
}
