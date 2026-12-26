import Foundation
import IdentifiedCollections
import OrderedCollections
import SupacodeSettingsShared

/// The archive as its page shows it: found by name, in groups by day or by repository.
struct ArchiveList: Equatable {
  enum Grouping: CaseIterable, Hashable {
    case date, repository

    var title: String {
      switch self {
      case .date: "Date"
      case .repository: "Repository"
      }
    }
  }

  struct Row: Equatable, Identifiable {
    let id: Worktree.ID
    let repositoryID: Repository.ID
    let name: String
    let customTitle: String?
    let repositoryName: String
    let color: RepositoryColor?
    let archivedAt: Date?
    let isMerged: Bool
    /// Its delete script runs, or it is being deleted: nothing can be done with it.
    let isBusy: Bool
    /// `nil` when it is on another computer or gone.
    let folder: URL?

    fileprivate func matches(_ query: String) -> Bool {
      [name, customTitle, repositoryName].contains { $0?.localizedStandardContains(query) == true }
    }
  }

  struct Group: Equatable, Identifiable {
    let id: String
    let title: String
    let repositoryID: Repository.ID?
    let rows: [Row]
  }

  let groups: [Group]

  init(_ rows: [Row], query: String, grouping: Grouping, now: Date, calendar: Calendar = .current) {
    let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let found = query.isEmpty ? rows : rows.filter { $0.matches(query) }
    // The newest first. A row without a date comes last.
    let sorted = found.sorted {
      let (left, right) = ($0.archivedAt ?? .distantPast, $1.archivedAt ?? .distantPast)
      return left != right ? left > right : $0.id.rawValue < $1.id.rawValue
    }
    switch grouping {
    case .date:
      let byAge = Dictionary(grouping: sorted) { row -> String in
        let days = row.archivedAt.map { Self.days(from: $0, to: now, calendar) } ?? .max
        return days <= 0 ? "Today" : days <= 7 ? "Last 7 days" : "Older"
      }
      groups = ["Today", "Last 7 days", "Older"].compactMap { title in
        byAge[title].map { Group(id: title, title: title, repositoryID: nil, rows: $0) }
      }
    case .repository:
      groups = Dictionary(grouping: sorted, by: \.repositoryID)
        .map { Group(id: $0.rawValue, title: $1[0].repositoryName, repositoryID: $0, rows: $1) }
        .sorted {
          let order = $0.title.localizedStandardCompare($1.title)
          return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
  }

  /// "2 hours ago", "Yesterday", "3 days ago".
  static func archived(_ date: Date?, now: Date, calendar: Calendar = .current) -> String {
    guard let date else { return "" }
    let days = days(from: date, to: now, calendar)
    if days == 1 { return "Yesterday" }
    if days > 1 { return "\(days) days ago" }
    let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
    if minutes == 0 { return "Just now" }
    let (count, unit) = minutes < 60 ? (minutes, "minute") : (minutes / 60, "hour")
    return "\(count) \(unit)\(count == 1 ? "" : "s") ago"
  }

  /// When it is deleted by itself: "14 days", "Tomorrow", "Today"; `nil` when never.
  static func deletedIn(
    _ date: Date?, period: AutoDeletePeriod?, now: Date, calendar: Calendar = .current
  ) -> String? {
    guard let date, let period else { return nil }
    let end = date.addingTimeInterval(Double(period.rawValue) * 24 * 60 * 60)
    let days = days(from: now, to: end, calendar)
    return days <= 0 ? "Today" : days == 1 ? "Tomorrow" : "\(days) days"
  }

  private static func days(from start: Date, to end: Date, _ calendar: Calendar) -> Int {
    calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end)).day ?? 0
  }
}

extension RepositoriesFeature.State {
  func archiveRows() -> [ArchiveList.Row] {
    archivedWorktreesByRepository().flatMap { repository, worktrees in
      // Not from `sidebarStructure`, which every status changes.
      let archived = sidebar.sections[repository.id]?.buckets[.archived]?.items
      return worktrees.map { worktree in
        let item = sidebarItems[id: worktree.id]
        let pullRequest = WorktreePullRequestDisplay(
          worktreeName: worktree.name, pullRequest: item?.pullRequest
        ).pullRequest
        return ArchiveList.Row(
          id: worktree.id,
          repositoryID: repository.id,
          name: worktree.name,
          customTitle: SidebarDisplayName.resolved(custom: item?.customTitle, fallback: nil),
          repositoryName: repositoryName(for: repository.id) ?? repository.name,
          color: sidebar.customColor(for: repository),
          archivedAt: archived?[worktree.id]?.archivedAt,
          isMerged: pullRequest?.state == .merged,
          isBusy: item.map { $0.lifecycle != .idle } ?? false,
          folder: worktree.host == nil && !worktree.isMissing ? worktree.workingDirectory : nil
        )
      }
    }
  }
}
