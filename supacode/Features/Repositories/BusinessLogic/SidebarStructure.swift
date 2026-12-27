import ComposableArchitecture
import Dependencies
import Foundation
import OrderedCollections
import Sharing
import SupacodeSettingsShared

/// Dependency switch that gates the reducer's post-reduce sidebar-structure
/// recompute. Defaults `true` everywhere so production, preview, and tests
/// see the same cached structure. See `AGENTS.md` (Sidebar performance) for
/// the canonical TestStore mirror rules.
public nonisolated enum SidebarStructureAutoRecomputeKey: DependencyKey {
  public static let liveValue: Bool = true
  public static let previewValue: Bool = true
  public static let testValue: Bool = true
}

extension DependencyValues {
  public nonisolated var sidebarStructureAutoRecompute: Bool {
    get { self[SidebarStructureAutoRecomputeKey.self] }
    set { self[SidebarStructureAutoRecomputeKey.self] = newValue }
  }
}

/// Order of the rows inside the groups at the top of the sidebar. `id` is the
/// final tie-break so rows sharing a branch name across repos keep a
/// deterministic order (the sort is otherwise unstable).
enum SidebarHighlightOrdering {
  struct Candidate: Equatable, Sendable {
    let id: SidebarItemID
    let branchName: String
    var since: Date?
  }

  /// Longest first, so a new row joins at the end; an unknown start sorts last.
  static func byLongest(_ candidates: [Candidate]) -> [SidebarItemID] {
    candidates.sorted { lhs, rhs in
      let lhsSince = lhs.since ?? .distantFuture
      let rhsSince = rhs.since ?? .distantFuture
      if lhsSince != rhsSince { return lhsSince < rhsSince }
      return branchNameOrdersBefore(lhs.branchName, id: lhs.id, rhs.branchName, id: rhs.id)
    }
    .map(\.id)
  }

  static func byName(_ candidates: [Candidate]) -> [SidebarItemID] {
    candidates.sorted { branchNameOrdersBefore($0.branchName, id: $0.id, $1.branchName, id: $1.id) }
      .map(\.id)
  }

  /// Case-insensitive branch-name order with `id` as the deterministic final
  /// tie-break (the sort is otherwise unstable, so equal names could flip).
  static func branchNameOrdersBefore(
    _ lhsName: String,
    id lhsID: SidebarItemID,
    _ rhsName: String,
    id rhsID: SidebarItemID
  ) -> Bool {
    switch lhsName.localizedCaseInsensitiveCompare(rhsName) {
    case .orderedAscending: return true
    case .orderedDescending: return false
    case .orderedSame: return lhsID.rawValue < rhsID.rawValue
    }
  }
}

/// Per-repo render plan precomputed by the reducer. Lives here, not in a view
/// file, so the per-repo slot partition / hoisted-row filter / dedupe is a
/// reducer-state derivation (per the "view does zero computation" contract).
struct SidebarItemGroup: Identifiable, Equatable, Sendable {
  enum MoveBehavior: Hashable, Sendable {
    case disabled
    case pinned(Repository.ID)
    case unpinned(Repository.ID)
  }

  enum Slot: Hashable, Sendable {
    case main
    case pinnedTail
    case pending
    case unpinnedTail
  }

  let slot: Slot
  let repositoryID: Repository.ID
  let rowIDs: [SidebarItemID]
  /// Name groups and the rows below them, only while worktrees are grouped by prefix. A group stays while its rows
  /// stand at the top of the sidebar, so names and numbers here do not change with an agent.
  var nestedRows: [SidebarBranchNesting.Row]?

  var id: Slot { slot }

  var rows: [SidebarBranchNesting.Row] {
    nestedRows ?? rowIDs.map { .leaf(id: $0, depth: 0, displayName: nil) }
  }

  var moveBehavior: MoveBehavior {
    switch slot {
    case .main, .pending: .disabled
    case .pinnedTail: .pinned(repositoryID)
    case .unpinnedTail: .unpinned(repositoryID)
    }
  }
}

/// What stands in a repository's heading, or in the one row of a repository without a heading.
struct SidebarRepositoryHeading: Equatable, Sendable {
  let name: String
  let color: RepositoryColor?
  /// `[user@]host[:port]` of a remote repository.
  let hostInfo: String?
  let isExpanded: Bool
}

/// Single source of truth for what the sidebar List renders. The reducer
/// builds it once per `recomputeSidebarStructure()` and caches it on
/// `RepositoriesFeature.State.sidebarStructure`; the view walks `sections`
/// and does no layout calculation itself.
struct SidebarStructure: Equatable, Sendable {
  /// In display order.
  nonisolated enum HighlightKind: String, CaseIterable, Sendable {
    case pinned
    case needsYou
    case failed
    case finished
    case working

    init?(filter: StatusFilter) {
      switch filter {
      case .all: return nil
      case .waiting: self = .needsYou
      case .failed: self = .failed
      case .working: self = .working
      case .finished: self = .finished
      }
    }

    var title: String {
      switch self {
      case .needsYou: ActivityStatus.waiting.title
      case .failed: ActivityStatus.failed.title
      case .pinned: "Pinned"
      case .working: ActivityStatus.working.title
      case .finished: ActivityStatus.finished.title
      }
    }
  }

  enum Section: Equatable, Sendable, Identifiable {
    case highlight(kind: HighlightKind, rowIDs: [Worktree.ID])
    case repository(repositoryID: Repository.ID, groups: [SidebarItemGroup])
    case folder(repositoryID: Repository.ID, rowID: Worktree.ID)
    /// A git repository with exactly one worktree: one line, no heading.
    case singleWorktree(repositoryID: Repository.ID, rowID: Worktree.ID)
    case failedRepository(
      repositoryID: Repository.ID,
      rootURL: URL,
      customTitle: String?,
      color: RepositoryColor?,
      isRemote: Bool
    )
    /// A persisted local git root whose worktrees can't be listed right now
    /// because git itself is environment-blocked. Not broken, so it's a warning
    /// row (not a removable failure row); the bottom banner carries the remedy.
    case environmentBlockedRepository(
      repositoryID: Repository.ID,
      rootURL: URL,
      customTitle: String?,
      color: RepositoryColor?
    )
    case placeholder

    var id: SectionID {
      switch self {
      case .highlight(let kind, _): .highlight(kind)
      case .repository(let repositoryID, _): .repository(repositoryID)
      case .folder(let repositoryID, _): .folder(repositoryID)
      case .singleWorktree(let repositoryID, _): .singleWorktree(repositoryID)
      case .failedRepository(let repositoryID, _, _, _, _): .failedRepository(repositoryID)
      case .environmentBlockedRepository(let repositoryID, _, _, _): .environmentBlockedRepository(repositoryID)
      case .placeholder: .placeholder
      }
    }

    enum SectionID: Hashable, Sendable {
      case highlight(HighlightKind)
      case repository(Repository.ID)
      case folder(Repository.ID)
      case singleWorktree(Repository.ID)
      case failedRepository(Repository.ID)
      case environmentBlockedRepository(Repository.ID)
      case placeholder
    }
  }

  var sections: [Section]
  /// Union of every hoisted row across the highlight sections. Per-repo
  /// payloads have already filtered against this set; exposed for hotkey
  /// consumers and ad-hoc lookups.
  var hoistedRowIDs: Set<Worktree.ID>
  /// The visible rows from top to bottom, which next and previous walk.
  var hotkeySlots: [HotkeyWorktreeSlot]
  /// The first nine pinned worktrees from top to bottom, also those a closed group hides: ⌃1 to ⌃9.
  var numberedRowIDs: [Worktree.ID] = []
  /// Worktrees whose folder is gone, for repositories with several of them.
  var missingRowIDs: [Repository.ID: [Worktree.ID]] = [:]
  /// Per-repo color + name payload used to render the `repo · trail`
  /// subtitle on highlight rows. Built only for repos that contributed at
  /// least one row to the highlight sections.
  var repositoryHighlightByID: [Repository.ID: SidebarHighlightRepoTag]
  /// Outer-ForEach data ordering for repository sections. The view uses
  /// this to translate `.onMove` flat offsets into the index space the
  /// `.repositoriesMoved` reducer action expects.
  var reorderableRepositoryIDs: [Repository.ID]
  var headingByID: [Repository.ID: SidebarRepositoryHeading] = [:]
  /// How much of the end of a long branch name must stay, to tell it from its neighbours in the repository.
  var nameTailByID: [Worktree.ID: Int] = [:]
  var isPinnedClosed = false
  /// Then the only section is the group of the matches, in the list.
  var isFiltered = false
  /// Rows of the list that need the person, for the marks beside its scroll line.
  var scrollMarks: [KitScrollMark] = []
  /// The same for the groups above it, which scroll by themselves.
  var topScrollMarks: [KitScrollMark] = []

  static let empty = SidebarStructure(
    sections: [],
    hoistedRowIDs: [],
    hotkeySlots: [],
    repositoryHighlightByID: [:],
    reorderableRepositoryIDs: []
  )

  /// First-frame value used before the reducer recomputes. Surfaces the
  /// placeholder section immediately so the sidebar isn't blank during the
  /// brief window between `init` and the first `.task` effect.
  static let placeholder = SidebarStructure(
    sections: [.placeholder],
    hoistedRowIDs: [],
    hotkeySlots: [],
    repositoryHighlightByID: [:],
    reorderableRepositoryIDs: []
  )

  /// The groups that are switched on. They stand above the list and stay while it scrolls.
  var topSections: [Section] { isFiltered ? [] : Array(sections.prefix(while: \.isHighlight)) }

  var topRowIDs: [Worktree.ID] { topSections.flatMap(\.rowIDs) }

  /// The rows above the list that clicks and keys can reach: none of "Pinned" while that is closed.
  var openTopRowIDs: [Worktree.ID] {
    topSections.filter { !isPinnedClosed || $0.id != .highlight(.pinned) }.flatMap(\.rowIDs)
  }

  /// What scrolls below: the repositories, or what a filter shows.
  var listSections: [Section] { Array(sections.dropFirst(topSections.count)) }

  /// The first row of the list that can be selected.
  var firstListRow: SidebarSelection? {
    listSections.lazy.compactMap { section -> SidebarSelection? in
      switch section {
      case .failedRepository(let repositoryID, _, _, _, _):
        return .failedRepository(repositoryID)
      case .repository(let repositoryID, let groups):
        guard headingByID[repositoryID]?.isExpanded == true else { return nil }
        for case .leaf(let rowID, _, _) in groups.flatMap(\.rows) { return .worktree(rowID) }
        return nil
      default:
        return section.rowIDs.first.map(SidebarSelection.worktree)
      }
    }.first
  }

  /// Whether the row stands in the group "Pinned" now.
  func isPinned(_ rowID: Worktree.ID) -> Bool {
    if case .highlight(.pinned, let rowIDs) = sections.first { rowIDs.contains(rowID) } else { false }
  }

  /// Sections with a little room above: where one-line repositories meet repositories with a heading.
  var raisedSectionIDs: Set<Section.SectionID> {
    Set(
      zip(sections, sections.dropFirst()).compactMap { above, section in
        !above.isHighlight && above.isOneLine != section.isOneLine ? section.id : nil
      })
  }

  /// Where the rows that need the person are, from 0 at the top to 1 at the bottom, in the drawn heights.
  func scrollMarks(in sections: [Section], status: (Worktree.ID) -> ActivityStatus?) -> [KitScrollMark] {
    let metrics = KitMetrics()
    var height: CGFloat = 0
    var marks: [(middle: CGFloat, status: ActivityStatus)] = []
    func add(_ rowID: Worktree.ID) {
      if let status = status(rowID), status.needsAttention {
        marks.append((height + metrics.row / 2, status))
      }
      height += metrics.row
    }
    for section in sections {
      switch section {
      case .highlight(let kind, let rowIDs):
        // The heading of a filter stands above what scrolls.
        if !isFiltered { height += metrics.heading }
        if kind == .pinned, isPinnedClosed { continue }
        rowIDs.forEach(add)
      case .repository(let repositoryID, let groups):
        height += metrics.heading
        guard headingByID[repositoryID]?.isExpanded == true else { continue }
        for row in groups.flatMap(\.rows) {
          if case .leaf(let rowID, _, _) = row { add(rowID) } else { height += metrics.row }
        }
      case .folder(_, let rowID), .singleWorktree(_, let rowID):
        add(rowID)
      case .failedRepository, .environmentBlockedRepository:
        height += metrics.tallRow
      case .placeholder:
        break
      }
    }
    return marks.map { KitScrollMark(position: $0.middle / height, status: $0.status) }
  }
}

extension SidebarStructure.Section {
  var isHighlight: Bool {
    if case .highlight = self { true } else { false }
  }

  fileprivate var isOneLine: Bool {
    switch self {
    case .folder, .singleWorktree, .failedRepository, .environmentBlockedRepository: true
    default: false
    }
  }

  var rowIDs: [Worktree.ID] {
    switch self {
    case .highlight(_, let rowIDs): rowIDs
    case .repository(_, let groups): groups.flatMap(\.rowIDs)
    case .folder(_, let rowID), .singleWorktree(_, let rowID): [rowID]
    case .failedRepository, .environmentBlockedRepository, .placeholder: []
    }
  }
}

/// Snapshot of every input `computeSidebarStructure` reads, diffed before the
/// rebuild so the leaf ticks that invalidate `.sidebarStructure` at agent /
/// terminal frequency only pay the full render-plan walk when something the
/// walk actually consumes moved. Anything added to the walk's inputs must be
/// added here too, or the structure goes stale.
struct SidebarStructureInputs: Equatable {
  /// The per-leaf fields the walk reads. The rest of a row (notification
  /// bodies, per-surface unread counts, PR detail, diff stats, individual
  /// agent instances) is invisible to it, so a tick that moves only those
  /// leaves this snapshot unchanged.
  struct Row: Equatable {
    let id: SidebarItemID
    let repositoryID: Repository.ID
    let name: String
    let customTitle: String?
    let branchName: String
    let isMainWorktree: Bool
    let lifecycle: SidebarItemFeature.State.Lifecycle

    init(_ state: SidebarItemFeature.State) {
      self.id = state.id
      self.repositoryID = state.repositoryID
      self.name = state.name
      self.customTitle = state.customTitle
      self.branchName = state.branchName
      self.isMainWorktree = state.isMainWorktree
      self.lifecycle = state.lifecycle
    }
  }

  let rows: [Row]
  /// Only counts, marks and missing folders follow these: what they do to the order is in `statusGroups`.
  private var statuses: [ActivityStatus]
  let statusGroups: [SidebarStructure.HighlightKind: [SidebarItemID]]
  let unreadFirstRowIDs: Set<SidebarItemID>
  let repositories: IdentifiedArrayOf<Repository>
  let repositoryRoots: [URL]
  let loadFailuresByID: [Repository.ID: String]
  let resolvingRemoteRepositoryIDs: Set<Repository.ID>
  /// Only the nil-ness of `gitEnvironmentError` reaches the walk.
  let isGitEnvironmentBlocked: Bool
  let isInitialLoadComplete: Bool
  let pendingWorktrees: [PendingWorktree]
  /// Not the whole `SidebarState`: it also holds the open worktree, and opening another one moves no row.
  let sections: OrderedDictionary<Repository.ID, SidebarState.Section>
  let sidebarGrouping: SidebarGrouping
  let nestWorktreesByBranch: Bool
  let groupsAtTop: Set<SidebarStructure.HighlightKind>
  let statusFilter: StatusFilter
  let sectionSort: SidebarSectionSort
  let isPinnedClosed: Bool
  let renaming: SidebarRenaming?

  init(state: RepositoriesFeature.State, sectionSort: SidebarSectionSort, isPinnedClosed: Bool) {
    self.rows = state.sidebarItems.map(Row.init)
    self.statuses = state.sidebarItems.map(\.activity.status)
    self.statusGroups = state.statusGroups(of: state.listedSidebarItems())
    self.unreadFirstRowIDs = state.unreadFirstRowIDs()
    self.repositories = state.repositories
    self.repositoryRoots = state.repositoryRoots
    self.loadFailuresByID = state.loadFailuresByID
    self.resolvingRemoteRepositoryIDs = state.resolvingRemoteRepositoryIDs
    self.isGitEnvironmentBlocked = state.gitEnvironmentError != nil
    self.isInitialLoadComplete = state.isInitialLoadComplete
    self.pendingWorktrees = state.pendingWorktrees
    self.sections = state.sidebar.sections
    self.sidebarGrouping = state.sidebarGrouping
    self.nestWorktreesByBranch = state.sidebarNestWorktreesByBranch
    self.groupsAtTop = state.groupsAtTop
    self.statusFilter = state.statusFilter
    self.sectionSort = sectionSort
    self.isPinnedClosed = isPinnedClosed
    self.renaming = state.renaming
  }

  /// Whether every row stands where the structure built from `other` puts it, whatever its status is now.
  func hasSamePlaces(as other: Self) -> Bool {
    var other = other
    other.statuses = statuses
    return self == other
  }

  /// Whether the headings and shortened names built from `other` still hold. False for every status an agent reports.
  func hasSameNames(as other: Self) -> Bool {
    isInitialLoadComplete == other.isInitialLoadComplete
      && repositories == other.repositories
      && pendingWorktrees == other.pendingWorktrees
      && sections == other.sections
      && rows.elementsEqual(other.rows) {
        $0.id == $1.id && $0.repositoryID == $1.repositoryID && $0.branchName == $1.branchName
          && $0.lifecycle == $1.lifecycle
      }
  }
}

extension SharedReaderKey where Self == InMemoryKey<Bool>.Default {
  /// "Pinned" closed by hand, until the app quits.
  static var sidebarPinnedClosed: Self {
    Self[.inMemory("sidebarPinnedClosed"), default: false]
  }
}

/// Holder that keeps the last `SidebarStructureInputs` out of `State`
/// equality. The snapshot is a pure function of the rest of `State` and no
/// consumer reads it, so letting it participate would make two states that
/// render identically compare unequal and force every TestStore case to
/// mirror a cache key it never sees.
struct SidebarStructureInputsCache: Equatable {
  var last: SidebarStructureInputs?

  static func == (lhs: Self, rhs: Self) -> Bool { true }
}

extension RepositoriesFeature.State {
  /// Equatable-diffs the freshly-built structure against the cached one so a
  /// no-op rebuild doesn't invalidate SwiftUI observation, behind an input
  /// snapshot so an unchanged input set skips the rebuild itself.
  mutating func recomputeSidebarStructureIfChanged() {
    @Shared(.sidebarSectionSort) var sectionSort
    @Shared(.sidebarPinnedClosed) var isPinnedClosed
    let inputs = SidebarStructureInputs(state: self, sectionSort: sectionSort, isPinnedClosed: isPinnedClosed)
    let last = sidebarStructureInputs.last
    guard last != inputs else { return }
    sidebarStructureInputs.last = inputs
    var new = sidebarStructure
    if last.map(inputs.hasSamePlaces) == true {
      showStatuses(of: listedSidebarItems(), in: &new)
    } else {
      new = computeSidebarStructure(
        sectionSort: sectionSort,
        isPinnedClosed: isPinnedClosed,
        keepingNamesOf: last.map(inputs.hasSameNames) == true ? sidebarStructure : nil
      )
    }
    if new != sidebarStructure {
      sidebarStructure = new
    }
    // A status can take a selected row out of a filtered list, and closing a group those in it. Then they are no
    // longer targets.
    if statusFilter != .all || last.map({ $0.statusFilter != .all }) == true || sidebarSelectedWorktreeIDs.count > 1 {
      recomputeSidebarSelectionSliceIfChanged()
    }
    recomputeStatusCountsIfChanged()
  }

  func isHiddenByFilter(_ rowID: Worktree.ID) -> Bool {
    statusFilter != .all && !sidebarStructure.hoistedRowIDs.contains(rowID)
  }

  /// Every worktree the sidebar can list: not archived, or archived with its
  /// delete script still running.
  func listedSidebarItems() -> [SidebarItemFeature.State] {
    let archived = archivedWorktreeIDSet
    return sidebarItems.elements.filter { !archived.contains($0.id) || $0.lifecycle == .deletingScript }
  }

  private mutating func recomputeStatusCountsIfChanged() {
    var all = StatusCounts()
    var failed: Set<Worktree.ID> = []
    var byRepository: [Repository.ID: RepositoryStatusCounts] = [:]
    for item in listedSidebarItems() {
      let status = item.activity.status
      all.add(status)
      if status == .failed { failed.insert(item.id) }
      byRepository[item.repositoryID, default: .init()].all.add(status)
      for prefix in SidebarBranchNesting.ancestorPrefixes(of: item.branchName) {
        byRepository[item.repositoryID]?.byBranchPrefix[prefix, default: .init()].add(status)
      }
    }
    if all != statusCounts { statusCounts = all }
    if failed != failedRowIDs { failedRowIDs = failed }
    if byRepository != statusCountsByRepositoryID { statusCountsByRepositoryID = byRepository }
  }

  /// Apart from the counts: an agent can change without changing its worktree.
  mutating func recomputeAgentOverviewIfChanged() {
    let new = AgentOverview(
      items: listedSidebarItems().flatMap { item in
        item.agentSnapshot.statuses.map {
          .init(worktreeID: item.id, repositoryID: item.repositoryID, agent: $0)
        }
      }
    )
    if new != agentOverview { agentOverview = new }
  }

  /// Refreshes the cached `selectedWorktreeSlice` from the focused row, using
  /// an Equatable diff so observation only invalidates on a real change.
  /// Mirrors `recomputeSidebarStructureIfChanged()` for slice-affecting
  /// actions; per-leaf reads on `sidebarItems[id:]` happen here, not in views.
  mutating func recomputeSelectedWorktreeSliceIfChanged() {
    let new = selectedRow(for: selectedWorktreeID).map { SelectedWorktreeSlice($0) }
    if new != selectedWorktreeSlice {
      selectedWorktreeSlice = new
    }
  }

  /// Refreshes the cached `sidebarSelectionSlice` from the effective selection,
  /// Equatable-diffed so a no-op rebuild doesn't invalidate the sidebar's
  /// observation surface. Kept off `sidebarStructure` so an arrow-key selection
  /// move recomputes a `|selection|`-sized value, not the whole render plan.
  mutating func recomputeSidebarSelectionSliceIfChanged() {
    // Nobody archives, deletes or colours what they do not see. A single one is open beside the list, so it may be in a
    // closed group.
    let needsRow = sidebarSelectedWorktreeIDs.count > 1 || statusFilter != .all
    let visible = needsRow && sidebarStructure != .placeholder ? Set(sidebarStructure.hotkeySlots.map(\.id)) : nil
    let new = computeSidebarSelectionSlice { visible?.contains($0) == false }
    if new != sidebarSelectionSlice {
      sidebarSelectionSlice = new
    }
  }

  /// Drops open-action entries for repositories that left the roster. Pure: the
  /// resolution itself reads disk and lives in `.resolveOpenActions`, but pruning
  /// needs nothing but the roster.
  mutating func pruneOpenActionsForRemovedRepositoriesIfChanged() {
    guard openActionByRepositoryID.contains(where: { repositories[id: $0.key] == nil }) else { return }
    openActionByRepositoryID = openActionByRepositoryID.filter { repositories[id: $0.key] != nil }
  }

  mutating func recomputeEarlierEntriesIfChanged() {
    let new = sidebarPane == .notifications ? computeEarlierEntries() : []
    if new != earlierEntries { earlierEntries = new }
  }

  /// Equatable-diffs the agent list against the cache so the menu bar and the
  /// bell's list only rebuild when the rows they render actually change.
  mutating func recomputeAgentListIfChanged() {
    let new = computeAgentList()
    if new != agentList {
      agentList = new
    }
  }
}

/// Per-cache invalidation flag set returned by every reducer action. Exhaustive
/// switches over the action enums force every new case to declare which
/// post-reduce caches it touches; a missing case is a compile error rather
/// than a silent "skip the recompute".
struct CacheInvalidations: OptionSet {
  let rawValue: UInt8
  static let sidebarStructure = CacheInvalidations(rawValue: 1 << 0)
  static let selectedWorktreeSlice = CacheInvalidations(rawValue: 1 << 1)
  static let notifications = CacheInvalidations(rawValue: 1 << 2)
  static let sidebarSelectionSlice = CacheInvalidations(rawValue: 1 << 3)
  /// Barely a cache recompute: the post-reduce hook prunes entries for dropped
  /// repositories (pure) and launches the off-main resolution effect (the read).
  /// Set it on any arm whose inputs (the repository roster, the installed
  /// editors, the open-action settings) can change the map.
  static let openActionResolution = CacheInvalidations(rawValue: 1 << 4)
  /// The list of agents. Only an agent's status and the set of listed rows feed
  /// it, so the per-leaf terminal tick must not set it.
  static let agentOverview = CacheInvalidations(rawValue: 1 << 5)
  /// The row-derived sidebar caches. Excludes `.openActionResolution`,
  /// which is keyed by repository: no worktree-level mutation (rename, archive,
  /// delete, customize) can change the open-action map.
  static let allSidebar: CacheInvalidations = [
    .sidebarStructure, .selectedWorktreeSlice, .notifications, .sidebarSelectionSlice,
    .agentOverview,
  ]
  /// Every bit: the row-derived caches plus the roster-scoped open-action resolution.
  static let all: CacheInvalidations = [.allSidebar, .openActionResolution]
}

extension SidebarItemFeature.Action {
  var cacheInvalidations: CacheInvalidations {
    switch self {
    // `.sidebarSelectionSlice` because the context menu gates archive / delete
    // / rename on the selected rows' lifecycle.
    case .lifecycleChanged:
      return [.sidebarStructure, .selectedWorktreeSlice, .sidebarSelectionSlice, .agentOverview]
    case .agentSnapshotChanged, .failureChanged:
      return [.sidebarStructure, .agentOverview]
    // `.selectedWorktreeSlice` because the projection carries the focused row's
    // `runningScripts` (toolbar Run/Stop state). Never `.sidebarSelectionSlice`:
    // this is the per-leaf terminal tick and the selection slice projects none
    // of what it carries, so it must not walk the selection on every notification.
    case .terminalProjectionChanged:
      return [.sidebarStructure, .selectedWorktreeSlice, .notifications]
    case .pullRequestChanged, .pullRequestDetailApplied:
      return .selectedWorktreeSlice
    case .diffStatsChanged,
      .dragSessionChanged,
      .focusTerminalRequested, .focusTerminalConsumed:
      return []
    }
  }
}

extension RepositoriesFeature.Action {
  /// Exhaustive cache-invalidation map. Update this alongside every new
  /// `RepositoriesFeature.Action` case. Adding a case without listing it here
  /// is a compile error (no `default`), so we never silently regress the
  /// "post-reduce skips the recompute" path.
  var cacheInvalidations: CacheInvalidations {
    switch self {
    case .sidebarItems(.element(id: _, action: let inner)):
      return inner.cacheInvalidations
    case .sidebarItems:
      return []

    // Sidebar layout toggles only. `sidebarSectionSortChanged` re-orders repo/folder sections
    // without rewriting persisted drag order.
    case .sidebarNestByBranchChanged,
      .sidebarSectionSortChanged,
      .repositoryExpansionChanged, .branchNestExpansionChanged,
      .setAllSidebarGroupsExpanded,
      .setMoveNotifiedWorktreeToTop, .setStatusFilter,
      .worktreeLineChangesLoaded:
      return .sidebarStructure

    // Reorders rewrite the bucket order the selection slice's rows are walked
    // in, so the cached selection order would otherwise go stale.
    case .repositoriesMoved, .pinnedWorktreesMoved, .unpinnedWorktreesMoved:
      return [.sidebarStructure, .sidebarSelectionSlice]

    // Repository-roster changes (repos added, removed, or reloaded): the only
    // bulk arms that rewrite the open-action map's repo keys.
    case .repositoriesLoaded, .openRepositoriesFinished,
      .repositoryRemovalCompleted, .repositoriesRemoved,
      .removeFailedRepository, .remoteRepositoryResolved:
      return .all

    // The other inputs of the open-action map: the installed editors and the
    // per-repo / global open-action settings. Neither touches a sidebar row.
    case .setInstalledOpenActions, .openActionSettingsChanged:
      return .openActionResolution

    // Resolution itself: `.resolveOpenActions` runs the effect the bits above
    // arm, and `.openActionsResolved` only stores its result. Neither may re-arm
    // resolution, or the two would feed each other.
    case .resolveOpenActions, .openActionsResolved:
      return []

    // Worktree-set changes inside an unchanged repo roster.
    case .archiveWorktreeCommit, .unarchiveWorktree, .unarchiveWorktrees,
      .deleteWorktreeApply, .worktreeDeleted,
      .createWorktreeInRepository, .createRandomWorktreeInRepository,
      .autoDeleteExpiredArchivedWorktrees:
      return .allSidebar

    // `worktreeInfoEvent` is a pure effect-launcher (HEAD watcher tick): the
    // arm only spawns `.run { ... await send(.branchNameLoaded(...)) }` etc.
    // and never mutates `state`. The downstream `.worktreeBranchNameLoaded` /
    // `.repositoryPullRequestsLoaded` arms declare their own invalidations.
    case .worktreeInfoEvent:
      return []

    // Pure effect launcher: spawns the async SSH resolution, mutates no state.
    // The per-repo `.remoteRepositoryResolved` results recompute the caches.
    case .resolveRemoteRepositories:
      return []

    // Pure trampoline that defers the teardown to `archiveWorktreeCommit`
    // (issue #784); mutates no state itself.
    case .archiveWorktreeApply:
      return []

    // Pure signals observed by AppFeature to drain a parked CLI ack; no state.
    case .cliWorktreeAckCancelled, .archiveWorktreeApplied, .archiveWorktreeApplyFailed:
      return []

    // `worktreeBranchNameLoaded` mutates `worktree.name` via `updateWorktreeName`,
    // which feeds the titles in `agentList` and `earlierEntries`.
    case .worktreeBranchNameLoaded:
      return .allSidebar

    // Layout + slices but not the notification snapshot (no notification touch).
    // The pin flips and the create / script paths rewrite `isPinned`, the row
    // roster, or the selection, all of which the selection slice projects.
    case .createRandomWorktreeSucceeded, .createRandomWorktreeFailed,
      .pendingWorktreeProgressUpdated, .cancelPendingWorktree,
      .reopenFailedCreation, .dismissFailedCreation,
      .archiveScriptCompleted, .deleteScriptCompleted, .scriptCompleted,
      .worktreeCreationSettled,
      .pinWorktree, .unpinWorktree, .setWorktreesPinned:
      return [.sidebarStructure, .selectedWorktreeSlice, .sidebarSelectionSlice, .agentOverview]

    // Pull-request data isn't projected into the selection slice.
    case .repositoryPullRequestsLoaded:
      return [.sidebarStructure, .selectedWorktreeSlice]

    // Caches the re-fetched PR into the row; the open / failed arms mutate no row.
    case .pullRequestOpenFetchLoaded:
      return [.sidebarStructure, .selectedWorktreeSlice]

    // Only re-dispatches a per-row detail action, which declares its own.
    case .worktreePullRequestDetailLoaded:
      return []

    // Palette items rebuild on demand; no row-derived cache reads the forge.
    // Teardown clears rows via per-row dispatches that declare their own.
    case .repositoryForgeResolved, .forgeIntegrationDisabled:
      return []

    // Fills or empties `earlierEntries`.
    case .toggleNotificationsPane:
      return .notifications

    // Selection changes refresh both selection-derived caches.
    case .selectionChanged, .selectWorktree, .selectArchivedWorktrees,
      .selectNextWorktree, .selectPreviousWorktree, .selectWorktreeAtHotkeySlot,
      .worktreeHistoryBack, .worktreeHistoryForward,
      .setSidebarSelectedWorktreeIDs:
      return [.selectedWorktreeSlice, .sidebarSelectionSlice]

    // Titles and colours reach the rows, the repository tags and the notification groups.
    case .setWorktreeAppearance, .setColor, .commitRename:
      return .allSidebar
    // The first two open what hides the row; a rename also holds it in its place until it ends.
    case .revealSelectedWorktreeInSidebar, .beginRename, .cancelRename, .collapseOtherRepositories:
      return .sidebarStructure
    // Ends the failure of a script; the agents answer for themselves.
    case .agentStatus(.markWorktreesRead):
      return [.sidebarStructure, .selectedWorktreeSlice, .sidebarSelectionSlice]
    // Branch rename updates the worktree.name shown in the sidebar row and notification group.
    case .renameBranchPrompt(.presented(.delegate(.renamed))):
      return .allSidebar
    case .renameBranchPrompt:
      return []

    // Their answers mark rows as being archived or deleted.
    case .archiveQuestion(.presented):
      return .allSidebar
    case .archiveQuestion, .deletionQuestion, .expiryQuestion, .shorterArchivePeriodRequested:
      return []

    // The two confirm handlers that seed `removingRepositoryIDs` and resync the
    // sidebar. `syncSidebar` is the only path that births or kills a row, and it
    // flips a pending row's lifecycle to `.deleting`, which every row-derived
    // cache projects (the context menu gates archive / delete / rename on it).
    case .confirmDeleteSidebarItems, .confirmDeleteRepository:
      return .allSidebar
    // Everything else is UI / effects / transient state, no cache touched.
    case .task, .setOpenPanelPresented,
      .agentStatus,
      .requestAddRemoteRepository, .requestEditRemoteRepository, .remoteConnectionForm,
      .requestCloneRepository, .cloneRepositoryForm, .clone,
      .loadPersistedRepositories,
      .removeRemoteRepository,
      .refreshWorktrees, .reloadRepositories,
      // Blocked-git warning rows recompute via the paired bulk load action that
      // always follows `.gitEnvironmentChanged`, so this needs no invalidation.
      .gitEnvironmentChanged,
      .openRepositories, .repositoryRootsResolved,
      .consumePendingSidebarReveal, .consumeTerminalFocus,
      .createRandomWorktree,
      .promptedWorktreeCreationDataLoaded, .promptedWorktreeBranchesLoaded,
      .startPromptedWorktreeCreation,
      .promptedWorktreeCreationChecked,
      .requestArchiveWorktree, .requestArchiveWorktrees,
      .archiveWorktreeConfirmed,
      .requestDeleteSidebarItems, .deletionRefused, .deleteSidebarItemConfirmed,
      .automaticDeletionKept, .deleteWorktreeFailed,
      .requestDeleteRepository, .requestRemoveFailedRepository, .removalQuestion,
      .refreshGithubIntegrationAvailability,
      .githubIntegrationAvailabilityUpdated,
      .repositoryPullRequestRefreshCompleted,
      .setGithubIntegrationEnabled,
      .setMergedWorktreeAction,
      .setAutoDeleteArchivedWorktreesAfterDays,
      .pullRequestAction,
      .openSelectedWorktreePullRequest, .pullRequestOpenFetchFailed,
      .showMessage, .dismissMessage, .messageActionTapped,
      .retryRepository, .retryGitEnvironment, .pullRequestQuestion,
      .toggleInspectorPane, .setInspectorPresented,
      .fileExplorer,
      .delayedPullRequestRefresh,
      .openRepositorySettings,
      .requestRenameBranch,
      .contextMenuOpenWorktree, .contextMenuRunScript,
      .worktreeCreationPrompt,
      .delegate:
      return []
    }
  }
}

extension RepositoriesFeature.State {
  /// Single source of truth for the post-reduce cache recompute. The
  /// production hook in `RepositoriesFeature.body` and the test mirror in
  /// `RepositoriesSidebarTestHelpers` both call this so a new cache lands
  /// in one place instead of needing two coordinated updates.
  ///
  /// Pure by contract: every recompute here is a function of state alone.
  /// `.openActionResolution` only prunes here; resolving an entry reads that
  /// repository's `supacode.json`, and a reducer must not touch disk.
  @MainActor
  mutating func applyCacheRecomputes(_ invalidations: CacheInvalidations) {
    if invalidations.contains(.sidebarStructure) {
      recomputeSidebarStructureIfChanged()
    }
    if invalidations.contains(.agentOverview) {
      recomputeAgentOverviewIfChanged()
    }
    if invalidations.contains(.selectedWorktreeSlice) {
      recomputeSelectedWorktreeSliceIfChanged()
    }
    if invalidations.contains(.sidebarSelectionSlice) {
      recomputeSidebarSelectionSliceIfChanged()
    }
    // A message alone changes the list only through the question of an agent that waits.
    if invalidations.contains(.agentOverview)
      || (invalidations.contains(.notifications) && !agentList.needsYou.isEmpty)
    {
      recomputeAgentListIfChanged()
    }
    if !invalidations.isDisjoint(with: [.agentOverview, .notifications]) {
      recomputeEarlierEntriesIfChanged()
    }
    if invalidations.contains(.openActionResolution) {
      pruneOpenActionsForRemovedRepositoriesIfChanged()
    }
  }

  /// Pinned worktree IDs across every repository in the user's repo order.
  /// Folders seed into `.unpinned` by default and only appear here after an
  /// explicit pin. Pinned still-creating
  /// pending rows are included; their pin intent lives on `PendingWorktree`,
  /// not the buckets.
  func orderedHighlightPinnedIDs() -> [SidebarItemID] {
    let archivedSet = archivedWorktreeIDSet
    var ids: [SidebarItemID] = []
    for repoID in orderedRepositoryIDs() {
      guard repositories[id: repoID] != nil else { continue }
      for worktreeID in sidebar.sections[repoID]?.buckets[.pinned]?.items.keys ?? [] {
        if archivedSet.contains(worktreeID) { continue }
        ids.append(worktreeID)
      }
      // Pinned still-creating rows aren't bucketed (their pin intent is
      // transient on `PendingWorktree`), so surface them here explicitly.
      for pending in pendingWorktrees where pending.repositoryID == repoID && pending.pinned {
        ids.append(pending.id)
      }
    }
    return ids
  }

  /// Derive the full sidebar render plan in a single pass. Called by the
  /// reducer (see `recomputeSidebarStructure(...)`); never call from a view
  /// body or the per-leaf reads here will observation-track every row at
  /// the parent and reintroduce the regression commit `0a1ed578` documents.
  /// Local git roots we can't read because git is environment-blocked: present
  /// in `repositoryRoots` but with no loaded repository and no failure entry
  /// while the gate is active. Rendered as warning rows, and shielded from
  /// terminal prune so a transient gate doesn't tear down their live sessions.
  var environmentBlockedRepositoryIDs: Set<Repository.ID> {
    guard gitEnvironmentError != nil else { return [] }
    return Set(
      repositoryRoots
        .map { RepositoryID($0.standardizedFileURL.path(percentEncoded: false)) }
        .filter { repositories[id: $0] == nil && loadFailuresByID[$0] == nil }
    )
  }

  func computeSidebarStructure(
    sectionSort: SidebarSectionSort = .default,
    isPinnedClosed: Bool = false,
    keepingNamesOf previous: SidebarStructure? = nil
  ) -> SidebarStructure {
    if !isInitialLoadComplete, repositories.isEmpty {
      return SidebarStructure(
        sections: [.placeholder],
        hoistedRowIDs: [],
        hotkeySlots: [],
        repositoryHighlightByID: [:],
        reorderableRepositoryIDs: []
      )
    }

    let items = listedSidebarItems()
    let hoists = highlightHoists(of: items)
    let hoistedIDs = hoists.flatMap(\.rowIDs)
    let hoisted = Set(hoistedIDs)
    // A filtered sidebar is the one list of matches, without repositories.
    let repoSections =
      statusFilter == .all
      ? buildRepositorySections(
        hoisted: hoisted,
        worktreeCounts: Dictionary(items.map { ($0.repositoryID, 1) }, uniquingKeysWith: +),
        sectionSort: sectionSort
      )
      : RepositorySectionsBuild(sections: [], reorderableRepositoryIDs: [])
    let sections: [SidebarStructure.Section] =
      hoists.map { .highlight(kind: $0.kind, rowIDs: $0.rowIDs) } + repoSections.sections
    let hotkeySlots = visibleSlots(
      hoistedIDs: isPinnedClosed ? hoists.filter { $0.kind != .pinned }.flatMap(\.rowIDs) : hoistedIDs,
      hoisted: hoisted,
      sections: sections
    )
    // A filter shows only the matches; until it ends, the numbers stay as they were.
    let pinned = Set(orderedHighlightPinnedIDs())
    let numberedIDs = (statusFilter == .all ? sections.flatMap(\.rowIDs) : sidebarStructure.numberedRowIDs)
      .filter(pinned.contains).prefix(AppShortcuts.worktreeSelection.count)
    let headingByID = previous?.headingByID ?? repositoryHeadings()

    var structure = SidebarStructure(
      sections: sections,
      hoistedRowIDs: hoisted,
      hotkeySlots: hotkeySlots,
      numberedRowIDs: Array(numberedIDs),
      repositoryHighlightByID: repositoryHighlights(for: hoistedIDs),
      reorderableRepositoryIDs: repoSections.reorderableRepositoryIDs,
      headingByID: headingByID,
      nameTailByID: previous?.nameTailByID ?? nameTails(of: items),
      isPinnedClosed: isPinnedClosed,
      isFiltered: statusFilter != .all
    )
    showStatuses(of: items, in: &structure)
    return structure
  }

  /// Everything a status changes in the structure without moving a row.
  private func showStatuses(of items: [SidebarItemFeature.State], in structure: inout SidebarStructure) {
    let missing = Dictionary(grouping: items.filter { $0.activity.status == .missing }, by: \.repositoryID)
    structure.missingRowIDs = missing.filter { $0.value.count > 1 }.mapValues { $0.map(\.id) }
    let status = { (id: Worktree.ID) in sidebarItems[id: id]?.activity.status }
    structure.scrollMarks = structure.scrollMarks(in: structure.listSections, status: status)
    structure.topScrollMarks = structure.scrollMarks(in: structure.topSections, status: status)
  }

  private func repositoryHeadings() -> [Repository.ID: SidebarRepositoryHeading] {
    let expanded = expandedRepositoryIDs
    return Dictionary(
      uniqueKeysWithValues: repositories.map { repository in
        (
          repository.id,
          SidebarRepositoryHeading(
            name: Repository.sidebarDisplayName(
              custom: sidebar.customTitle(for: repository), fallback: repository.name),
            color: sidebar.customColor(for: repository),
            hostInfo: repository.host?.displayAuthority,
            isExpanded: expanded.contains(repository.id)
          )
        )
      })
  }

  private func nameTails(of items: [SidebarItemFeature.State]) -> [Worktree.ID: Int] {
    var tails: [Worktree.ID: Int] = [:]
    for rows in Dictionary(grouping: items, by: \.repositoryID).values {
      let lengths = KitNameShortener.tailLengths(in: rows.map(\.branchName))
      for row in rows { tails[row.id] = lengths[row.branchName] }
    }
    return tails
  }

  /// The groups that are switched on, for the unfiltered sidebar.
  var groupsAtTop: Set<SidebarStructure.HighlightKind> {
    Set(groupSwitches.filter(\.value.wrappedValue).keys)
  }

  /// One group at the top of the sidebar, in display order.
  struct HighlightHoist {
    let kind: SidebarStructure.HighlightKind
    let rowIDs: [Worktree.ID]
  }

  /// The groups that are switched on. A worktree is in the one for its status,
  /// else in Pinned, else in its repository. With a filter: only that group,
  /// also when it is empty, so the sidebar can say that nothing matches.
  private func highlightHoists(of items: [SidebarItemFeature.State]) -> [HighlightHoist] {
    var rowIDs = statusGroups(of: items)
    if let kind = SidebarStructure.HighlightKind(filter: statusFilter) {
      let ids = rowIDs[kind] ?? []
      return [HighlightHoist(kind: kind, rowIDs: kind == .working ? unreadFirst(ids) : ids)]
    }
    if groupsAtTop.contains(.pinned) {
      let placed = Set(rowIDs.values.joined())
      let pinned = SidebarHighlightOrdering.byName(
        orderedHighlightPinnedIDs().compactMap { id in
          guard !placed.contains(id), let item = sidebarItems[id: id] else { return nil }
          return .init(id: id, branchName: item.branchName)
        }
      )
      rowIDs[.pinned] = unreadFirst(pinned)
    }
    rowIDs[.working] = rowIDs[.working].map(unreadFirst)
    return SidebarStructure.HighlightKind.allCases.compactMap { kind in
      guard let ids = rowIDs[kind], !ids.isEmpty else { return nil }
      return HighlightHoist(kind: kind, rowIDs: ids)
    }
  }

  /// The rows of each status that has a group now, or of the one that is filtered for; unread ones are not yet first.
  fileprivate func statusGroups(
    of items: [SidebarItemFeature.State]
  ) -> [SidebarStructure.HighlightKind: [Worktree.ID]] {
    let groups = groupsAtTop
    var rowIDs: [SidebarStructure.HighlightKind: [Worktree.ID]] = [:]
    for filter in StatusFilter.allCases {
      guard let kind = SidebarStructure.HighlightKind(filter: filter),
        statusFilter == .all ? groups.contains(kind) : filter == statusFilter
      else { continue }
      rowIDs[kind] = longestFirst(items, in: filter)
    }
    return rowIDs
  }

  /// The order is kept among the unread ones and among the others.
  private func unreadFirst(_ ids: [Worktree.ID]) -> [Worktree.ID] {
    guard moveNotifiedWorktreeToTop else { return ids }
    var unread: [Worktree.ID] = []
    var others: [Worktree.ID] = []
    for id in ids {
      if sidebarItems[id: id]?.hasUnseenNotifications == true { unread.append(id) } else { others.append(id) }
    }
    return unread + others
  }

  /// The unread rows that stand in Pinned or Working, the only groups `unreadFirst` orders. Any other notification
  /// leaves the structure as it is.
  fileprivate func unreadFirstRowIDs() -> Set<Worktree.ID> {
    guard moveNotifiedWorktreeToTop, statusFilter == .all || statusFilter == .working else { return [] }
    let unread = sidebarItems.elements.filter(\.hasUnseenNotifications)
    guard !unread.isEmpty else { return [] }
    let archived = archivedWorktreeIDSet
    let groups = groupsAtTop
    let pinned = statusFilter == .all && groups.contains(.pinned) ? Set(orderedHighlightPinnedIDs()) : []
    let shown = unread.filter { item in
      let status = shownActivity(of: item).status
      let group = StatusFilter.allCases.first { $0 != .all && $0.includes(status) }
        .flatMap(SidebarStructure.HighlightKind.init(filter:))
      if group == .working, groups.contains(.working) || statusFilter == .working {
        return !archived.contains(item.id) || item.lifecycle == .deletingScript
      }
      return pinned.contains(item.id) && group.map(groups.contains) != true
    }
    return Set(shown.map(\.id))
  }

  /// While its name is typed the row stays where it is.
  private func shownActivity(of item: SidebarItemFeature.State) -> ActivityState {
    (renaming?.rowID == item.id ? renaming?.activity : nil) ?? item.activity
  }

  private func longestFirst(
    _ items: [SidebarItemFeature.State], in filter: StatusFilter
  ) -> [Worktree.ID] {
    SidebarHighlightOrdering.byLongest(
      items.compactMap { item in
        let activity = shownActivity(of: item)
        guard filter.includes(activity.status) else { return nil }
        return .init(id: item.id, branchName: item.branchName, since: activity.since)
      }
    )
  }

  /// The `repo` tag for every repository that has one of these rows.
  func repositoryHighlights(for rowIDs: [Worktree.ID]) -> [Repository.ID: SidebarHighlightRepoTag] {
    var tags: [Repository.ID: SidebarHighlightRepoTag] = [:]
    let worktreeCounts = Dictionary(listedSidebarItems().map { ($0.repositoryID, 1) }, uniquingKeysWith: +)
    for id in rowIDs {
      guard let repositoryID = sidebarItems[id: id]?.repositoryID, tags[repositoryID] == nil,
        let repository = repositories[id: repositoryID]
      else { continue }
      tags[repositoryID] = SidebarHighlightRepoTag(
        repoName: Repository.sidebarDisplayName(
          custom: sidebar.customTitle(for: repository),
          fallback: repository.name
        ),
        repoColor: sidebar.customColor(for: repository),
        hostInfo: repository.host?.displayAuthority,
        isOneLine: repository.isGitRepository && worktreeCounts[repositoryID] == 1
      )
    }
    return tags
  }

  /// Per-repo dispatch output.
  private struct RepositorySectionsBuild {
    var sections: [SidebarStructure.Section]
    var reorderableRepositoryIDs: [Repository.ID]
  }

  private func buildRepositorySections(
    hoisted: Set<Worktree.ID>,
    worktreeCounts: [Repository.ID: Int],
    sectionSort: SidebarSectionSort
  ) -> RepositorySectionsBuild {
    var sections: [SidebarStructure.Section] = []
    var reorderableRepositoryIDs: [Repository.ID] = []
    let blockedRepositoryIDs = environmentBlockedRepositoryIDs
    let pendingIDsByRepo: [Repository.ID: Set<Worktree.ID>] = Dictionary(
      grouping: pendingWorktrees,
      by: \.repositoryID
    ).mapValues { Set($0.map(\.id)) }
    // Failed local repos have no `repositories[id:]` entry, so resolve their
    // root from the persisted `repositoryRoots` instead.
    let localRootsByID: [Repository.ID: URL] = Dictionary(
      uniqueKeysWithValues: repositoryRoots.map {
        (RepositoryID($0.standardizedFileURL.path(percentEncoded: false)), $0.standardizedFileURL)
      }
    )

    // Local and remote repositories share one flat, reorderable order driven by
    // `orderedRepositoryIDs()` (local roots and host-keyed remote ids honoring
    // the persisted sidebar order). Remote repos are no longer pinned below the
    // local ones: the user can interleave local and remote rows by drag.
    // `reorderableRepositoryIDs` mirrors that persisted order 1:1 (even ids with
    // no rendered section, e.g. a still-loading root or a hoisted folder) so the
    // offset-based `.repositoriesMoved` move maps cleanly back, regardless of the
    // display order `sectionSort` draws. Drag is disabled in the view while
    // sorted, so the persisted key order is never rewritten.
    let persistedRepositoryIDs = orderedRepositoryIDs()
    let displayRepositoryIDs = sectionSort.ordered(persistedRepositoryIDs) { id in
      repositorySidebarSortName(for: id, localRootsByID: localRootsByID)
    }
    reorderableRepositoryIDs = persistedRepositoryIDs
    for repositoryID in displayRepositoryIDs {
      let repository = repositories[id: repositoryID]
      let isRemote = repository?.host != nil

      // A disconnected remote keeps a placeholder repository (so it isn't
      // pruned) plus a load failure; render it like a missing local folder.
      // So does one that is still being connected.
      let isConnecting =
        repository?.worktrees.isEmpty == true && resolvingRemoteRepositoryIDs.contains(repositoryID)
      if loadFailuresByID[repositoryID] != nil || isConnecting {
        guard let rootURL = localRootsByID[repositoryID] ?? repository?.rootURL else { continue }
        let sectionEntry = sidebar.sections[repositoryID]
        // A folder's custom name / color live on its synthetic folder-worktree
        // item (the row is a worktree row), not the section, so fall back to it.
        let folderItem = sectionEntry?.folderWorktreeItem(for: repositoryID)
        sections.append(
          .failedRepository(
            repositoryID: repositoryID,
            rootURL: rootURL,
            customTitle: sectionEntry?.title ?? folderItem?.title,
            color: sectionEntry?.color ?? folderItem?.color,
            isRemote: isRemote
          )
        )
        continue
      }

      // A git root we couldn't list because git itself is environment-blocked.
      // Surface a warning row so the repo doesn't look removed. Folder roots keep
      // a repository entry, so they never fall here.
      if blockedRepositoryIDs.contains(repositoryID), let rootURL = localRootsByID[repositoryID] {
        let sectionEntry = sidebar.sections[repositoryID]
        let folderItem = sectionEntry?.folderWorktreeItem(for: repositoryID)
        sections.append(
          .environmentBlockedRepository(
            repositoryID: repositoryID,
            rootURL: rootURL,
            customTitle: sectionEntry?.title ?? folderItem?.title,
            color: sectionEntry?.color ?? folderItem?.color
          )
        )
        continue
      }

      guard let repository else { continue }

      if !repository.isGitRepository {
        guard let folderRowID = repository.folderRowID, !hoisted.contains(folderRowID) else { continue }
        sections.append(.folder(repositoryID: repositoryID, rowID: folderRowID))
        continue
      }

      let groups = SidebarItemGroup.computeSlots(
        in: self,
        repositoryID: repositoryID,
        pendingIDs: pendingIDsByRepo[repositoryID] ?? [],
        hoistedRowIDs: hoisted,
        nestWorktreesByBranch: sidebarNestWorktreesByBranch && repository.isGitRepository
      )
      if worktreeCounts[repositoryID] == 1 {
        // Hoisted, the repository has nothing left to show here, like a folder.
        if let rowID = groups.flatMap(\.rowIDs).first {
          sections.append(.singleWorktree(repositoryID: repositoryID, rowID: rowID))
        }
        continue
      }
      sections.append(.repository(repositoryID: repositoryID, groups: groups))
    }

    return RepositorySectionsBuild(
      sections: sections,
      reorderableRepositoryIDs: reorderableRepositoryIDs
    )
  }

  /// Sidebar title used when section sort is `.alphabetical`, matching each
  /// section's rendered header: a git section shows the section title, a folder
  /// row shows its worktree-item title, and a failed / blocked row shows the
  /// section title, else the folder-item title, else the last path component.
  func repositorySidebarSortName(
    for repositoryID: Repository.ID,
    localRootsByID: [Repository.ID: URL]
  ) -> String {
    let sectionEntry = sidebar.sections[repositoryID]
    let folderItem = sectionEntry?.folderWorktreeItem(for: repositoryID)
    if let repository = repositories[id: repositoryID] {
      // A folder row renders from its synthetic worktree item, so a section
      // title left over from a prior git-repo customization must not leak in.
      let customTitle = repository.isGitRepository ? sectionEntry?.title : folderItem?.title
      return Repository.sidebarDisplayName(custom: customTitle, fallback: repository.name)
    }
    let customTitle = sectionEntry?.title ?? folderItem?.title
    if let rootURL = localRootsByID[repositoryID] {
      return Repository.sidebarDisplayName(
        custom: customTitle,
        fallback: Repository.name(for: rootURL)
      )
    }
    // Unreachable for a rendered section: the build loop's guards drop any id
    // absent from both maps, so this only orders a slot that is then discarded.
    return Repository.sidebarDisplayName(custom: customTitle, fallback: repositoryID.rawValue)
  }

  private func visibleSlots(
    hoistedIDs: [Worktree.ID],
    hoisted: Set<Worktree.ID>,
    sections: [SidebarStructure.Section]
  ) -> [HotkeyWorktreeSlot] {
    let perRepoVisibleIDs = hotkeyEligibleIDs(in: sections)
    var order = hoistedIDs
    for id in perRepoVisibleIDs where !hoisted.contains(id) {
      order.append(id)
    }
    return hotkeyWorktreeSlots(for: order)
  }

  /// Walk the freshly-built sections to extract visible per-repo row IDs in
  /// the same top-down order the user sees them. Skips group headers (only
  /// leaves get hotkeys) and archived rows shown for their delete script.
  private func hotkeyEligibleIDs(in sections: [SidebarStructure.Section]) -> [Worktree.ID] {
    let expandedRepoIDs = expandedRepositoryIDs
    let archivedIDs = archivedWorktreeIDSet
    var ids: [Worktree.ID] = []
    for section in sections {
      switch section {
      case .highlight, .placeholder, .failedRepository, .environmentBlockedRepository:
        continue
      case .folder(_, let rowID), .singleWorktree(_, let rowID):
        ids.append(rowID)
      case .repository(let repositoryID, let groups):
        guard expandedRepoIDs.contains(repositoryID) else { continue }
        for case .leaf(let rowID, _, _) in groups.flatMap(\.rows) where !archivedIDs.contains(rowID) {
          ids.append(rowID)
        }
      }
    }
    return ids
  }
}

extension SidebarItemGroup {
  /// Split one repo's bucketed item IDs into the four ordered slots the
  /// sidebar renders (`main`, `pinnedTail`, `pending`, `unpinnedTail`), then
  /// filter against `hoistedRowIDs` and dedupe across slots via a seen-set
  /// so a row that survived a pre-existing double-bucket pre-state renders
  /// in at most one position (priority order: main > pinnedTail > pending >
  /// unpinnedTail).
  ///
  /// `nestWorktreesByBranch` should be the effective per-repo value
  /// (`@Shared(.sidebarNestWorktreesByBranch)` gated on `isGitRepository`).
  /// When set, the pinned and unpinned tails are sorted by branch name
  /// (case-insensitive) to match `SidebarBranchNesting.buildRows`, so the
  /// hotkey / arrow projection that walks `rowIDs` sees the same top-down
  /// order the view renders. Main and pending slots stay in bucket order
  /// (they don't participate in branch nesting).
  static func computeSlots(
    in state: RepositoriesFeature.State,
    repositoryID: Repository.ID,
    pendingIDs: Set<Worktree.ID>,
    hoistedRowIDs: Set<Worktree.ID>,
    nestWorktreesByBranch: Bool
  ) -> [SidebarItemGroup] {
    guard let bucket = state.sidebarGrouping.bucketsByRepository[repositoryID] else { return [] }
    let pinnedRows = bucket[.pinned]
    let unpinnedRows = bucket[.unpinned]

    // Scan the whole pinned bucket: rebuild seeds main at index 0, but a
    // corrupted persisted `.pinned` (hand-edit, migrator race) may surface
    // main at a non-zero position. Matching `orderedPinnedWorktreeIDs`'s
    // any-position filter keeps `pinnedTail` and the reducer's source list
    // in agreement for `translateFilteredMove`.
    let rawMainID: SidebarItemID? = pinnedRows.first(where: { id in
      state.sidebarItems[id: id]?.isMainWorktree == true
    })

    var seen: Set<Worktree.ID> = []
    var mainID: SidebarItemID?
    if let rawMainID {
      seen.insert(rawMainID)
      if !hoistedRowIDs.contains(rawMainID) { mainID = rawMainID }
    }

    var rawPinnedTail: [SidebarItemID] = []
    for id in pinnedRows where id != rawMainID && !seen.contains(id) {
      rawPinnedTail.append(id)
      seen.insert(id)
    }
    var rawPendingTail: [SidebarItemID] = []
    for id in unpinnedRows where pendingIDs.contains(id) && !seen.contains(id) {
      rawPendingTail.append(id)
      seen.insert(id)
    }
    var rawUnpinnedTail: [SidebarItemID] = []
    for id in unpinnedRows where !pendingIDs.contains(id) && !seen.contains(id) {
      rawUnpinnedTail.append(id)
      seen.insert(id)
    }

    // Read live lifecycle here (the `.deletingScript` flip recomputes the
    // structure but not the grouping). Render-only: the surfaced row is absent
    // from the nav, hotkey, and multi-select projections, which exclude archived.
    if let archivedItems = state.sidebar.sections[repositoryID]?.buckets[.archived]?.items {
      for id in archivedItems.keys
      where state.sidebarItems[id: id]?.lifecycle == .deletingScript && !seen.contains(id) {
        rawUnpinnedTail.append(id)
        seen.insert(id)
      }
    }

    var pinnedTail = rawPinnedTail.filter { !hoistedRowIDs.contains($0) }
    let pendingTail = rawPendingTail.filter { !hoistedRowIDs.contains($0) }
    var unpinnedTail = rawUnpinnedTail.filter { !hoistedRowIDs.contains($0) }

    if nestWorktreesByBranch {
      pinnedTail = sortedByBranchName(pinnedTail, in: state)
      unpinnedTail = sortedByBranchName(unpinnedTail, in: state)
    }

    var nestedRows: [SidebarBranchNesting.Row]?
    if nestWorktreesByBranch {
      let shown = Set(unpinnedTail)
      nestedRows = SidebarBranchNesting.buildRows(
        itemIDs: rawUnpinnedTail,
        branchNames: Dictionary(
          rawUnpinnedTail.compactMap { id in state.sidebarItems[id: id].map { (id, $0.branchName) } },
          uniquingKeysWith: { first, _ in first }),
        collapsedPrefixes: state.sidebar.sections[repositoryID]?.buckets[.unpinned]?.collapsedBranchPrefixes ?? []
      )
      .filter { row in
        if case .leaf(let id, _, _) = row { shown.contains(id) } else { true }
      }
    }

    return [
      SidebarItemGroup(
        slot: .main,
        repositoryID: repositoryID,
        rowIDs: mainID.map { [$0] } ?? []
      ),
      SidebarItemGroup(
        slot: .pinnedTail,
        repositoryID: repositoryID,
        rowIDs: pinnedTail,
        nestedRows: nestWorktreesByBranch
          ? pinnedTail.map { .leaf(id: $0, depth: 0, displayName: nil) } : nil
      ),
      SidebarItemGroup(
        slot: .pending,
        repositoryID: repositoryID,
        rowIDs: pendingTail
      ),
      SidebarItemGroup(
        slot: .unpinnedTail,
        repositoryID: repositoryID,
        rowIDs: unpinnedTail,
        nestedRows: nestedRows
      ),
    ]
  }

  /// Case-insensitive sort by `branchName`, matching `SidebarBranchNesting.buildRows`.
  /// Fallback to the row id keeps a transient missing leaf from breaking sort
  /// stability rather than crashing. `id` is the final tie-break so equal
  /// branch names keep a deterministic order.
  private static func sortedByBranchName(
    _ ids: [SidebarItemID],
    in state: RepositoriesFeature.State
  ) -> [SidebarItemID] {
    ids.sorted { lhs, rhs in
      let lhsName = state.sidebarItems[id: lhs]?.branchName ?? lhs.rawValue
      let rhsName = state.sidebarItems[id: rhs]?.branchName ?? rhs.rawValue
      return SidebarHighlightOrdering.branchNameOrdersBefore(lhsName, id: lhs, rhsName, id: rhs)
    }
  }

  /// The action for a drag inside this group. Counts in the same list as the reducer, which leaves the main worktree
  /// out even where it is stored among the pinned or the others.
  func move(
    _ offsets: IndexSet, to destination: Int, in state: RepositoriesFeature.State
  ) -> RepositoriesFeature.Action? {
    guard moveBehavior != .disabled, let repository = state.repositories[id: repositoryID] else { return nil }
    let isPinned = slot == .pinnedTail
    let fullIDs =
      isPinned ? state.orderedPinnedWorktreeIDs(in: repository) : state.orderedUnpinnedWorktreeIDs(in: repository)
    guard
      let move = Self.translateFilteredMove(
        offsets: offsets, destination: destination, visibleIDs: rowIDs, fullIDs: fullIDs)
    else { return nil }
    return isPinned
      ? .pinnedWorktreesMoved(repositoryID: repositoryID, move.offsets, move.destination)
      : .unpinnedWorktreesMoved(repositoryID: repositoryID, move.offsets, move.destination)
  }

  /// SwiftUI emits `.onMove` offsets/destination against the *visible* rows
  /// (the post-hoisting filter). The reducer's `pinnedWorktreesMoved` /
  /// `unpinnedWorktreesMoved` mutates the *full* bucket. Translate visible
  /// indices to full-bucket indices before dispatching so a reorder inside a
  /// bucket with hoisted rows lands the dragged row at the visible target
  /// without disturbing hoisted siblings' relative positions.
  ///
  /// Returns `nil` if the inputs disagree (visible id not present in full,
  /// or out-of-range offset / destination); the caller should drop the move.
  static func translateFilteredMove(
    offsets: IndexSet,
    destination: Int,
    visibleIDs: [Worktree.ID],
    fullIDs: [Worktree.ID]
  ) -> (offsets: IndexSet, destination: Int)? {
    guard destination >= 0, destination <= visibleIDs.count else { return nil }
    var fullIndexByID: [Worktree.ID: Int] = [:]
    fullIndexByID.reserveCapacity(fullIDs.count)
    for (index, id) in fullIDs.enumerated() { fullIndexByID[id] = index }

    var translatedOffsets = IndexSet()
    for visibleIndex in offsets {
      guard visibleIDs.indices.contains(visibleIndex) else { return nil }
      guard let fullIndex = fullIndexByID[visibleIDs[visibleIndex]] else { return nil }
      translatedOffsets.insert(fullIndex)
    }

    let translatedDestination: Int
    if destination == visibleIDs.count {
      translatedDestination = fullIDs.count
    } else if let fullIndex = fullIndexByID[visibleIDs[destination]] {
      translatedDestination = fullIndex
    } else {
      return nil
    }
    return (translatedOffsets, translatedDestination)
  }
}

extension SidebarState.Section {
  /// A folder repo's custom title / color live on its synthetic folder-worktree
  /// item (the row is a worktree row), keyed by the repo id string.
  func folderWorktreeItem(for repositoryID: Repository.ID) -> SidebarState.Item? {
    let folderID = WorktreeID(repositoryID.rawValue)
    return buckets[.pinned]?.items[folderID] ?? buckets[.unpinned]?.items[folderID]
  }
}

extension SidebarState {
  /// The user-set title for a repository, wherever it lives: the section for
  /// git repositories, the synthetic folder-worktree item for folder (non-git)
  /// repositories. That is the row title the sidebar itself renders for a folder
  /// (`SidebarFolderRow`), with the section as a fallback for a remote folder
  /// whose row hasn't loaded yet.
  func customTitle(for repository: Repository) -> String? {
    let section = sections[repository.id]
    return repository.isGitRepository
      ? section?.title
      : (section?.folderWorktreeItem(for: repository.id)?.title ?? section?.title)
  }

  /// Tint counterpart to `customTitle(for:)`, same dual rule: a folder's color
  /// lives on its synthetic row, a git repository's on its section.
  func customColor(for repository: Repository) -> RepositoryColor? {
    let section = sections[repository.id]
    return repository.isGitRepository
      ? section?.color
      : (section?.folderWorktreeItem(for: repository.id)?.color ?? section?.color)
  }

  /// Title for a repository that never entered the roster (load failure /
  /// environment blocked), where git-vs-folder can't be known. The section
  /// wins, with the synthetic folder item as fallback, never the reverse: for
  /// a git repository the item keyed by the repo root is its main worktree
  /// row, whose title is not the repository's.
  func customTitleForUnloadedRepository(_ repositoryID: Repository.ID) -> String? {
    let section = sections[repositoryID]
    return section?.title ?? section?.folderWorktreeItem(for: repositoryID)?.title
  }
}
