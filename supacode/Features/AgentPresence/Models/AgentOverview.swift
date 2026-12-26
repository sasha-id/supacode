import Foundation
import SupacodeSettingsShared

/// One agent in one tab (a tab's content is its surface).
nonisolated struct AgentStatus: Hashable, Sendable, Identifiable {
  let agent: SkillAgent
  let surfaceID: UUID
  let state: ActivityState

  var id: AgentPresenceFeature.PresenceKey { .init(agent: agent, surfaceID: surfaceID) }

  /// Total order, so an agent that left a list still has a place in it.
  func isBefore(_ other: Self) -> Bool {
    if state != other.state { return state.isMoreUrgent(than: other.state) }
    if surfaceID != other.surfaceID { return surfaceID.uuidString < other.surfaceID.uuidString }
    return agent.rawValue < other.agent.rawValue
  }
}

/// Every agent the user has something to do with, in the one order used
/// everywhere: needs you, failed, finished, each with the longest wait first.
/// Read by the bell, the Dock number, the menu bar and "next / previous agent".
nonisolated struct AgentOverview: Equatable, Sendable {
  nonisolated struct Item: Hashable, Sendable, Identifiable {
    let worktreeID: SidebarItemID
    let repositoryID: Repository.ID
    let agent: AgentStatus

    var id: AgentPresenceFeature.PresenceKey { agent.id }
    var status: ActivityStatus { agent.state.status }
  }

  private(set) var items: [Item] = []
  private(set) var workingCount = 0
  /// Bell and Dock number: agents that wait or failed. Stored, as the Dock number
  /// is compared after every action.
  private(set) var attentionCount = 0

  init(items: [Item] = []) {
    workingCount = items.count { $0.status == .working }
    attentionCount = items.count { $0.status.needsAttention }
    self.items = items.filter { $0.status.needsAttention || $0.status == .finished }
      .sorted { $0.agent.isBefore($1.agent) }
  }

  func items(_ status: ActivityStatus) -> [Item] { items.filter { $0.status == status } }

  var finishedCount: Int { items.count { $0.status == .finished } }

  /// The item after `current`, wrapping round; the first one without a `current`.
  func next(after current: Item?) -> Item? {
    guard let current else { return items.first }
    return items.first { current.agent.isBefore($0.agent) } ?? items.first
  }

  /// The item before `current`, wrapping round; the last one without a `current`.
  func previous(before current: Item?) -> Item? {
    guard let current else { return items.last }
    return items.last { $0.agent.isBefore(current.agent) } ?? items.last
  }
}

/// Worktree counts for one repository heading and its name groups.
nonisolated struct RepositoryStatusCounts: Equatable, Sendable {
  var all = StatusCounts()
  /// Keyed by the slash-joined branch prefix, e.g. `feature` or `feature/tools`.
  var byBranchPrefix: [String: StatusCounts] = [:]
}
