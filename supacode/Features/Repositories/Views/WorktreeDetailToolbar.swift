import ComposableArchitecture
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

extension WorktreeDetailView {
  // Folders have no git remote, so the pull request is scoped to `.git`: a folder with one cannot be written down.
  enum ToolbarKind {
    case git(pullRequest: ForgePullRequest?)
    case folder
  }

  struct WorktreeDetailToolbar: ToolbarContent {
    let store: StoreOf<AppFeature>
    let terminalManager: WorktreeTerminalManager
    let repositoriesStore: StoreOf<RepositoriesFeature>
    /// Terminal-derived, for the full screen toolbar, which ignores `window.appearance`.
    let scheme: ColorScheme
    let showsToolbarPlaceholder: Bool
    /// The selected worktree is being created or deleted; its name and state show already.
    let showsLoadingWorktree: Bool
    let hasActiveWorktree: Bool
    let selectedWorktree: Worktree?
    let selectedRow: SelectedWorktreeSlice?
    let repositories: RepositoriesFeature.State
    let inspectorPane: WorktreeInspectorPane
    let inspectorPresented: Bool
    var room: ToolbarRoom?

    var body: some ToolbarContent {
      if let selectedRow, hasActiveWorktree || showsLoadingWorktree || showsMissingWorktree {
        // One item for every state, so a worktree that is created or goes missing does not swap the toolbar.
        ToolbarItem(placement: .navigation) {
          WorktreeToolbarLeadingView(
            store: store,
            repositoriesStore: repositoriesStore,
            title: WorktreeToolbarTitle(row: selectedRow, worktree: selectedWorktree, repositories: repositories),
            scheme: scheme,
            room: room
          )
        }
        .sharedBackgroundVisibility(.hidden)

        ToolbarSpacer(.flexible)

        ToolbarItem {
          let pullRequest = WorktreeDetailView.inspectorPullRequest(
            selectedWorktree: selectedWorktree, selectedRow: selectedRow)
          ToolbarStatusView(
            repositoriesStore: repositoriesStore,
            worktreeID: selectedRow.id,
            pullRequestNumber: pullRequest?.number,
            numberSigil: pullRequest?.numberSigil ?? "#",
            isPullRequestShown: inspectorPresented && inspectorPane == .git
          )
        }
        .sharedBackgroundVisibility(.hidden)

        if hasActiveWorktree, selectedRow.lifecycle == .idle, let selectedWorktree {
          ToolbarItem {
            // `runningScriptIDs` comes off the projected slice so an unrelated per-leaf
            // agent mutation on the focused row doesn't re-publish the toolbar.
            ScriptMenuHost(
              store: store,
              rootURL: selectedWorktree.repositoryRootURL,
              runningScriptIDs: Set(selectedRow.runningScripts.ids),
              onRunScript: { store.send(.runScript) },
              onRunNamedScript: { store.send(.runNamedScript($0)) },
              onStopScript: { store.send(.stopScript($0)) },
              onStopRunScripts: { store.send(.stopRunScripts) },
              onManageRepoScripts: { store.send(.manageRepositoryScripts) },
              onManageGlobalScripts: { store.send(.settings(.setSelection(.scripts))) }
            )
          }
          .sharedBackgroundVisibility(.hidden)

          ToolbarItem {
            ToolbarFilesButton(isOn: inspectorPresented && inspectorPane == .files) {
              repositoriesStore.send(.toggleInspectorPane(.files))
            }
          }
          .sharedBackgroundVisibility(.hidden)
        }
      } else if showsToolbarPlaceholder {
        ToolbarItem(placement: .navigation) {
          ToolbarPlaceholderView(scheme: scheme)
        }
        .sharedBackgroundVisibility(.hidden)
      } else {
        ToolbarItem(placement: .navigation) {
          DetailPageTitle(store: repositoriesStore, scheme: scheme)
        }
        .sharedBackgroundVisibility(.hidden)
      }
    }

    private var showsMissingWorktree: Bool {
      selectedWorktree?.isMissing == true && !repositories.isShowingArchivedWorktrees
    }
  }

  /// The numbers at the right: this worktree's changes, then what needs you anywhere.
  private struct ToolbarStatusView: View {
    @Environment(\.kitMetrics) private var metrics
    let repositoriesStore: StoreOf<RepositoriesFeature>
    let worktreeID: Worktree.ID
    let pullRequestNumber: Int?
    let numberSigil: String
    let isPullRequestShown: Bool

    var body: some View {
      HStack(spacing: metrics.scaled(10)) {
        ToolbarChangesButton(
          repositoriesStore: repositoriesStore, worktreeID: worktreeID, pullRequestNumber: pullRequestNumber,
          numberSigil: numberSigil, isOn: isPullRequestShown)
        ToolbarAttentionButton(repositoriesStore: repositoriesStore)
      }
    }
  }

  static func toolbarKind(
    for selectedWorktree: Worktree,
    selectedRow: SelectedWorktreeSlice?
  ) -> ToolbarKind {
    guard selectedRow?.isFolder != true else { return .folder }
    guard let pullRequest = selectedRow?.pullRequest else {
      return .git(pullRequest: nil)
    }
    // Only surface the PR when its head branch matches the current
    // worktree, otherwise stale info sticks around after a rename
    // or branch switch.
    let matches = pullRequest.headRefName == nil || pullRequest.headRefName == selectedWorktree.name
    return .git(pullRequest: matches ? pullRequest : nil)
  }
}

/// Stands for the name until the repositories are read after a start.
private struct ToolbarPlaceholderView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let scheme: ColorScheme

  var body: some View {
    HStack(spacing: metrics.scaled(7)) {
      KitStripe(nil)
      Text("repository / feature/branch").kitFont(.large).foregroundStyle(theme.text2)
    }
    .redacted(reason: .placeholder)
    .frame(height: metrics.control)
    .background { TerminalSchemeHost(scheme: scheme) { Color.clear } }
    .accessibilityHidden(true)
  }
}
