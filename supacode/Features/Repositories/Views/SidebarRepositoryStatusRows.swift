import AppKit
import ComposableArchitecture
import OrderedCollections
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// The one row of a repository that cannot be used now: its name, the reason in words, and Retry.
struct SidebarUnavailableRepositorySection: View {
  let repositoryID: Repository.ID
  let rootURL: URL
  let customTitle: String?
  let color: RepositoryColor?
  /// Nothing to select or to retry here: the card about git below the list has the button for all of them.
  var isWaitingForGit = false
  var isSelected = false
  var isFocused = false
  let isRaised: Bool
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    let problem = isWaitingForGit ? .waitingForGit : store.state.problem(of: repositoryID)
    Section {
      Group {
        if let retriedAt = problem.retriedAt {
          TimelineView(.minute(after: retriedAt)) { context in
            row(problem, reason: problem.line(now: context.date))
          }
        } else {
          row(problem, reason: problem.reason)
        }
      }
      .sidebarListRow(isRaised: isRaised)
      .tag(SidebarSelection.failedRepository(repositoryID))
      .selectionDisabled(isWaitingForGit)
      .moveDisabled(true)
    } header: {
      EmptyView()
    }
  }

  private func row(_ problem: RepositoryProblem, reason: String) -> some View {
    SidebarUnavailableRepositoryRow(
      name: Repository.sidebarDisplayName(
        custom: customTitle, fallback: Repository.name(for: rootURL.standardizedFileURL)),
      path: rootURL.path(percentEncoded: false),
      color: color,
      host: RepositoriesFeature.parseRemoteRoot(repositoryID.rawValue)?.host.alias,
      mark: problem.mark,
      reason: reason,
      canRetry: !isWaitingForGit && !problem.isRetrying,
      isSelected: isSelected,
      isFocused: isFocused,
      send: { store.send($0) },
      repositoryID: repositoryID
    )
    .help(problem.detail ?? "")
  }
}

private struct SidebarUnavailableRepositoryRow: View {
  @State private var isHovered = false
  let name: String
  let path: String
  let color: RepositoryColor?
  let host: String?
  let mark: KitMark
  let reason: String
  let canRetry: Bool
  let isSelected: Bool
  let isFocused: Bool
  let send: (RepositoriesFeature.Action) -> Void
  let repositoryID: Repository.ID

  var body: some View {
    KitRow(
      .repository(name, color: color, branch: host ?? ""), mark: mark, subtitle: reason,
      isSelected: isSelected, isFocused: isFocused
    ) {
      // Hidden and not removed: the menu must outlive the pointer leaving the row while it is open.
      KitToolMenu(.more, label: "More") { menuItems }
        .opacity(isHovered ? 1 : 0)
        .allowsHitTesting(isHovered)
      if canRetry {
        KitButton("Retry", help: "Try to open this repository again") { send(.retryRepository(repositoryID)) }
      }
    }
    .onHover { isHovered = $0 }
    .contextMenu { menuItems }
  }

  @ViewBuilder private var menuItems: some View {
    if canRetry {
      Button {
        send(.retryRepository(repositoryID))
      } label: {
        Label("Retry", kitIcon: .refresh)
      }
    }
    if host != nil {
      Button {
        send(.requestEditRemoteRepository(repositoryID))
      } label: {
        Label("Edit Connection…", kitIcon: .remote)
      }
    }
    Button {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(path, forType: .string)
    } label: {
      Label("Copy Path", kitIcon: .copy)
    }
    Divider()
    Button(role: .destructive) {
      send(.requestRemoveFailedRepository(repositoryID))
    } label: {
      Label("Remove Repository…", kitIcon: .trash)
    }
  }
}

// MARK: - While the repositories are read after a start.

/// What the saved sidebar says about a group of rows before its worktrees are read.
struct SidebarLoadingGroup: Equatable, Identifiable {
  /// `nil` for "Pinned".
  let repositoryID: Repository.ID?
  let title: String
  var color: RepositoryColor?
  /// Without a heading: a folder, or a repository with one worktree.
  var isOneLine = false
  var isClosed = false
  let rows: Int

  var id: String { repositoryID?.rawValue ?? "" }

  struct Bar: Equatable, Identifiable {
    /// Different in every group: the list draws rows with the same id alike, also below another heading.
    let id: String
    let index: Int
  }

  var bars: [Bar] { isClosed ? [] : (0..<rows).map { Bar(id: "\(id)#\($0)", index: $0) } }
}

extension SidebarState {
  /// The groups in the places they have once everything is read and no agent has reported yet.
  func loadingGroups(sort: SidebarSectionSort, isPinnedClosed: Bool) -> [SidebarLoadingGroup] {
    var pinnedCount = 0
    let titles = sections.keys.map { id in
      let fallback = Repository.name(for: URL(fileURLWithPath: id.rawValue).standardizedFileURL)
      return (id, Repository.sidebarDisplayName(custom: customTitleForUnloadedRepository(id), fallback: fallback))
    }
    let titleByID = Dictionary(titles, uniquingKeysWith: { first, _ in first })
    let groups = sort.ordered(Array(sections.keys)) { titleByID[$0] ?? "" }.compactMap { id -> SidebarLoadingGroup? in
      guard let section = sections[id] else { return nil }
      let pinned = Set(section.buckets[.pinned].map { Array($0.items.keys) } ?? [])
      pinnedCount += pinned.count
      // The main worktree, or the folder itself, has the path of the repository and is not always saved.
      let saved = Set(section.buckets[.unpinned].map { Array($0.items.keys) } ?? [])
      let others = saved.union([WorktreeID(id.rawValue)]).subtracting(pinned)
      let isOneLine = pinned.count + others.count == 1
      if isOneLine, others.isEmpty { return nil }
      return SidebarLoadingGroup(
        repositoryID: id, title: titleByID[id] ?? "",
        color: section.color ?? section.folderWorktreeItem(for: id)?.color, isOneLine: isOneLine,
        isClosed: section.collapsed && !isOneLine, rows: others.count)
    }
    guard pinnedCount > 0 else { return groups }
    let pinned = SidebarLoadingGroup(repositoryID: nil, title: "Pinned", isClosed: isPinnedClosed, rows: pinnedCount)
    return [pinned] + groups
  }
}

/// Still grey bars where the rows will be, so nothing moves when they arrive.
struct SidebarPlaceholderView: View {
  @Shared(.sidebarSectionSort) private var sort: SidebarSectionSort
  @Shared(.sidebarPinnedClosed) private var isPinnedClosed: Bool
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    ForEach(store.sidebar.loadingGroups(sort: sort, isPinnedClosed: isPinnedClosed)) { group in
      Group {
        if !group.isOneLine {
          if group.repositoryID == nil {
            KitHeading(group.title, count: group.rows, isOpaque: false)
          } else {
            // The arrow is there already, but nothing to press, and not dimmed like the buttons of the loading window.
            KitHeading(
              repository: group.title, color: group.color, isExpanded: .constant(!group.isClosed), isOpaque: false
            )
            .environment(\.isEnabled, true)
            .allowsHitTesting(false)
            .accessibilityRemoveTraits(.isButton)
          }
        }
        ForEach(group.bars) { bar in
          SidebarGhostRow(index: bar.index, level: group.isOneLine || group.repositoryID == nil ? 0 : 1)
        }
      }
      .sidebarListRow()
      .selectionDisabled()
    }
  }
}

private struct SidebarGhostRow: View {
  private static let widths: [CGFloat] = [92, 128, 146, 116, 134, 118, 142]
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let index: Int
  let level: Int

  var body: some View {
    HStack(spacing: metrics.scaled(7)) {
      Circle().fill(theme.selected)
        .frame(width: metrics.space2, height: metrics.space2)
        .frame(width: metrics.icon)
      bar(Self.widths[index % Self.widths.count])
      Spacer(minLength: 0)
      bar(16)
    }
    .padding(.leading, metrics.rowIndent(level: level))
    .padding(.trailing, metrics.space2)
    .frame(height: metrics.row)
    .accessibilityHidden(true)
  }

  private func bar(_ width: CGFloat) -> some View {
    RoundedRectangle(cornerRadius: 3).fill(theme.selected)
      .frame(width: metrics.scaled(width), height: metrics.scaled(7))
  }
}
