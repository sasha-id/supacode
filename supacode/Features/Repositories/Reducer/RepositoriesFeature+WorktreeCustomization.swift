import ComposableArchitecture
import Foundation
import OrderedCollections
import SupacodeSettingsShared

extension RepositoriesFeature {
  /// Titles, colours and the failures a row keeps until they are dismissed.
  var customizationReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .beginRename(let target):
        guard let renaming = state.renaming(of: target) else { return .none }
        state.showForRenaming(renaming)
        state.renaming = renaming
        return .none

      case .commitRename(let text, let target):
        if state.renaming?.target == target { state.renaming = nil }
        guard let title = state.title(typed: text, for: target) else { return .none }
        switch target {
        case .repository(let repositoryID):
          state.$sidebar.withLock { $0.sections[repositoryID, default: .init()].title = title.value }
        case .worktree(let worktreeID, let repositoryID):
          let color = Self.storedCustomization(for: worktreeID, in: repositoryID, sidebar: state.sidebar).color
          state.$sidebar.withLock {
            $0.setCustomization(title: title.value, color: color, worktree: worktreeID, in: repositoryID)
          }
        }
        Self.syncSidebar(&state)
        return .none

      case .cancelRename:
        state.renaming = nil
        return .none

      case .setColor(let color, let worktrees, let repositoryID):
        if let repositoryID, state.repositories[id: repositoryID] != nil {
          state.$sidebar.withLock { $0.sections[repositoryID, default: .init()].color = color }
        }
        let stored = worktrees.filter { state.sidebarItems[id: $0.worktreeID] != nil }.map {
          ($0, Self.storedCustomization(for: $0.worktreeID, in: $0.repositoryID, sidebar: state.sidebar).title)
        }
        state.$sidebar.withLock { sidebar in
          for (target, title) in stored {
            sidebar.setCustomization(
              title: title, color: color, worktree: target.worktreeID, in: target.repositoryID)
          }
        }
        Self.syncSidebar(&state)
        return .none

      case .setWorktreeAppearance(let worktreeID, let repositoryID, let title, let color):
        state.$sidebar.withLock { sidebar in
          sidebar.setCustomization(title: title, color: color, worktree: worktreeID, in: repositoryID)
        }
        Self.syncSidebar(&state)
        return .none

      case .collapseOtherRepositories(let repositoryID):
        let others = state.repositories.ids.filter { $0 != repositoryID }
        state.$sidebar.withLock { sidebar in
          for id in others { sidebar.sections[id, default: .init()].collapsed = true }
        }
        return .none

      case .archiveScriptCompleted(let worktreeID, let exitCode?, let tabID) where exitCode != 0:
        guard state.sidebarItems[id: worktreeID]?.lifecycle == .archiving else { return .none }
        state.sidebarItems[id: worktreeID]?.failure = RowFailure(
          title: "Archive script failed", tabID: tabID, since: now, retry: .archive)
        return .none

      case .deleteScriptCompleted(let worktreeID, let exitCode?, let tabID) where exitCode != 0:
        guard state.sidebarItems[id: worktreeID]?.lifecycle == .deletingScript else { return .none }
        state.sidebarItems[id: worktreeID]?.failure = RowFailure(
          title: "Delete script failed", tabID: tabID, since: now, retry: .delete)
        return .none

      case .delegate(.selectedWorktreeChanged(let worktree?)):
        // One that can be tried again stays until it was, or is closed.
        guard let row = state.sidebarItems[id: worktree.id], let failure = row.failure, failure.retry == nil,
          !row.isFailedCreation
        else { return .none }
        return .send(.sidebarItems(.element(id: row.id, action: .failureChanged(nil))))

      case .agentStatus(.markWorktreesRead(let worktreeIDs)):
        for id in worktreeIDs where state.sidebarItems[id: id]?.isFailedCreation == false {
          state.sidebarItems[id: id]?.failure = nil
        }
        return .none

      default:
        return .none
      }
    }
  }
}

extension RepositoriesFeature.State {
  /// Nil for what has no title of its own: a main worktree is called after its branch.
  fileprivate func renaming(of target: SidebarRenameTarget) -> SidebarRenaming? {
    switch target {
    case .repository(let id):
      guard let repository = repositories[id: id], repository.isGitRepository, removingRepositoryIDs[id] == nil
      else { return nil }
      let rows = listedSidebarItems().filter { $0.repositoryID == id }
      return SidebarRenaming(
        target: target,
        rowID: rows.count == 1 ? rows.first?.id : nil,
        name: Repository.sidebarDisplayName(custom: sidebar.sections[id]?.title, fallback: repository.name),
        placeholder: repository.name,
        activity: rows.count == 1 ? rows.first?.activity : nil
      )
    case .worktree(let id, let repositoryID):
      guard let row = sidebarItems[id: id], row.lifecycle == .idle, row.isFolder || !row.isMainWorktree,
        !sidebar.isArchived(id, in: repositoryID), let repository = repositories[id: repositoryID]
      else { return nil }
      return SidebarRenaming(
        target: target, rowID: id, name: row.customTitle ?? "",
        placeholder: row.isFolder ? repository.name : row.branchName, activity: row.activity)
    }
  }

  /// The palette can ask while the row is in a closed group or filtered out.
  fileprivate mutating func showForRenaming(_ renaming: SidebarRenaming) {
    sidebarPane = .worktrees
    guard let rowID = renaming.rowID else {
      statusFilter = .all
      return
    }
    if isHiddenByFilter(rowID) {
      statusFilter = .all
      // Where the row stands without the filter decides what to open below.
      recomputeSidebarStructureIfChanged()
    }
    @Shared(.sidebarPinnedClosed) var isPinnedClosed
    if isPinnedClosed, sidebarStructure.isPinned(rowID) { $isPinnedClosed.withLock { $0 = false } }
    if !sidebarStructure.hoistedRowIDs.contains(rowID), let row = sidebarItems[id: rowID] {
      expandGroups(around: rowID, in: row.repositoryID)
    }
  }

  /// The title these words make; nil when there is nothing left to name.
  func title(typed text: String, for target: SidebarRenameTarget) -> (repositoryID: Repository.ID, value: String?)? {
    let words = text.split(whereSeparator: \.isNewline).joined(separator: " ")
      .trimmingCharacters(in: .whitespaces)
    let repositoryID: Repository.ID
    let name: String?
    switch target {
    case .repository(let id):
      repositoryID = id
      name = repositories[id: id]?.name
    case .worktree(let id, let owner):
      repositoryID = owner
      name = sidebarItems[id: id].flatMap { $0.isFolder ? repositories[id: owner]?.name : $0.branchName }
    }
    guard let name else { return nil }
    return (repositoryID, words.isEmpty || words == name ? nil : words)
  }
}
