import Foundation
import IdentifiedCollections
import SupacodeSettingsShared

/// What the bell's list and the menu bar show: one entry per agent the user has something to do with, in
/// `AgentOverview`'s order, then the tabs that only reported something earlier.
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

    var id: Key { Key(surfaceID: surfaceID, agent: agent) }

    func place(tab: Int?) -> String {
      [repository, agent?.displayName, tab.map { "tab \($0)" }].compactMap(\.self).joined(separator: ", ")
    }
  }

  var needsYou: [Entry] = []
  var failed: [Entry] = []
  var finished: [Entry] = []
  /// Newest first. In memory only, so it is empty after a start.
  var earlier: [Entry] = []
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
  /// Cached on `menuBarSectionsCache`, so a burst of messages redraws nothing while the entries stay the same.
  /// Reads `agentOverview`, which `applyCacheRecomputes` refreshes first.
  func computeMenuBarSections() -> AgentList {
    let rows = listedSidebarItems()
    var list = AgentList()
    list.workingCount = agentOverview.workingCount
    list.hasAgents = rows.contains { !$0.agentSnapshot.statuses.isEmpty }

    let reporting = rows.filter { !$0.notifications.isEmpty }
    let repositories = repositoryHighlights(for: agentOverview.items.map(\.worktreeID) + reporting.map(\.id))
      .mapValues(\.repoName)
    let agentsPerWorktree = Dictionary(agentOverview.items.map { ($0.worktreeID, 1) }, uniquingKeysWith: +)

    for item in agentOverview.items {
      guard let row = sidebarItems[id: item.worktreeID] else { continue }
      let entry = AgentList.Entry(
        worktreeID: row.id,
        surfaceID: item.agent.surfaceID,
        agent: item.agent.agent,
        state: item.agent.state,
        title: row.listTitle,
        repository: row.isFolder ? nil : repositories[row.repositoryID],
        question: AgentQuestion.text(for: item.agent, in: row.notifications.elements),
        hasSiblings: agentsPerWorktree[row.id, default: 0] > 1
      )
      switch item.status {
      case .waiting: list.needsYou.append(entry)
      case .failed: list.failed.append(entry)
      default: list.finished.append(entry)
      }
    }

    for row in reporting {
      // A tab whose agent is at work, or already listed above, is not something of earlier.
      var seen = Set(row.agentSnapshot.statuses.filter { $0.state.status != .idle }.map(\.surfaceID))
      // The log is newest first, so the first of a tab is its latest.
      for notification in row.notifications where seen.insert(notification.surfaceID).inserted {
        list.earlier.append(
          AgentList.Entry(
            worktreeID: row.id,
            surfaceID: notification.surfaceID,
            agent: nil,
            state: ActivityState(.finished, since: notification.createdAt),
            title: row.listTitle,
            repository: row.isFolder ? nil : repositories[row.repositoryID]
          )
        )
      }
    }
    list.earlier.sort {
      let (left, right) = ($0.state.since ?? .distantPast, $1.state.since ?? .distantPast)
      return left != right ? left > right : $0.surfaceID.uuidString < $1.surfaceID.uuidString
    }
    return list
  }
}

extension SidebarItemFeature.State {
  /// The sidebar's title: the user's own, else the branch or the folder's name.
  fileprivate var listTitle: KitRowTitle {
    if let title = SidebarDisplayName.resolved(custom: customTitle, fallback: nil) { return .text(title) }
    return isFolder ? .text(name) : .name(branchName)
  }
}
