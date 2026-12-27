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
    @Environment(\.kitMetrics) private var metrics
    let store: StoreOf<AppFeature>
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
    let room: ToolbarRoom
    @Binding var sidebarVisibility: NavigationSplitViewVisibility

    var body: some ToolbarContent {
      if let selectedRow, hasActiveWorktree || showsLoadingWorktree || showsMissingWorktree {
        // One item for every state, so a worktree that is created or goes missing does not swap the toolbar.
        ToolbarItem(placement: .navigation) {
          WorktreeToolbarLeadingView(
            store: store,
            repositoriesStore: repositoriesStore,
            title: WorktreeToolbarTitle(row: selectedRow, worktree: selectedWorktree, repositories: repositories),
            tools: tools(for: selectedRow),
            scheme: scheme,
            room: room
          )
        }
        .sharedBackgroundVisibility(.hidden)

        ToolbarSpacer(.flexible)

        // One item for all of it, so a window that gets narrower does not swap items.
        ToolbarItem {
          WorktreeToolbarTrailingView(
            store: store,
            repositoriesStore: repositoriesStore,
            tools: tools(for: selectedRow),
            room: room,
            sidebarVisibility: $sidebarVisibility
          )
        }
        .sharedBackgroundVisibility(.hidden)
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
        // A page has no numbers of its own: the sidebar beside it shows them.
        if sidebarVisibility == .detailOnly {
          ToolbarSpacer(.flexible)
          ToolbarItem {
            ToolbarAttentionButton(repositoriesStore: repositoriesStore, sidebarVisibility: $sidebarVisibility)
              .frame(minWidth: metrics.toolWidth, minHeight: metrics.control, alignment: .trailing)
          }
          .sharedBackgroundVisibility(.hidden)
        }
      }
    }

    private func tools(for row: SelectedWorktreeSlice) -> ToolbarTools {
      let pullRequest = WorktreeDetailView.inspectorPullRequest(selectedWorktree: selectedWorktree, selectedRow: row)
      return ToolbarTools(
        worktreeID: row.id,
        repositoryName: repositories.repositoryName(for: row.repositoryID) ?? row.name,
        isRemote: selectedWorktree?.host != nil,
        isActive: hasActiveWorktree && row.lifecycle == .idle && selectedWorktree != nil,
        showsChanges: !row.isFolder && !row.lifecycle.isTerminating,
        pullRequestNumber: pullRequest?.number,
        numberSigil: pullRequest?.numberSigil ?? "#",
        // Off the projected slice, so an agent on the focused row does not publish the toolbar again.
        runningScripts: row.runningScripts,
        pane: inspectorPresented ? inspectorPane : nil
      )
    }

    private var showsMissingWorktree: Bool {
      selectedWorktree?.isMissing == true && !repositories.isShowingArchivedWorktrees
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
