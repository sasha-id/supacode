import AppKit
import ComposableArchitecture
import Foundation

/// Types the path of a file into an agent's terminal, without Return.
@MainActor
enum AgentPath {
  /// The agent in front, or else the most urgent one of the selected worktree.
  static func target(
    in repositories: StoreOf<RepositoriesFeature>, terminals: WorktreeTerminalManager
  ) -> AgentStatus? {
    guard let id = repositories.selectedWorktreeID else { return nil }
    let agents = repositories.state.sidebarItems[id: id]?.agentSnapshot.statuses ?? []
    let focused = terminals.hostIfExists(for: id)?.focusedContentID
    return agents.first { $0.surfaceID == focused } ?? agents.first
  }

  /// As a dropped file is typed. `nil` with control characters, which act as keys in a terminal.
  static func text(for url: URL) -> String? {
    let path = url.path(percentEncoded: false)
    guard !path.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
    return NSPasteboard.ghosttyEscape(path)
  }

  static func send(
    _ url: URL, to agent: AgentStatus, in repositories: StoreOf<RepositoriesFeature>,
    terminals: WorktreeTerminalManager
  ) {
    guard
      let text = text(for: url), let id = repositories.selectedWorktreeID,
      let worktree = repositories.state.worktree(for: id),
      repositories.state.sidebarItems[id: id]?.agentSnapshot.statuses.contains(where: { $0.id == agent.id }) == true,
      let host = terminals.hostIfExists(for: id), let tabID = host.tabID(containing: agent.surfaceID)
    else { return }
    terminals.handleCommand(.focusSurface(worktree, tabID: tabID, surfaceID: agent.surfaceID))
    guard host.focusedContentID == agent.surfaceID else { return }
    host.focusAndInsertText(text)
  }
}
