import Foundation
import OrderedCollections
import SupacodeSettingsShared

/// The rows of the worktree switcher (⌘P). Order and search texts are made once, when it opens, so typing only
/// compares strings and no row moves under the pointer. The states are read live, see `activities(in:)`.
struct WorktreeSwitcher: Equatable {
  /// The parts of the opening list, with a line between them.
  enum Group: Equatable {
    case previous
    case urgent
    case rest
  }

  struct Row: Equatable, Identifiable {
    let id: Worktree.ID
    let group: Group
    /// The branch, or a folder's name.
    let name: String
    let nameTail: Int?
    /// A name the person gave.
    let title: String?
    /// `nil` for a folder, whose name says it already.
    let repository: String?
    let color: RepositoryColor?
    let host: String?
    /// At opening.
    let activity: ActivityState
    fileprivate let names: String
    fileprivate let searchText: String
  }

  private var opening: [Row] = []
  private var byLastUse: [Row] = []
  /// What is typed, as it is compared; empty while the opening list shows.
  private(set) var words: [String] = []
  private(set) var matches: [Row] = []
  /// Typed text that names no worktree: offered as a new one, below `matches`.
  private(set) var newWorktreeName: String?

  /// Rows to choose from, with the one for a new worktree.
  var count: Int { matches.count + (newWorktreeName == nil ? 0 : 1) }

  init() {}

  init(_ repositories: RepositoriesFeature.State) {
    let items = repositories.orderedSidebarItems().filter { !$0.lifecycle.isTerminating }
    let current = repositories.selectedWorktreeID
    let listed = Set(items.map(\.id))
    let previous = repositories.worktreeMRU.first { $0 != current && listed.contains($0) }
    let lastUse = Dictionary(
      repositories.worktreeMRU.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    let tails = KitNameShortener.tailLengths(in: items.map(\.name))

    let rows = items.enumerated()
      .map { offset, item in
        let activity = item.activity
        let rank = item.id == previous ? 0 : Self.rank(of: activity.status)
        let group: Group = rank == 0 ? .previous : rank < 4 ? .urgent : .rest
        return (
          row: Self.row(item, activity: activity, group: group, tail: tails[item.name], in: repositories),
          key: (
            rank, group == .urgent ? activity.since ?? .distantFuture : .distantPast, lastUse[item.id] ?? .max, offset
          )
        )
      }
      .sorted { $0.key < $1.key }
      .map(\.row)
    let others = rows.filter { $0.id != current }
    opening = others.isEmpty ? rows : others
    byLastUse = rows.enumerated()
      .map { (row: $1, key: ($1.id == current ? 1 : 0, lastUse[$1.id] ?? .max, $0)) }
      .sorted { $0.key < $1.key }
      .map(\.row)
    matches = opening
  }

  private static func rank(of status: ActivityStatus) -> Int {
    switch status {
    case .waiting: 1
    case .failed: 2
    case .finished: 3
    case .working, .creating, .archiving, .deleting: 4
    case .idle, .missing: 5
    }
  }

  private static func row(
    _ item: SidebarItemFeature.State, activity: ActivityState, group: Group, tail: Int?,
    in repositories: RepositoriesFeature.State
  ) -> Row {
    let section = repositories.sidebar.sections[item.repositoryID]
    let repository = repositories.repositoryName(for: item.repositoryID)
    let customTitle = SidebarDisplayName.resolved(custom: item.customTitle, fallback: nil)
    let name =
      item.isFolder
      ? Repository.sidebarDisplayName(custom: customTitle ?? section?.title, fallback: repository ?? item.name)
      : item.name
    let title = item.isFolder || customTitle == name ? nil : customTitle
    // A pull request of a branch the worktree has left does not belong to it.
    let pullRequest = item.pullRequest.flatMap {
      $0.headRefName == nil || $0.headRefName == item.branchName ? "#\($0.number)" : nil
    }
    let names = [title, name, item.branchName == name ? nil : item.branchName]
    return Row(
      id: item.id,
      group: group,
      name: name,
      nameTail: tail,
      title: title,
      repository: item.isFolder ? nil : repository,
      color: section?.color ?? (item.isFolder ? item.customTint : nil),
      host: item.host?.displayAuthority,
      activity: activity,
      names: searchable(names),
      searchText: searchable(names + [repository, item.host?.displayAuthority, pullRequest])
    )
  }

  // MARK: - Search

  /// Every word has to occur somewhere; the worktree used last comes first and the current one last.
  mutating func search(_ query: String) {
    let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
    words = Self.words(in: query)
    newWorktreeName = nil
    guard !words.isEmpty else {
      matches = opening
      return
    }
    matches = byLastUse.filter { row in words.allSatisfy { row.searchText.contains($0) } }
    guard matches.isEmpty else { return }
    matches = byLastUse.filter { row in words.allSatisfy { Self.isScattered($0, in: row.names) } }
    newWorktreeName = query
  }

  /// Whether a line stands above the row.
  func startsGroup(at index: Int) -> Bool {
    words.isEmpty && index > 0 && matches[index].group != matches[index - 1].group
  }

  /// Line breaks keep a match from running across two texts.
  private static func searchable(_ texts: [String?]) -> String {
    folded(texts.compactMap(\.self).joined(separator: "\n"))
  }

  static func words(in query: String) -> [String] {
    folded(query).split(whereSeparator: \.isWhitespace).map(String.init)
  }

  static func folded(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
  }

  /// All letters in their order with others between them: "rplan" in "route-planner".
  static func isScattered(_ word: String, in text: String) -> Bool {
    var rest = word[...]
    for character in text where character == rest.first { rest.removeFirst() }
    return rest.isEmpty
  }

  // MARK: - Live

  /// The states as they are now. A worktree created meanwhile answers for its pending row too.
  static func activities(in repositories: RepositoriesFeature.State) -> [Worktree.ID: ActivityState] {
    var activities = Dictionary(uniqueKeysWithValues: repositories.sidebarItems.map { ($0.id, $0.activity) })
    for (pendingID, resolved) in repositories.resolvedPendingWorktrees {
      activities[pendingID] = activities[resolved.worktreeID]
    }
    return activities
  }

  /// "now", "6m", "3h", "4d"; empty for an unknown start.
  static func age(since: Date?, now: Date) -> String {
    guard let since else { return "" }
    let minutes = Int(now.timeIntervalSince(since) / 60)
    return switch minutes {
    case ..<1: "now"
    case ..<60: "\(minutes)m"
    case ..<1_440: "\(minutes / 60)h"
    default: "\(minutes / 1_440)d"
    }
  }
}
