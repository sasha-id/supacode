import ComposableArchitecture
import Foundation
import SupacodeSettingsShared
import SwiftUI

private nonisolated let delayedPullRequestRefreshDelay: Duration = .seconds(2)

extension RepositoriesFeature {
  /// Pin / unpin / notification / worktree-info-event handlers, split from `body` to keep
  /// its `Reduce` closure under the type-checker's complexity limit.
  var worktreeNotificationReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .pinWorktree(let worktreeID):
        setPinned([worktreeID], true, state: &state)
        return .none

      case .unpinWorktree(let worktreeID):
        setPinned([worktreeID], false, state: &state)
        return .none

      case .setWorktreesPinned(let worktreeIDs, let isPinned):
        setPinned(worktreeIDs, isPinned, state: &state)
        return .none

      case .presentAlert(let title, let message):
        state.alert = messageAlert(title: title, message: message)
        return .none

      case .toggleInspectorPane(let target):
        if state.inspectorPresented, state.inspectorPane == target {
          state.inspectorPresented = false
        } else {
          state.inspectorPane = target
          state.inspectorPresented = true
        }
        return .none

      case .setInspectorPresented(let presented):
        state.inspectorPresented = presented
        return .none

      // Only scheduled after an explicit PR action, to catch the settled state
      // once GitHub reflects the mutation, so it refreshes as a manual trigger.
      case .delayedPullRequestRefresh(let worktreeID):
        guard let worktree = state.worktree(for: worktreeID),
          let repositoryID = state.repositoryID(containing: worktreeID),
          let repository = state.repositories[id: repositoryID]
        else {
          return .none
        }
        let repositoryRootURL = worktree.repositoryRootURL
        let worktreeIDs = repository.worktrees.map(\.id)
        let clock = clock
        return .run { send in
          try await clock.sleep(for: delayedPullRequestRefreshDelay)
          await send(
            .worktreeInfoEvent(
              .repositoryPullRequestRefresh(
                repositoryRootURL: repositoryRootURL,
                worktreeIDs: worktreeIDs,
                trigger: .manual
              )
            )
          )
        }
        .cancellable(id: CancelID.delayedPRRefresh(worktreeID), cancelInFlight: true)

      case .worktreeInfoEvent(let event):
        switch event {
        case .branchChanged(let worktreeID):
          guard let worktree = state.worktree(for: worktreeID) else {
            return .none
          }
          let worktreeURL = worktree.workingDirectory
          let gitClient = gitClient(for: worktree)
          return .run { send in
            if let name = await gitClient.branchName(worktreeURL) {
              await send(.worktreeBranchNameLoaded(worktreeID: worktreeID, name: name))
            }
          }
        case .filesChanged(let worktreeID):
          guard let worktree = state.worktree(for: worktreeID) else {
            return .none
          }
          let worktreeURL = worktree.workingDirectory
          let gitClient = gitClient(for: worktree)
          return .run { send in
            if let changes = await gitClient.lineChanges(worktreeURL) {
              await send(
                .worktreeLineChangesLoaded(
                  worktreeID: worktreeID,
                  added: changes.added,
                  removed: changes.removed
                )
              )
            }
          }
          // Coalesce overlapping diffs for the same worktree: a burst of
          // reconcile / FS events can't stack `git diff` processes.
          .cancellable(id: CancelID.worktreeLineChanges(worktreeID), cancelInFlight: true)
        case .repositoryPullRequestRefresh(let repositoryRootURL, let worktreeIDs, let trigger):
          // An automatic refresh is suppressed while the user has background
          // repository refresh off; a manual refresh always runs.
          if trigger == .automatic {
            @Shared(.settingsFile) var settingsFile
            guard settingsFile.global.automaticRepositoryRefreshEnabled else {
              return .none
            }
          }
          let worktrees = worktreeIDs.compactMap { state.worktree(for: $0) }
          guard let firstWorktree = worktrees.first,
            let repositoryID = state.repositoryID(containing: firstWorktree.id)
          else {
            return .none
          }
          // PR refresh runs `gh` against the local repo; a remote-only repo has
          // no local checkout to serve it. Skip (gh-over-ssh is out of scope).
          guard state.repositories[id: repositoryID]?.host == nil else {
            return .none
          }
          var seen = Set<String>()
          let branches =
            worktrees
            .map(\.name)
            .filter { !$0.isEmpty && seen.insert($0).inserted }
          guard !branches.isEmpty else {
            return .none
          }
          // A per-repo forge override of "none" disables forge integration for
          // this repository; clear any lingering rows instead of refreshing.
          let repositoryForgeSettings = RepositorySettingsKey(
            rootURL: repositoryRootURL,
            host: state.repositories[id: repositoryID]?.host
          ).currentSettings()
          if repositoryForgeSettings.forgeID == ForgeResolver.noneSettingsID {
            state.resolvedForgeByRepositoryID.removeValue(forKey: repositoryID)
            var clearedPullRequests: [Worktree.ID: ForgePullRequest?] = [:]
            for worktree in worktrees {
              clearedPullRequests[worktree.id] = ForgePullRequest?.none
            }
            return .send(
              .repositoryPullRequestsLoaded(
                repositoryID: repositoryID,
                pullRequestsByWorktreeID: clearedPullRequests
              )
            )
          }
          switch state.githubIntegrationAvailability {
          case .available:
            if state.inFlightPullRequestRefreshRepositoryIDs.contains(repositoryID) {
              state.queuedPullRequestRefreshByRepositoryID.queuePullRequestRefresh(
                repositoryID: repositoryID,
                repositoryRootURL: repositoryRootURL,
                worktreeIDs: worktreeIDs,
                trigger: trigger,
              )
              return .none
            }
            state.inFlightPullRequestRefreshRepositoryIDs.insert(repositoryID)
            // Snapshot the row's `branchName` before the network kicks off so
            // late results for a renamed branch drop in the row reducer.
            var branchSnapshot: [Worktree.ID: String] = [:]
            for worktree in worktrees {
              guard let row = state.sidebarItems[id: worktree.id] else { continue }
              branchSnapshot[worktree.id] = row.branchName
            }
            state.inFlightPullRequestBranchSnapshotsByRepositoryID[repositoryID] = branchSnapshot
            return refreshRepositoryPullRequests(
              repositoryID: repositoryID,
              repositoryRootURL: repositoryRootURL,
              repositoryHost: state.repositories[id: repositoryID]?.host,
              worktrees: worktrees,
              branches: branches
            )
          case .unknown:
            state.pendingPullRequestRefreshByRepositoryID.queuePullRequestRefresh(
              repositoryID: repositoryID,
              repositoryRootURL: repositoryRootURL,
              worktreeIDs: worktreeIDs,
              trigger: trigger,
            )
            return .send(.refreshGithubIntegrationAvailability)
          case .checking:
            state.pendingPullRequestRefreshByRepositoryID.queuePullRequestRefresh(
              repositoryID: repositoryID,
              repositoryRootURL: repositoryRootURL,
              worktreeIDs: worktreeIDs,
              trigger: trigger,
            )
            return .none
          case .unavailable:
            state.pendingPullRequestRefreshByRepositoryID.queuePullRequestRefresh(
              repositoryID: repositoryID,
              repositoryRootURL: repositoryRootURL,
              worktreeIDs: worktreeIDs,
              trigger: trigger,
            )
            return .none
          case .disabled:
            return .none
          }
        }
      default:
        return .none
      }
    }
  }

  /// One change and one sync for all of them.
  private func setPinned(_ rawWorktreeIDs: [Worktree.ID], _ isPinned: Bool, state: inout State) {
    var targets: [(worktreeID: Worktree.ID, repositoryID: Repository.ID)] = []
    var hasChangedPending = false
    for rawWorktreeID in rawWorktreeIDs {
      let worktreeID = state.resolvedWorktreeID(for: rawWorktreeID)
      // A still-creating row carries pin intent on its transient PendingWorktree;
      // the pin lands on the real id when the creation materializes.
      if let index = state.pendingWorktrees.firstIndex(where: { $0.id == worktreeID }) {
        // A repo mid-removal is about to drop the row; don't fake a successful pin.
        guard state.removingRepositoryIDs[state.pendingWorktrees[index].repositoryID] == nil else {
          repositoriesLogger.warning("Ignoring pin change for \(worktreeID) in a removing repository.")
          continue
        }
        guard state.pendingWorktrees[index].pinned != isPinned else { continue }
        state.pendingWorktrees[index].pinned = isPinned
        hasChangedPending = true
        continue
      }
      guard let repositoryID = state.repositoryID(containing: worktreeID),
        state.repositories[id: repositoryID] != nil
      else {
        // Reachable when a menu snapshot outlives its row (e.g. a pending id
        // whose creation just materialized under a new id).
        repositoriesLogger.warning("Ignoring pin change for unresolvable worktree \(worktreeID).")
        continue
      }
      // Both would drop `archivedAt`, so a deeplink could silently resurrect
      // an archived row; the user must unarchive first.
      if state.isWorktreeArchived(worktreeID) { continue }
      targets.append((worktreeID, repositoryID))
    }
    guard hasChangedPending || !targets.isEmpty else { return }
    if !targets.isEmpty {
      state.$sidebar.withLock { sidebar in
        // From the last to the first: each goes to the top.
        for target in targets.reversed() {
          if isPinned {
            sidebar.pin(worktree: target.worktreeID, in: target.repositoryID)
          } else {
            sidebar.unpin(worktree: target.worktreeID, in: target.repositoryID)
          }
        }
      }
    }
    Self.syncSidebar(&state)
  }
}
