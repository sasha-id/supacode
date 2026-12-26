import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

/// Files inspector pane: what changed in the selected worktree, and its lazy,
/// per-directory file tree. Both are cached per worktree so switching back is
/// instant; while the pane is visible a sweep checks the changes and re-lists
/// directories whose mtime moved or vanished.
@Reducer
struct FileExplorerFeature {
  nonisolated static let initialListingLimit = 10_000
  nonisolated static let listingLimitStep = 25_000
  nonisolated static let sweepInterval: Duration = .seconds(5)
  /// How long a check may take before the last answer no longer counts as current.
  nonisolated static let lateAfter: Duration = .seconds(10)
  /// Most-recently-used worktree trees kept in memory.
  nonisolated static let cachedTreeLimit = 8

  private nonisolated static let logger = SupaLogger("FileExplorer")

  /// What the explorer is pointed at, derived by the parent after every action.
  nonisolated struct Context: Equatable, Sendable {
    var worktree: Worktree

    nonisolated enum Availability: Equatable, Sendable {
      case available(root: URL)
      case unavailable(UnavailabilityReason)
    }

    /// Single total derivation so "no root, no reason" is unrepresentable.
    var availability: Availability {
      guard worktree.host == nil else { return .unavailable(.remote) }
      guard !worktree.isMissing, let root = worktree.localWorkingDirectory else {
        return .unavailable(.missing)
      }
      return .available(root: root)
    }

    /// FileManager-safe root; `nil` for remote or missing worktrees.
    var root: URL? {
      guard case .available(let root) = availability else { return nil }
      return root
    }

    var unavailabilityReason: UnavailabilityReason? {
      guard case .unavailable(let reason) = availability else { return nil }
      return reason
    }
  }

  nonisolated enum UnavailabilityReason: Equatable, Sendable {
    case remote
    case missing
  }

  /// A pending move or paste of one or more files into a directory, carried on
  /// the conflict alert so a resolution can complete it. Bound to its worktree
  /// so switching worktrees mid-alert aborts rather than writing elsewhere.
  /// `sources` are absolute (they may come from the Finder); `destinationDirectory`
  /// is root-relative and re-resolved against the live root under `worktreeID`.
  nonisolated struct FileTransferPlan: Equatable, Sendable {
    var worktreeID: Worktree.ID
    var sources: [URL]
    var destinationDirectory: String
    var operation: FileTransferOperation
    /// The names the question lists; only these may be replaced.
    var collisions: [String] = []
  }

  /// Why a filesystem move, paste, or rename failed. Carries only the message
  /// the alert shows; the full error is logged.
  nonisolated struct FileMutationError: Error, Equatable, Sendable {
    let message: String
  }

  nonisolated enum FileList: Hashable, Sendable {
    case changed
    case all
  }

  nonisolated struct TreeState: Equatable, Sendable {
    /// Key of the root directory in `directories`.
    nonisolated static let rootPath = ""

    var root: URL
    /// Keyed by root-relative path, `Self.rootPath` for the root itself.
    var directories: [String: DirectoryNode] = [:]
    var expanded: Set<String> = []
    /// Root-relative path of the selected entry.
    var selectedPath: String?
    /// Uncommitted git state for the whole worktree, from one status call.
    /// Empty until the first probe lands, and for folder-kind worktrees.
    var gitStatus: GitStatusSnapshot = .empty
    /// A freshly created entry awaiting its inline rename, cleared once the view
    /// starts editing it (Finder-style new-folder naming).
    var pendingRename: String?
  }

  nonisolated struct DirectoryNode: Equatable, Sendable {
    /// A brand-new directory awaiting its first read.
    static let initialLoading = DirectoryNode(
      status: .loading(previous: nil),
      requestedLimit: FileExplorerFeature.initialListingLimit
    )

    var status: Status
    /// Cap requested from the client; grows by `listingLimitStep` on demand.
    var requestedLimit: Int

    enum Status: Equatable, Sendable {
      /// `previous` keeps rows on screen during a refresh re-list.
      case loading(previous: FileExplorerListing?)
      case loaded(FileExplorerListing)
      /// Terminal until explicitly retried, so one unreadable directory does
      /// not re-list on every rebuild. Deliberately drops previously rendered
      /// children: a directory that stopped reading fails visibly instead of
      /// showing rows that may no longer exist.
      case failed(FileExplorerListingError)
    }

    var listing: FileExplorerListing? {
      switch status {
      case .loading(let previous): previous
      case .loaded(let listing): listing
      case .failed: nil
      }
    }

    var failure: FileExplorerListingError? {
      guard case .failed(let error) = status else { return nil }
      return error
    }

    var isLoading: Bool {
      guard case .loading = status else { return false }
      return true
    }
  }

  @ObservableState
  struct State: Equatable {
    var isVisible = false
    var context: Context?
    var trees: [Worktree.ID: TreeState] = [:]
    /// MRU order for `trees` eviction; last element is the current worktree.
    var recentWorktreeIDs: [Worktree.ID] = []
    var list = FileList.changed
    var query = ""
    /// What `query` finds; `nil` without one.
    var search: FileSearch?
    /// Every file of the current worktree, read when a search first needs it.
    var allFiles: [String]?
    var showsIgnored = false
    /// Per worktree, none before the first answer. Beside the trees, so that a check
    /// which finds nothing new leaves the rows alone.
    var checks: [Worktree.ID: ChangeCheck] = [:]
    /// Asks the view to give the list the keyboard, once.
    var listWantsFocus = false
    var listHasFocus = false
    /// Destructive-discard confirmation and git-operation failures. Singular and
    /// app-modal, so it lives on `State`, not per-tree.
    @Presents var alert: AlertState<Action.Alert>?

    var activeTree: TreeState? {
      guard let id = activeWorktreeID else { return nil }
      return trees[id]
    }

    var activeWorktreeID: Worktree.ID? { context?.worktree.id }

    var selectedPath: String? {
      activeTree?.selectedPath
    }

    /// Whether git can say what changed; a plain folder only has its tree.
    var tracksChanges: Bool { context?.worktree.isFolder != true }

    /// The files as a flat list, or `nil` while the tree is shown.
    var flatPaths: [String]? {
      if let search { return search.paths }
      return tracksChanges && list == .changed ? activeTree?.gitStatus.changedPaths : nil
    }

    var check: ChangeCheck { activeWorktreeID.flatMap { checks[$0] } ?? .checking(previous: nil) }

    var checkFailed: Bool {
      guard case .failed = check else { return false }
      return true
    }

    fileprivate mutating func checkAgain(_ worktreeID: Worktree.ID) {
      guard let check = checks[worktreeID] else { return }
      checks[worktreeID] = .checking(previous: check.answeredAt)
    }

    /// The line at the bottom, `nil` before git's first answer.
    var footer: Footer? {
      check.answeredAt.map {
        Footer(summary: summary, isSearch: search != nil, check: check, checkedAt: $0)
      }
    }

    struct Footer: Equatable {
      let summary: String
      let isSearch: Bool
      let check: ChangeCheck
      let checkedAt: Date

      var words: String {
        if isSearch { return summary }
        return switch check {
        case .checking: "Checking changes…"
        case .done: summary
        case .failed: ""
        }
      }

      func age(at date: Date) -> String {
        let minutes = Int(date.timeIntervalSince(checkedAt) / 60)
        guard minutes > 0 else {
          return check == .done(checkedAt) ? "Checked just now" : "From a moment ago"
        }
        return minutes == 1 ? "From 1 minute ago" : "From \(minutes) minutes ago"
      }
    }

    /// What the list holds.
    var summary: String {
      guard let status = activeTree?.gitStatus else { return "" }
      if let search {
        let found = search.count == 1 ? "1 file found" : "\(search.count) files found"
        return search.count > search.paths.count ? "\(found), first \(search.paths.count) shown" : found
      }
      if tracksChanges, list == .changed {
        return status.changedPaths.isEmpty ? "" : "\(status.stagedCount) of \(status.changedPaths.count) staged"
      }
      let ignored = status.ignoredPrefixes.count
      guard ignored > 0 else { return "" }
      if showsIgnored { return "Ignored items shown" }
      return ignored == 1 ? "1 ignored item hidden" : "\(ignored) ignored items hidden"
    }

    /// Root listing failure, driving the pane-level unavailable state.
    var rootFailure: FileExplorerListingError? {
      activeTree?.directories[TreeState.rootPath]?.failure
    }

    /// The renderable root listing, current or held over during a re-list.
    var rootListing: FileExplorerListing? {
      activeTree?.directories[TreeState.rootPath]?.listing
    }
  }

  enum Action {
    /// Parent-driven reconciliation of the selected worktree and visibility.
    case contextChanged(Context?, isVisible: Bool)
    case directoryToggled(String)
    case showMoreTapped(directory: String)
    case refreshRequested
    /// Looks for a worktree's missing folder again.
    case folderCheckRequested
    case rowSelected(String?)
    case listPicked(FileList)
    case queryChanged(String)
    case allFilesLoaded(root: URL, [String])
    case searchCompleted(root: URL, query: String, FileSearch)
    case ignoredToggled
    case listFocusRequested
    case listFocusChanged(Bool)
    case showChangesRequested(path: String)
    case applicationBecameActive
    case listingLoaded(
      worktreeID: Worktree.ID,
      root: URL,
      directory: String,
      limit: Int,
      result: Result<FileExplorerListing, FileExplorerListingError>
    )
    case sweepTicked
    case sweepCompleted(worktreeID: Worktree.ID, changedDirectories: [String])
    /// The running check takes longer than usual.
    case checkRanLate(Worktree.ID)
    /// `nil` when git could not say.
    case gitStatusLoaded(worktreeID: Worktree.ID, root: URL, GitStatusSnapshot?)
    case stageRequested(path: String, stages: Bool)
    case discardRequested(path: String)
    /// Move any file or folder to the system Trash, regardless of git state.
    case trashRequested(path: String)
    case gitOperationCompleted(worktreeID: Worktree.ID, Result<Void, GitOperationError>)
    /// A drag-drop move (`.move`) or a paste (`.copy`) of files into a directory.
    case filesTransferRequested(sources: [URL], destinationDirectory: String, operation: FileTransferOperation)
    case transferConflictChecked(FileTransferPlan)
    case renameRequested(path: String, newName: String)
    /// Create an empty file or folder in the directory, then start its rename.
    case createItemRequested(directory: String, isDirectory: Bool)
    case itemCreated(worktreeID: Worktree.ID, directory: String, Result<String, FileMutationError>)
    /// The view began the inline rename, so the one-shot request can clear.
    case pendingRenameConsumed
    case fileMutationCompleted(worktreeID: Worktree.ID, refresh: [String], Result<Void, FileMutationError>)
    case alert(PresentationAction<Alert>)
    case delegate(Delegate)

    @CasePathable
    enum Delegate: Equatable {
      /// Open a terminal tab that runs `input`, which prints the diff.
      case openDiff(Worktree, title: String, input: String)
      /// The worktree's folder may be back.
      case reloadWorktrees
    }

    enum Alert: Equatable {
      case confirmDiscard(worktreeID: Worktree.ID, path: String, tracked: Bool)
      case confirmTrash(worktreeID: Worktree.ID, path: String)
      /// Resolve a name collision with the chosen conflict policy.
      case resolveTransfer(FileTransferPlan, policy: FileConflictPolicy)
    }
  }

  private enum CancelID {
    static let sweep = "fileExplorer.sweep"

    static func listings(_ worktreeID: Worktree.ID) -> String {
      "fileExplorer.listings.\(worktreeID.rawValue)"
    }

    static let allFiles = "fileExplorer.allFiles"
    static let search = "fileExplorer.search"
  }

  /// One expanded directory's mtime reference for the staleness sweep.
  private nonisolated struct SweepBaseline: Sendable {
    let directory: String
    let url: URL
    let date: Date?
  }

  // Resolved by type rather than key path: the module defaults to MainActor
  // isolation, which makes `\.fileExplorerClient` a non-Sendable key path.
  @Dependency(FileExplorerClient.self) var fileExplorerClient
  // Resolved by type for the same MainActor-isolation reason as the file client.
  @Dependency(GitClientDependency.self) var gitClient
  @Dependency(\.continuousClock) var clock
  @Dependency(\.date.now) var now

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .contextChanged(let context, let isVisible):
        return handleContextChanged(&state, context: context, isVisible: isVisible)

      case .directoryToggled(let path):
        return handleDirectoryToggled(&state, path: path)

      case .showMoreTapped(let directory):
        guard
          let id = state.activeWorktreeID,
          var tree = state.trees[id],
          var node = tree.directories[directory],
          !node.isLoading
        else { return .none }
        node.requestedLimit += Self.listingLimitStep
        node.status = .loading(previous: node.listing)
        tree.directories[directory] = node
        state.trees[id] = tree
        return listEffect(worktreeID: id, root: tree.root, directory: directory, limit: node.requestedLimit)

      case .refreshRequested:
        // Reload re-reads unconditionally; the sweep's mtime gate is for
        // background freshness, not for an explicit retry.
        guard
          let id = state.activeWorktreeID,
          let tree = state.trees[id]
        else { return .none }
        state.checkAgain(id)
        let eligible = tree.directories.keys.filter {
          $0 == TreeState.rootPath || tree.expanded.contains($0)
        }
        return .merge(relist(&state, worktreeID: id, directories: eligible), checkEffect(state))

      case .folderCheckRequested:
        let reload = Effect<Action>.send(.delegate(.reloadWorktrees))
        return state.context?.root == nil ? reload : .merge(reload, .send(.refreshRequested))

      case .applicationBecameActive:
        return .merge(sweepEffect(state), checkEffect(state))

      case .rowSelected(let path):
        guard let id = state.activeWorktreeID else { return .none }
        state.trees[id]?.selectedPath = path
        return .none

      case .listPicked(let list):
        state.list = list
        return searchEffect(&state)

      case .queryChanged(let query):
        state.query = query
        return searchEffect(&state)

      case .allFilesLoaded(let root, let files):
        guard state.activeTree?.root == root, !state.query.isEmpty else { return .none }
        state.allFiles = files
        return searchEffect(&state)

      case .searchCompleted(let root, let query, let search):
        guard state.activeTree?.root == root, state.query == query else { return .none }
        state.search = search
        if let id = state.activeWorktreeID, state.selectedPath.map(search.paths.contains) != true {
          state.trees[id]?.selectedPath = search.paths.first
        }
        return .none

      case .ignoredToggled:
        state.showsIgnored.toggle()
        return .none

      case .listFocusRequested:
        state.listWantsFocus = true
        return .none

      case .listFocusChanged(let hasFocus):
        state.listWantsFocus = false
        state.listHasFocus = hasFocus
        return .none

      case .showChangesRequested(let path):
        return handleShowChangesRequested(&state, path: path)

      case .delegate:
        return .none

      case .listingLoaded(let worktreeID, let root, let directory, let limit, let result):
        // Keyed by the worktree the effect was issued for, so a listing that
        // lands after a switch updates that cache and never the visible tree.
        // The root and limit echoes drop responses that no longer match the
        // node: a re-rooted tree, or an out-of-order show-more chunk.
        guard var tree = state.trees[worktreeID], tree.root == root else { return .none }
        guard var node = tree.directories[directory], node.requestedLimit == limit else { return .none }
        switch result {
        case .success(let listing):
          node.status = .loaded(listing)
          // A selection whose entry vanished from its parent listing would
          // otherwise haunt the tree and re-select on reappearance.
          func isMissing(_ path: String) -> Bool {
            Self.parentDirectory(of: path) == directory
              && !listing.entries.contains { Self.childPath(of: directory, name: $0.name) == path }
          }
          // A deleted file is still a row, as a change.
          if let selected = tree.selectedPath, isMissing(selected), tree.gitStatus.statuses[selected] == nil {
            tree.selectedPath = nil
          }
          // A create whose new row fell beyond a truncated listing must not keep
          // its pending rename, or it would fire unprompted after a later reload.
          if let pending = tree.pendingRename, isMissing(pending) {
            tree.pendingRename = nil
          }
        case .failure(let error):
          node.status = .failed(error)
          // Auto-collapse so the warning row's "expand again to retry"
          // affordance is one gesture, not collapse-then-expand.
          tree.expanded.remove(directory)
        }
        tree.directories[directory] = node
        state.trees[worktreeID] = tree
        return .none

      case .sweepTicked:
        return sweepEffect(state)

      case .sweepCompleted(let worktreeID, let changedDirectories):
        // The visibility check drops a stat pass that was in flight when the
        // pane hid; the timer is cancelled but its last tick may still land.
        guard state.isVisible, worktreeID == state.activeWorktreeID else { return .none }
        return relist(&state, worktreeID: worktreeID, directories: changedDirectories)

      case .checkRanLate(let worktreeID):
        if case .done? = state.checks[worktreeID] { state.checkAgain(worktreeID) }
        return .none

      case .gitStatusLoaded(let worktreeID, let root, let snapshot):
        // Root echo drops a probe that lands after the tree was re-rooted or
        // switched, like `listingLoaded`. Diff-and-skip so an unchanged tick
        // (the steady state) mutates nothing and invalidates no rows.
        guard var tree = state.trees[worktreeID], tree.root == root else { return .none }
        guard let snapshot else {
          let failed = ChangeCheck.failed(lastGood: state.checks[worktreeID]?.answeredAt)
          if state.checks[worktreeID] != failed { state.checks[worktreeID] = failed }
          return .none
        }
        state.checks[worktreeID] = .done(now)
        guard tree.gitStatus != snapshot else { return .none }
        tree.gitStatus = snapshot
        state.trees[worktreeID] = tree
        guard worktreeID == state.activeWorktreeID, !state.query.isEmpty else { return .none }
        // Every file action shows up here as well.
        return searchEffect(&state, rereadsFiles: true)

      case .stageRequested(let path, let stages):
        return handleStageRequested(&state, path: path, stages: stages)

      case .discardRequested(let path):
        return handleDiscardRequested(&state, path: path)

      case .trashRequested(let path):
        return handleTrashRequested(&state, path: path)

      case .filesTransferRequested(let sources, let destinationDirectory, let operation):
        return handleTransferRequested(
          &state, sources: sources, destinationDirectory: destinationDirectory, operation: operation
        )

      case .transferConflictChecked(let plan):
        return handleTransferConflictChecked(&state, plan: plan)

      case .renameRequested(let path, let newName):
        return handleRenameRequested(&state, path: path, newName: newName)

      case .createItemRequested(let directory, let isDirectory):
        return handleCreateItemRequested(&state, directory: directory, isDirectory: isDirectory)

      case .itemCreated(let worktreeID, let directory, let result):
        return handleItemCreated(&state, worktreeID: worktreeID, directory: directory, result: result)

      case .pendingRenameConsumed:
        if let id = state.activeWorktreeID { state.trees[id]?.pendingRename = nil }
        return .none

      case .fileMutationCompleted(let worktreeID, let refresh, let result):
        return handleFileMutationCompleted(&state, worktreeID: worktreeID, refresh: refresh, result: result)

      case .alert(.presented(.confirmDiscard(let worktreeID, let path, let tracked))):
        return handleDiscardConfirmed(&state, worktreeID: worktreeID, path: path, tracked: tracked)

      case .alert(.presented(.confirmTrash(let worktreeID, let path))):
        return handleTrashConfirmed(&state, worktreeID: worktreeID, path: path)

      case .alert(.presented(.resolveTransfer(let plan, let policy))):
        state.alert = nil
        return performTransfer(&state, plan: plan, policy: policy)

      case .alert:
        return .none

      case .gitOperationCompleted(let worktreeID, let result):
        return handleGitOperationCompleted(&state, worktreeID: worktreeID, result: result)
      }
    }
    .ifLet(\.$alert, action: \.alert)
  }

  private func handleContextChanged(
    _ state: inout State,
    context: Context?,
    isVisible: Bool
  ) -> Effect<Action> {
    let previousWorktreeID = state.activeWorktreeID
    let wasVisible = state.isVisible
    let wasRunningSweep = state.isVisible && state.context?.root != nil
    state.context = context
    state.isVisible = isVisible

    guard isVisible, let context, let root = context.root else {
      guard wasRunningSweep else { return .none }
      return .merge([CancelID.sweep, CancelID.search, CancelID.allFiles].map { .cancel(id: $0) })
    }

    let worktreeID = context.worktree.id
    var effects: [Effect<Action>] = []
    if !wasVisible { state.list = .changed }
    state.listWantsFocus = !wasVisible
    let isNewTree = state.trees[worktreeID]?.root != root
    if !wasVisible || isNewTree || worktreeID != previousWorktreeID {
      state.query = ""
      state.checkAgain(worktreeID)
      effects.append(searchEffect(&state))
    }
    if isNewTree {
      // New tree, or the worktree moved on disk: start from a fresh root.
      var tree = TreeState(root: root)
      tree.directories[TreeState.rootPath] = .initialLoading
      state.trees[worktreeID] = tree
      state.checks[worktreeID] = nil
      effects.append(
        listEffect(worktreeID: worktreeID, root: root, directory: TreeState.rootPath, limit: Self.initialListingLimit)
      )
    } else if worktreeID != previousWorktreeID {
      // Cached tree re-activated: freshen it instead of trusting stale listings.
      effects.append(sweepEffect(state))
    }
    if !wasRunningSweep || worktreeID != previousWorktreeID, state.rootFailure != nil {
      // The sweep passes over what could not be read.
      effects.append(relist(&state, worktreeID: worktreeID, directories: [TreeState.rootPath]))
    }
    effects.append(touchRecentWorktree(&state, worktreeID: worktreeID))
    effects.append(checkEffect(state))
    return .merge(effects)
  }

  private func handleDirectoryToggled(_ state: inout State, path: String) -> Effect<Action> {
    guard
      let id = state.activeWorktreeID,
      var tree = state.trees[id]
    else { return .none }
    if tree.expanded.contains(path) {
      tree.expanded.remove(path)
      state.trees[id] = tree
      return .none
    }
    tree.expanded.insert(path)
    var effect: Effect<Action> = .none
    switch tree.directories[path]?.status {
    case .loaded, .loading:
      break
    case .failed, .none:
      // First expansion, or an explicit retry of a failed read.
      tree.directories[path] = .initialLoading
      effect = listEffect(worktreeID: id, root: tree.root, directory: path, limit: Self.initialListingLimit)
    }
    state.trees[id] = tree
    return effect
  }

  /// Flips each not-already-loading directory to `.loading(previous:)` and
  /// issues its re-list effect.
  private func relist(
    _ state: inout State,
    worktreeID: Worktree.ID,
    directories: some Sequence<String>
  ) -> Effect<Action> {
    guard var tree = state.trees[worktreeID] else { return .none }
    var effects: [Effect<Action>] = []
    for directory in directories {
      guard var node = tree.directories[directory], !node.isLoading else { continue }
      node.status = .loading(previous: node.listing)
      tree.directories[directory] = node
      effects.append(
        listEffect(worktreeID: worktreeID, root: tree.root, directory: directory, limit: node.requestedLimit)
      )
    }
    guard !effects.isEmpty else { return .none }
    state.trees[worktreeID] = tree
    return .merge(effects)
  }

  private func touchRecentWorktree(_ state: inout State, worktreeID: Worktree.ID) -> Effect<Action> {
    state.recentWorktreeIDs.removeAll { $0 == worktreeID }
    state.recentWorktreeIDs.append(worktreeID)
    var cancellations: [Effect<Action>] = []
    while state.recentWorktreeIDs.count > Self.cachedTreeLimit {
      let evicted = state.recentWorktreeIDs.removeFirst()
      state.trees[evicted] = nil
      state.checks[evicted] = nil
      // In-flight listings die with the tree; a late response would otherwise
      // repopulate a recreated tree with stale entries through matching echoes.
      cancellations.append(.cancel(id: CancelID.listings(evicted)))
    }
    return .merge(cancellations)
  }

  private func listEffect(
    worktreeID: Worktree.ID,
    root: URL,
    directory: String,
    limit: Int
  ) -> Effect<Action> {
    let url = Self.url(for: directory, root: root)
    return .run { send in
      let result: Result<FileExplorerListing, FileExplorerListingError>
      do {
        result = .success(try await fileExplorerClient.list(url, limit))
      } catch {
        // The client's typed throws makes any other error unrepresentable.
        result = .failure(error as? FileExplorerListingError ?? .unreadable)
      }
      await send(
        .listingLoaded(worktreeID: worktreeID, root: root, directory: directory, limit: limit, result: result)
      )
    }
    .cancellable(id: CancelID.listings(worktreeID))
  }

  /// Stats the root and expanded directories, then re-lists the changed or
  /// unstattable ones.
  private func sweepEffect(_ state: State) -> Effect<Action> {
    guard
      state.isVisible,
      let context = state.context,
      let root = context.root,
      let tree = state.trees[context.worktree.id]
    else { return .none }
    let worktreeID = context.worktree.id
    var baselines: [SweepBaseline] = []
    for (path, node) in tree.directories {
      guard let listing = node.listing, !node.isLoading else { continue }
      guard path == TreeState.rootPath || tree.expanded.contains(path) else { continue }
      baselines.append(
        SweepBaseline(directory: path, url: Self.url(for: path, root: root), date: listing.modificationDate)
      )
    }
    guard !baselines.isEmpty else { return .none }
    let capturedBaselines = baselines
    return .run { send in
      let dates = await fileExplorerClient.modificationDates(capturedBaselines.map(\.url))
      // Inequality, not newer-than: restores and checkouts move mtimes
      // backward. Nil-safe on both sides: a deleted directory (date, then
      // nil) re-lists so it fails visibly, a late-appearing date re-lists
      // once and converges, and nil on both sides never re-lists, so a
      // filesystem that can't stat mtimes doesn't loop every tick.
      let changed = capturedBaselines.filter { dates[$0.url] != $0.date }
      guard !changed.isEmpty else { return }
      await send(.sweepCompleted(worktreeID: worktreeID, changedDirectories: changed.map(\.directory)))
    }
  }

  /// Finds `query` again, in the list on show; without a query it clears the search.
  /// `rereadsFiles` once the files changed; what is known stays until the new answer.
  private func searchEffect(_ state: inout State, rereadsFiles: Bool = false) -> Effect<Action> {
    guard !state.query.isEmpty, let tree = state.activeTree else {
      state.search = nil
      state.allFiles = nil
      return .merge(.cancel(id: CancelID.search), .cancel(id: CancelID.allFiles))
    }
    let query = state.query
    let changed = tree.gitStatus.changedPaths
    let files = state.list == .all ? state.allFiles ?? [] : []
    let root = tree.root
    let search = Effect<Action>.run { send in
      guard let search = await FileSearch.run(query, changed: changed, files: files) else { return }
      await send(.searchCompleted(root: root, query: query, search))
    }
    .cancellable(id: CancelID.search, cancelInFlight: true)
    if state.list == .changed, rereadsFiles {
      state.allFiles = nil
      return .merge(search, .cancel(id: CancelID.allFiles))
    }
    guard state.list == .all, rereadsFiles || state.allFiles == nil else { return search }
    state.allFiles = files
    return .merge(
      search,
      .run { send in
        await send(.allFilesLoaded(root: root, fileExplorerClient.allFiles(root)))
      }
      .cancellable(id: CancelID.allFiles, cancelInFlight: true)
    )
  }

  private func handleShowChangesRequested(_ state: inout State, path: String) -> Effect<Action> {
    guard
      let worktree = state.context?.worktree,
      let tree = state.activeTree,
      let status = tree.gitStatus.statuses[path], status.hasVisibleChange
    else { return .none }
    let input = DiffCommand.input(
      path: path, isUntracked: status.isOnlyUntracked, root: tree.root.path(percentEncoded: false))
    guard let input else {
      state.alert = Self.mutationFailureAlert(
        FileMutationError(message: "The path contains characters that are not safe to type into a terminal."))
      return .none
    }
    let name = (path as NSString).lastPathComponent
    return .send(.delegate(.openDiff(worktree, title: "Diff: \(name)", input: input)))
  }

  /// Does nothing when the file no longer has the change that was offered for it.
  private func handleStageRequested(_ state: inout State, path: String, stages: Bool) -> Effect<Action> {
    guard
      let id = state.activeWorktreeID,
      let status = state.trees[id]?.gitStatus.statuses[path],
      let root = state.trees[id]?.root,
      !status.isConflicted, stages ? status.hasUnstagedChange : status.hasStagedChange
    else { return .none }
    return .run { send in
      let result: Result<Void, GitOperationError>
      do {
        if stages {
          try await gitClient.stageFile(path, root)
        } else {
          try await gitClient.unstageFile(path, root)
        }
        result = .success(())
      } catch {
        result = .failure(Self.operationError(error, path: path))
      }
      await send(.gitOperationCompleted(worktreeID: id, result))
    }
  }

  private func handleDiscardRequested(_ state: inout State, path: String) -> Effect<Action> {
    guard
      let id = state.activeWorktreeID,
      let status = state.trees[id]?.gitStatus.statuses[path],
      let kind = status.discardKind
    else { return .none }
    state.alert = Self.discardAlert(worktreeID: id, path: path, tracked: kind == .restore)
    return .none
  }

  private func handleDiscardConfirmed(
    _ state: inout State,
    worktreeID: Worktree.ID,
    path: String,
    tracked: Bool
  ) -> Effect<Action> {
    // Nil it explicitly: `.ifLet` only clears on `.dismiss`, and this is a
    // presented-button action.
    state.alert = nil
    // Bind the discard to the worktree its confirmation was raised for: if the
    // user switched worktrees while the alert was up, abort rather than discard
    // the same path in a different worktree.
    guard worktreeID == state.activeWorktreeID, let root = state.trees[worktreeID]?.root else { return .none }
    return .run { send in
      let result: Result<Void, GitOperationError>
      do {
        try await gitClient.discardFile(path, root, tracked)
        result = .success(())
      } catch {
        result = .failure(Self.operationError(error, path: path))
      }
      await send(.gitOperationCompleted(worktreeID: worktreeID, result))
    }
  }

  private func handleTrashRequested(_ state: inout State, path: String) -> Effect<Action> {
    guard let id = state.activeWorktreeID else { return .none }
    state.alert = Self.trashAlert(worktreeID: id, path: path)
    return .none
  }

  private func handleTrashConfirmed(
    _ state: inout State,
    worktreeID: Worktree.ID,
    path: String
  ) -> Effect<Action> {
    state.alert = nil
    // Bind to the originating worktree so a mid-alert switch can't trash a path
    // in a different tree.
    guard worktreeID == state.activeWorktreeID, let root = state.trees[worktreeID]?.root else { return .none }
    let url = Self.url(for: path, root: root)
    let parent = Self.parentDirectory(of: path)
    return .run { send in
      let result: Result<Void, FileMutationError>
      do {
        try await fileExplorerClient.moveToTrash(url)
        result = .success(())
      } catch {
        result = .failure(Self.mutationError(error, action: "trash"))
      }
      await send(.fileMutationCompleted(worktreeID: worktreeID, refresh: [parent], result))
    }
  }

  private func handleGitOperationCompleted(
    _ state: inout State,
    worktreeID: Worktree.ID,
    result: Result<Void, GitOperationError>
  ) -> Effect<Action> {
    switch result {
    case .success:
      // Re-read the mutated worktree's state, chained on completion so it can't
      // race the 5s sweep. Skip when the user already moved on; that tree
      // refreshes on its next visit.
      guard worktreeID == state.activeWorktreeID else { return .none }
      return checkEffect(state)
    case .failure(let error):
      // Drop a stale failure from a worktree the user already left; it must not
      // alert over the now-active inspector.
      guard worktreeID == state.activeWorktreeID else { return .none }
      state.alert = Self.operationFailureAlert(error)
      return .none
    }
  }

  /// Checks the destination for name collisions off the main actor, then routes
  /// to a direct transfer or a conflict prompt.
  private func handleTransferRequested(
    _ state: inout State,
    sources: [URL],
    destinationDirectory: String,
    operation: FileTransferOperation
  ) -> Effect<Action> {
    guard
      let id = state.activeWorktreeID,
      let root = state.trees[id]?.root
    else { return .none }
    let destination = Self.url(for: destinationDirectory, root: root)
    // Drop any source that contains the destination: paste has no drag-time
    // ancestry check, so copying a folder into itself would recurse forever.
    let sources = sources.filter { !Self.directory(destination, isAtOrUnder: $0) }
    guard !sources.isEmpty else { return .none }
    let plan = FileTransferPlan(
      worktreeID: id, sources: sources, destinationDirectory: destinationDirectory, operation: operation
    )
    let names = sources.map(\.lastPathComponent)
    // Two sources sharing a name collide with each other even when the
    // destination is clear, so a duplicate within the batch also needs the
    // prompt. Compare case-insensitively to match the default macOS volume.
    var seen: Set<String> = []
    let duplicates = Set(names.filter { !seen.insert($0.lowercased()).inserted })
    return .run { [plan] send in
      var plan = plan
      plan.collisions = await fileExplorerClient.existingNames(destination, names).union(duplicates).sorted()
      await send(.transferConflictChecked(plan))
    }
  }

  private func handleTransferConflictChecked(
    _ state: inout State,
    plan: FileTransferPlan
  ) -> Effect<Action> {
    guard plan.worktreeID == state.activeWorktreeID else { return .none }
    guard plan.collisions.isEmpty else {
      state.alert = Self.transferConflictAlert(plan: plan)
      return .none
    }
    return performTransfer(&state, plan: plan, policy: .abort)
  }

  /// Runs the pending transfer for every source, then refreshes the touched
  /// directories. Bound to the plan's worktree so a mid-alert switch aborts.
  private func performTransfer(
    _ state: inout State,
    plan: FileTransferPlan,
    policy: FileConflictPolicy
  ) -> Effect<Action> {
    guard plan.worktreeID == state.activeWorktreeID, let root = state.trees[plan.worktreeID]?.root else { return .none }
    let destination = Self.url(for: plan.destinationDirectory, root: root)
    // A move empties each source's parent too; a copy only fills the destination.
    var refresh: Set<String> = [plan.destinationDirectory]
    if plan.operation == .move {
      for source in plan.sources {
        if let parent = Self.relativePath(of: source.deletingLastPathComponent(), under: root) {
          refresh.insert(parent)
        }
      }
    }
    let worktreeID = plan.worktreeID
    let sources = plan.sources
    let operation = plan.operation
    let refreshDirectories = Array(refresh)
    return .run { send in
      // Keep going after a failure: earlier sources may have already moved, so
      // aborting the batch would leave the tree stale on their old rows.
      var firstError: Error?
      for source in sources {
        let name = source.lastPathComponent
        // Something that took a name after the question was asked is not replaced.
        let isUnasked = policy == .overwrite && !plan.collisions.contains(name)
        do {
          try await fileExplorerClient.transfer(source, destination, name, operation, isUnasked ? .abort : policy)
        } catch {
          if firstError == nil { firstError = error }
        }
      }
      let result: Result<Void, FileMutationError> =
        firstError.map { .failure(Self.mutationError($0, action: operation == .move ? "move" : "paste")) }
        ?? .success(())
      await send(.fileMutationCompleted(worktreeID: worktreeID, refresh: refreshDirectories, result))
    }
  }

  private func handleRenameRequested(_ state: inout State, path: String, newName: String) -> Effect<Action> {
    let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard
      let id = state.activeWorktreeID,
      let root = state.trees[id]?.root,
      !trimmed.isEmpty,
      !trimmed.contains("/"),
      trimmed != (path as NSString).lastPathComponent
    else { return .none }
    let source = Self.url(for: path, root: root)
    let parent = Self.parentDirectory(of: path)
    return .run { send in
      let result: Result<Void, FileMutationError>
      do {
        try await fileExplorerClient.rename(source, trimmed)
        result = .success(())
      } catch {
        result = .failure(Self.mutationError(error, action: "rename"))
      }
      await send(.fileMutationCompleted(worktreeID: id, refresh: [parent], result))
    }
  }

  private func handleCreateItemRequested(
    _ state: inout State,
    directory: String,
    isDirectory: Bool
  ) -> Effect<Action> {
    guard let id = state.activeWorktreeID, let root = state.trees[id]?.root else { return .none }
    // Expand the target folder so the new row is visible for its rename.
    if directory != TreeState.rootPath { state.trees[id]?.expanded.insert(directory) }
    let parent = Self.url(for: directory, root: root)
    let name = isDirectory ? "Untitled Folder" : "Untitled"
    return .run { send in
      let result: Result<String, FileMutationError>
      do {
        result = .success(try await fileExplorerClient.createItem(parent, name, isDirectory))
      } catch {
        result = .failure(Self.mutationError(error, action: "create"))
      }
      await send(.itemCreated(worktreeID: id, directory: directory, result))
    }
  }

  private func handleItemCreated(
    _ state: inout State,
    worktreeID: Worktree.ID,
    directory: String,
    result: Result<String, FileMutationError>
  ) -> Effect<Action> {
    guard worktreeID == state.activeWorktreeID, var tree = state.trees[worktreeID] else { return .none }
    switch result {
    case .success(let name):
      let path = Self.childPath(of: directory, name: name)
      tree.selectedPath = path
      // Picked up by the view once the fresh listing brings the new row in.
      tree.pendingRename = path
      // Force a listing of the target directory even if it was never opened, so
      // the new row (and its rename) actually appears; `relist` skips a node
      // that doesn't exist yet.
      let limit = tree.directories[directory]?.requestedLimit ?? Self.initialListingLimit
      tree.directories[directory] = DirectoryNode(
        status: .loading(previous: tree.directories[directory]?.listing),
        requestedLimit: limit
      )
      state.trees[worktreeID] = tree
      return .merge(
        listEffect(worktreeID: worktreeID, root: tree.root, directory: directory, limit: limit),
        checkEffect(state)
      )
    case .failure(let error):
      state.alert = Self.mutationFailureAlert(error)
      return .none
    }
  }

  private func handleFileMutationCompleted(
    _ state: inout State,
    worktreeID: Worktree.ID,
    refresh: [String],
    result: Result<Void, FileMutationError>
  ) -> Effect<Action> {
    // Ignore a completion for a worktree the user already left: it must not
    // raise an alert or relist over the now-active one.
    guard worktreeID == state.activeWorktreeID else { return .none }
    // A failure alert still refreshes: a partial batch may have moved some files
    // before it threw, so the touched directories must re-list either way.
    if case .failure(let error) = result {
      state.alert = Self.mutationFailureAlert(error)
    }
    return .merge(relist(&state, worktreeID: worktreeID, directories: refresh), checkEffect(state))
  }

  private nonisolated static func mutationError(_ error: Error, action: String) -> FileMutationError {
    logger.error("File \(action) failed: \(error.localizedDescription)")
    return FileMutationError(message: error.localizedDescription)
  }

  private static func transferConflictAlert(plan: FileTransferPlan) -> AlertState<Action.Alert> {
    let collisions = plan.collisions
    return AlertState {
      TextState(
        collisions.count == 1 ? "\"\(collisions[0])\" already exists" : "\(collisions.count) items already exist"
      )
    } actions: {
      ButtonState(action: .resolveTransfer(plan, policy: .keepBoth)) { TextState("Keep Both") }
      ButtonState(role: .destructive, action: .resolveTransfer(plan, policy: .overwrite)) { TextState("Replace") }
      ButtonState(role: .cancel) { TextState("Cancel") }
    } message: {
      TextState("An item with the same name already exists in this location. Replace moves it to the Trash.")
    }
  }

  private static func mutationFailureAlert(_ error: FileMutationError) -> AlertState<Action.Alert> {
    AlertState {
      TextState("The operation couldn't be completed")
    } actions: {
      ButtonState(role: .cancel) { TextState("OK") }
    } message: {
      TextState(error.message)
    }
  }

  private nonisolated static func operationError(_ error: Error, path: String) -> GitOperationError {
    // Log the full reason (git stderr survives on `GitClientError`) since the
    // user-facing alert only conveys the category.
    let text = (error as? GitClientError)?.errorDescription ?? error.localizedDescription
    logger.error("Git file operation failed for \(path): \(text)")
    let lowered = text.lowercased()
    let locked = lowered.contains("index.lock") || lowered.contains("another git process")
    return GitOperationError(path: path, kind: locked ? .locked : .failed)
  }

  private static func discardAlert(worktreeID: Worktree.ID, path: String, tracked: Bool) -> AlertState<Action.Alert> {
    let name = (path as NSString).lastPathComponent
    return AlertState {
      TextState(tracked ? "Discard changes to \"\(name)\"?" : "Move \"\(name)\" to the Trash?")
    } actions: {
      // Destructive button first so Return confirms it, matching the app's other
      // alerts; Cancel stays on Escape.
      ButtonState(role: .destructive, action: .confirmDiscard(worktreeID: worktreeID, path: path, tracked: tracked)) {
        TextState(tracked ? "Discard" : "Move to Trash")
      }
      ButtonState(role: .cancel) { TextState("Cancel") }
    } message: {
      TextState(
        tracked
          ? "This will permanently discard your uncommitted changes. This action cannot be undone."
          : "This file has no committed version, so it will be moved to the Trash."
      )
    }
  }

  private static func trashAlert(worktreeID: Worktree.ID, path: String) -> AlertState<Action.Alert> {
    let name = (path as NSString).lastPathComponent
    return AlertState {
      TextState("Move \"\(name)\" to the Trash?")
    } actions: {
      ButtonState(role: .destructive, action: .confirmTrash(worktreeID: worktreeID, path: path)) {
        TextState("Move to Trash")
      }
      ButtonState(role: .cancel) { TextState("Cancel") }
    } message: {
      TextState("You can restore it from the Trash later.")
    }
  }

  private static func operationFailureAlert(_ error: GitOperationError) -> AlertState<Action.Alert> {
    let name = (error.path as NSString).lastPathComponent
    return AlertState {
      TextState("Couldn't update \"\(name)\"")
    } actions: {
      ButtonState(role: .cancel) { TextState("OK") }
    } message: {
      TextState(
        error.kind == .locked
          ? "Another git process is running. Try again in a moment."
          : "The operation couldn't be completed."
      )
    }
  }

  /// Checks the visible worktree now and after every pause. One check ends before
  /// the next begins, so a slow repository gets its answer; starting this again
  /// replaces a running check.
  private func checkEffect(_ state: State) -> Effect<Action> {
    guard state.isVisible, let worktree = state.context?.worktree, let root = state.context?.root else { return .none }
    return .run { send in
      while !Task.isCancelled {
        if !worktree.isFolder {
          let snapshot = await fileStatus(of: worktree.id, root: root, send: send)
          await send(.gitStatusLoaded(worktreeID: worktree.id, root: root, snapshot))
        }
        try await clock.sleep(for: Self.sweepInterval)
        await send(.sweepTicked)
      }
    }
    .cancellable(id: CancelID.sweep, cancelInFlight: true)
  }

  private func fileStatus(of worktreeID: Worktree.ID, root: URL, send: Send<Action>) async -> GitStatusSnapshot? {
    // Cancelled and over once git has answered.
    async let _ = reportLate(worktreeID, send: send)
    return await gitClient.fileStatus(root)
  }

  private func reportLate(_ worktreeID: Worktree.ID, send: Send<Action>) async {
    do {
      try await clock.sleep(for: Self.lateAfter)
      await send(.checkRanLate(worktreeID))
    } catch {}
  }

  nonisolated static func url(for directory: String, root: URL) -> URL {
    guard directory != TreeState.rootPath else { return root }
    return root.appending(path: directory, directoryHint: .isDirectory)
  }

  nonisolated static func parentDirectory(of path: String) -> String {
    guard let separatorIndex = path.lastIndex(of: "/") else { return TreeState.rootPath }
    return String(path[..<separatorIndex])
  }

  nonisolated static func childPath(of directory: String, name: String) -> String {
    directory == TreeState.rootPath ? name : directory + "/" + name
  }

  /// The root-relative path of `url`, or `nil` when it sits outside `root`.
  /// Used to refresh a moved file's origin only when it lives in the tree.
  nonisolated static func relativePath(of url: URL, under root: URL) -> String? {
    let rootPath = Self.slashFreePath(root)
    let target = Self.slashFreePath(url)
    if target == rootPath { return TreeState.rootPath }
    guard target.hasPrefix(rootPath + "/") else { return nil }
    return String(target.dropFirst(rootPath.count + 1))
  }

  /// Whether `directory` is `ancestor` itself or nested inside it, so a copy
  /// into its own subtree can be refused.
  nonisolated static func directory(_ directory: URL, isAtOrUnder ancestor: URL) -> Bool {
    let ancestorPath = Self.slashFreePath(ancestor)
    let target = Self.slashFreePath(directory)
    return target == ancestorPath || target.hasPrefix(ancestorPath + "/")
  }

  /// A standardized path with any trailing slash dropped, so a directory URL
  /// matches the tree's slash-free keys.
  nonisolated static func slashFreePath(_ url: URL) -> String {
    var path = url.standardizedFileURL.path(percentEncoded: false)
    if path.count > 1, path.hasSuffix("/") { path.removeLast() }
    return path
  }
}
