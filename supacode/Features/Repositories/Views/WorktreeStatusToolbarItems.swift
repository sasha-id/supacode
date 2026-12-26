import ComposableArchitecture
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// Changed lines and pull request of the selected worktree; opens the pull request pane. Reads its row itself, so a
/// new line count redraws only this.
struct ToolbarChangesButton: View {
  let repositoriesStore: StoreOf<RepositoriesFeature>
  let worktreeID: Worktree.ID
  /// Nil also while the known pull request belongs to another branch.
  let pullRequestNumber: Int?
  let numberSigil: String
  let showsLineCounts: Bool
  let isOn: Bool
  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    if let item = repositoriesStore.scope(
      state: \.sidebarItems[id: worktreeID], action: \.sidebarItems[id: worktreeID])
    {
      let added = item.addedLines ?? 0
      let removed = item.removedLines ?? 0
      let hasLines = showsLineCounts && (added > 0 || removed > 0)
      if hasLines || pullRequestNumber != nil {
        let key = AppShortcuts.togglePullRequestInspector.effective(from: settingsFile.global.shortcutOverrides)
        Button {
          repositoriesStore.send(.toggleInspectorPane(.git))
        } label: {
          if hasLines { KitLineCounts(added: added, removed: removed) }
          if let pullRequestNumber { KitPullRequestNumber(pullRequestNumber, sigil: numberSigil) }
        }
        .buttonStyle(KitChipButtonStyle(isOn: isOn))
        .fixedSize()
        .help("\(isOn ? "Hide" : "Open") pull request\(key.map { " (\($0.display))" } ?? "")")
        .accessibilityAddTraits(isOn ? .isSelected : [])
      }
    }
  }
}

/// How many worktrees wait or failed; goes to the next one. While the sidebar is hidden it also counts the failures
/// told there, and opens it.
struct ToolbarAttentionButton: View {
  let repositoriesStore: StoreOf<RepositoriesFeature>
  @Binding var sidebarVisibility: NavigationSplitViewVisibility
  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    let isHidden = sidebarVisibility == .detailOnly
    let counts = isHidden ? repositoriesStore.state.statusCountsWithMessages : repositoriesStore.statusCounts
    let target = repositoriesStore.state.attentionTarget(isSidebarHidden: isHidden)
    if counts[.waiting] + counts[.failed] > 0 {
      let key = AppShortcuts.jumpToLatestUnread.effective(from: settingsFile.global.shortcutOverrides)
      Button {
        guard target != .agent else {
          repositoriesStore.send(.agentStatus(.showNext))
          return
        }
        if isHidden { withAnimation(.easeOut(duration: 0.2)) { sidebarVisibility = .all } }
        if target == .failedList { repositoriesStore.send(.setStatusFilter(.failed)) }
      } label: {
        KitStatusCounts(counts, showing: [.waiting, .failed])
      }
      .buttonStyle(KitChipButtonStyle())
      .fixedSize()
      .help(
        target != .agent
          ? "Show what failed in the sidebar" : "Next agent that needs you\(key.map { " (\($0.display))" } ?? "")"
      )
      .accessibilityHint(target != .agent ? "Opens the sidebar" : "Goes to the next agent that needs you")
    }
  }
}

struct ToolbarFilesButton: View {
  static let remoteReason = "Files are not available over SSH"

  let isOn: Bool
  let isRemote: Bool
  let onToggle: () -> Void
  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    // An open pane can still be closed.
    let isOff = isRemote && !isOn
    let key = AppShortcuts.toggleFilesInspector.effective(from: settingsFile.global.shortcutOverrides)?.display
    KitToolButton(
      .files, label: isOff ? Self.remoteReason : "Files", key: isOff ? nil : key, isOn: isOn, action: onToggle
    )
    .disabled(isOff)
  }
}
