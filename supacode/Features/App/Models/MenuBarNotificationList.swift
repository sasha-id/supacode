import Foundation
import IdentifiedCollections
import SupacodeSettingsShared

/// What the bell's list and the menu bar show: one entry per agent the user has something to do with, in
/// `AgentOverview`'s order. The bell's list adds `RepositoriesFeature.State.earlierEntries`.
struct AgentList: Equatable {
  struct Entry: Identifiable, Equatable {
    struct Key: Hashable {
      let surfaceID: UUID
      let agent: SkillAgent?
    }

    let worktreeID: Worktree.ID
    let surfaceID: UUID
    /// `nil` in Earlier, where a tab stands for whatever reported there.
    let agent: SkillAgent?
    let state: ActivityState
    let title: KitRowTitle
    /// `nil` for a plain folder, whose title is its name already.
    let repository: String?
    var question: String?
    /// Another agent of this worktree is in the list too, so the tab has to tell them apart.
    var hasSiblings = false
    /// Earlier only: what was reported, and whether the user saw it.
    var message: String?
    var isUnread = false
    /// False once the tab is closed: then there is nothing to show.
    var isOpen = true

    var id: Key { Key(surfaceID: surfaceID, agent: agent) }

    func place(tab: Int?) -> String {
      [repository, agent?.displayName, tab.map { "tab \($0)" }].compactMap(\.self).joined(separator: ", ")
    }
  }

  var needsYou: [Entry] = []
  var failed: [Entry] = []
  var finished: [Entry] = []
  var workingCount = 0
  var hasAgents = false

  var isCalm: Bool { needsYou.isEmpty && failed.isEmpty }

  /// The menu bar's line for everything it does not list.
  var restText: String? {
    guard hasAgents else { return "Start one in a worktree." }
    let parts = [(workingCount, "working"), (finished.count, "finished")].filter { $0.0 > 0 }
    return parts.isEmpty ? nil : parts.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
  }

  static func ageText(since: Date, now: Date) -> String {
    let minutes = Int(now.timeIntervalSince(since) / 60)
    return switch minutes {
    case ..<1: "now"
    case ..<60: "\(minutes)m"
    case ..<(24 * 60): "\(minutes / 60)h"
    default: "\(minutes / (24 * 60))d"
    }
  }
}

typealias MenuBarSections = AgentList

extension RepositoriesFeature.State {
  /// Cached on `menuBarSectionsCache`. Reads `agentOverview`, which `applyCacheRecomputes` refreshes first, and only
  /// the messages of agents that wait.
  func computeMenuBarSections() -> AgentList {
    var list = AgentList()
    list.workingCount = agentOverview.workingCount
    list.hasAgents = listedSidebarItems().contains { !$0.agentSnapshot.statuses.isEmpty }

    let repositories = repositoryHighlights(for: agentOverview.items.map(\.worktreeID))
    let waitingTabs = agentOverview.items(.waiting).map(\.agent.surfaceID)
    let agentsPerWorktree = Dictionary(agentOverview.items.map { ($0.worktreeID, 1) }, uniquingKeysWith: +)

    for item in agentOverview.items {
      guard let row = sidebarItems[id: item.worktreeID] else { continue }
      let entry = AgentList.Entry(
        worktreeID: row.id,
        surfaceID: item.agent.surfaceID,
        agent: item.agent.agent,
        state: item.agent.state,
        title: row.listTitle,
        repository: row.isFolder ? nil : repositories[row.repositoryID]?.repoName,
        // Nothing tells whose question it is when two agents wait in one tab.
        question: waitingTabs.count { $0 == item.agent.surfaceID } == 1
          ? AgentQuestion.text(for: item.agent, in: row.notifications.elements) : nil,
        hasSiblings: agentsPerWorktree[row.id, default: 0] > 1
      )
      switch item.status {
      case .waiting: list.needsYou.append(entry)
      case .failed: list.failed.append(entry)
      default: list.finished.append(entry)
      }
    }
    return list
  }

  /// The newest message of every tab the list has no agent for, newest first. Cached on `earlierEntries` while the
  /// bell's list is open, as it walks every message. In memory only, so it is empty after a start.
  func computeEarlierEntries() -> [AgentList.Entry] {
    let rows = listedSidebarItems().filter { !$0.notifications.isEmpty }
    let repositories = repositoryHighlights(for: rows.map(\.id))
    let listedTabs = Set(agentOverview.items.map(\.agent.surfaceID))
    var entries: [AgentList.Entry] = []
    for row in rows {
      let workingTabs = Set(row.agentSnapshot.statuses.filter { $0.state.status == .working }.map(\.surfaceID))
      let tabs = Dictionary(grouping: row.notifications, by: \.surfaceID)
      for (surfaceID, messages) in tabs where !listedTabs.contains(surfaceID) {
        // The log is newest first. What was read in a tab where an agent works is no longer of interest.
        guard let message = messages.first(where: { !$0.isRead }) ?? messages.first,
          !message.isRead || !workingTabs.contains(surfaceID)
        else { continue }
        entries.append(
          AgentList.Entry(
            worktreeID: row.id,
            surfaceID: surfaceID,
            agent: nil,
            state: ActivityState(.idle, since: message.createdAt),
            title: row.listTitle,
            repository: row.isFolder ? nil : repositories[row.repositoryID]?.repoName,
            message: message.body.isEmpty ? message.title : message.body,
            isUnread: !message.isRead,
            isOpen: row.surfaceIDs.contains(surfaceID)
          )
        )
      }
    }
    return entries.sorted {
      let (left, right) = ($0.state.since ?? .distantPast, $1.state.since ?? .distantPast)
      return left != right ? left > right : $0.surfaceID.uuidString < $1.surfaceID.uuidString
    }
  }
}

extension SidebarItemFeature.State {
  /// The sidebar's title: the user's own, else the branch or the folder's name.
  fileprivate var listTitle: KitRowTitle {
    if let title = SidebarDisplayName.resolved(custom: customTitle, fallback: nil) { return .text(title) }
    return isFolder ? .text(name) : .name(branchName)
  }
}
