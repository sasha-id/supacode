import ComposableArchitecture
import Foundation
import OrderedCollections
import SupacodeSettingsShared
import SwiftUI

extension RepositoriesFeature {
  /// Removal / delete / unpin + repo-removal handlers, peeled out of `body` so each `Reduce`
  /// closure stays under the Swift type-checker's complexity limit (mirrors
  /// `remoteConnectionFormReducer`). Runs after the main `Reduce`, before the post-reduce hook.
  var worktreeArchiveReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .requestArchiveWorktree(let worktreeID, let repositoryID):
        if state.removingRepositoryIDs[repositoryID] != nil {
          return .none
        }
        guard let repository = state.repositories[id: repositoryID],
          let worktree = repository.worktrees[id: worktreeID]
        else {
          return .none
        }
        // Folder repos have a synthesized main-worktree; archive
        // targets it via `isMainWorktree` geometry. Surface the
        // `folderIncompatibleAlert` feedback the deeplink layer
        // already shows so hotkeys don't silently no-op.
        if !repository.isGitRepository {
          state.alert = folderIncompatibleAlert(action: .archive)
          return .none
        }
        if state.isMainWorktree(worktree) {
          return .none
        }
        let lifecycle = state.sidebarItems[id: worktree.id]?.lifecycle
        if lifecycle == .deleting || lifecycle == .deletingScript {
          return .none
        }
        if lifecycle == .archiving {
          return .none
        }
        if state.isWorktreeArchived(worktree.id) {
          return .none
        }
        if state.isWorktreeMerged(worktree) {
          return .send(.archiveWorktreeConfirmed(worktree.id, repository.id))
        }
        @Shared(.settingsFile) var settingsFile
        let archivedDisplay =
          AppShortcuts.archivedWorktrees
          .effective(from: settingsFile.global.shortcutOverrides)?.display ?? "none"
        let alertWorktreeName =
          SidebarDisplayName.resolved(
            custom: state.sidebarItems[id: worktree.id]?.customTitle,
            fallback: worktree.name
          ) ?? worktree.name
        state.alert = AlertState {
          TextState("Archive worktree?")
        } actions: {
          ButtonState(role: .destructive, action: .confirmArchiveWorktree(worktree.id, repository.id)) {
            TextState("Archive worktree")
          }
          ButtonState(role: .cancel) {
            TextState("Cancel")
          }
        } message: {
          TextState(
            "You can find \(alertWorktreeName) later in Menu Bar > Worktrees > Archived Worktrees (\(archivedDisplay))."
          )
        }
        return .none

      case .requestArchiveWorktrees(let targets):
        var validTargets: [ArchiveWorktreeTarget] = []
        var seenWorktreeIDs: Set<Worktree.ID> = []
        for target in targets {
          guard seenWorktreeIDs.insert(target.worktreeID).inserted else { continue }
          if state.removingRepositoryIDs[target.repositoryID] != nil {
            continue
          }
          guard let repository = state.repositories[id: target.repositoryID],
            let worktree = repository.worktrees[id: target.worktreeID]
          else {
            continue
          }
          let lifecycle = state.sidebarItems[id: worktree.id]?.lifecycle ?? .idle
          if state.isMainWorktree(worktree)
            || lifecycle != .idle
            || state.isWorktreeArchived(worktree.id)
          {
            continue
          }
          validTargets.append(target)
        }
        guard !validTargets.isEmpty else {
          return .none
        }
        if validTargets.count == 1, let target = validTargets.first {
          return .send(.requestArchiveWorktree(target.worktreeID, target.repositoryID))
        }
        let count = validTargets.count
        @Shared(.settingsFile) var settingsFile
        let archivedDisplay =
          AppShortcuts.archivedWorktrees
          .effective(from: settingsFile.global.shortcutOverrides)?.display ?? "none"
        state.alert = AlertState {
          TextState("Archive \(count) worktrees?")
        } actions: {
          ButtonState(role: .destructive, action: .confirmArchiveWorktrees(validTargets)) {
            TextState("Archive \(count) worktrees")
          }
          ButtonState(role: .cancel) {
            TextState("Cancel")
          }
        } message: {
          TextState(
            "You can find them later in Menu Bar > Worktrees > Archived Worktrees (\(archivedDisplay))."
          )
        }
        return .none

      case .alert(.presented(.confirmArchiveWorktree(let worktreeID, let repositoryID))):
        return .send(.archiveWorktreeConfirmed(worktreeID, repositoryID))

      case .alert(.presented(.confirmArchiveWorktrees(let targets))):
        return .merge(
          targets.map { target in
            .send(.archiveWorktreeConfirmed(target.worktreeID, target.repositoryID))
          }
        )

      case .scriptCompleted(let worktreeID, let kind, let exitCode, let tabId):
        // `runningScripts` reconciles from the terminal's row projection
        // (sole populator), so completion here only surfaces failures.
        guard let exitCode, exitCode != 0 else { return .none }
        state.alert = blockingScriptFailureAlert(
          kind: kind,
          exitCode: exitCode,
          worktreeID: worktreeID,
          tabId: tabId,
          state: state
        )
        return .none

      case .archiveWorktreeConfirmed(let worktreeID, let repositoryID, let background):
        state.alert = nil
        guard state.removingRepositoryIDs[repositoryID] == nil else {
          // Repo is being removed, so the archive can't proceed; resolve a
          // deferred CLI ack as a failure instead of stranding it until timeout.
          return .send(.archiveWorktreeApplyFailed(worktreeID))
        }
        guard let repository = state.repositories[id: repositoryID],
          let worktree = repository.worktrees[id: worktreeID]
        else {
          // Resolve a deferred CLI ack instead of stranding it until timeout.
          return .send(.archiveWorktreeApplyFailed(worktreeID))
        }
        if state.isWorktreeArchived(worktreeID) {
          // End state already reached, so a pending CLI ack resolves as success.
          return .send(.archiveWorktreeApplied(worktreeID))
        }
        if state.sidebarItems[id: worktreeID]?.lifecycle == .archiving {
          // The in-flight archive emits its own completion, which resolves any pending ack.
          return .none
        }
        // Revalidate at confirm: a stale UI dialog can outlive the conditions it
        // was shown under (the row began deleting, or is a folder/main worktree).
        // Reject and resolve any parked ack rather than archive mid-teardown.
        guard repository.isGitRepository,
          !state.isMainWorktree(worktree),
          state.sidebarItems[id: worktreeID]?.lifecycle.isTerminating != true
        else {
          return .send(.archiveWorktreeApplyFailed(worktreeID))
        }
        @Shared(.repositorySettings(worktree.repositoryRootURL, host: worktree.host)) var repositorySettings
        let script = repositorySettings.archiveScript
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        // Orphan rows have no working dir to run a script in; skip
        // straight to the apply step so the cleanup still completes.
        if trimmed.isEmpty || worktree.isMissing {
          return .send(.archiveWorktreeApply(worktreeID, repositoryID))
        }
        // Publish `.archiving` before launching the script: `runBlockingScript`
        // can synchronously emit a launch-failure completion, which the completion
        // guards would discard as a stale non-archiving row if it raced ahead of
        // the lifecycle transition. Concatenation orders the row change first.
        return .concatenate(
          state.setRowLifecycleEffect(worktreeID, .archiving),
          .send(
            .delegate(
              .runBlockingScript(
                worktree, repositoryID: repositoryID, kind: .archive, script: script,
                focusing: !background))
          )
        )

      case .archiveScriptCompleted(let worktreeID, let exitCode, let tabId):
        guard state.sidebarItems[id: worktreeID]?.lifecycle == .archiving else {
          repositoriesLogger.debug("Ignoring archiveScriptCompleted for \(worktreeID): not archiving")
          // A vanished row means the archive was torn down mid-script (its repo was
          // removed and reconciled away), so no apply follows; resolve a parked CLI
          // ack on exit 0 rather than strand it. A row that is merely present-but-
          // non-archiving is a stale/duplicate completion: a newer archive re-parks
          // its ack before marking the row archiving, so failing here would reject
          // that newer ack. Leave it for the newer operation to resolve.
          if exitCode == 0, state.sidebarItems[id: worktreeID] == nil {
            return .send(.archiveWorktreeApplyFailed(worktreeID))
          }
          return .none
        }
        let resetLifecycle = state.setRowLifecycleEffect(worktreeID, .idle)
        switch exitCode {
        case 0:
          guard let repositoryID = state.repositoryID(containing: worktreeID) else {
            repositoriesLogger.warning(
              "Archive script succeeded but repository not found for worktree \(worktreeID)"
            )
            state.alert = messageAlert(
              title: "Archive failed",
              message: "The archive script completed successfully, but the worktree could not be found."
                + " It may have been removed."
            )
            // Resolve a deferred CLI ack instead of stranding it until timeout.
            return .merge(resetLifecycle, .send(.archiveWorktreeApplyFailed(worktreeID)))
          }
          return .merge(resetLifecycle, .send(.archiveWorktreeApply(worktreeID, repositoryID)))
        case nil:
          repositoriesLogger.debug("Archive script cancelled or tab closed for worktree \(worktreeID)")
          return resetLifecycle
        case let code?:
          state.alert = blockingScriptFailureAlert(
            kind: .archive, exitCode: code, worktreeID: worktreeID, tabId: tabId, state: state
          )
          return resetLifecycle
        }

      case .archiveWorktreeApply(let worktreeID, let repositoryID):
        // Deliver the commit from a Task so the teardown never runs on a
        // synchronous UI send: the departing surface's isolated deinit, freed
        // inside the still-live TCA task-local scope during the commit's
        // `withAnimation` flush, aborts with an invalid free (issue #784). Keep
        // this a pure forward; mutating here re-arms the crash.
        return .run { send in await send(.archiveWorktreeCommit(worktreeID, repositoryID)) }

      case .archiveWorktreeCommit(let worktreeID, let repositoryID):
        guard state.removingRepositoryIDs[repositoryID] == nil else {
          // Repo removal began while the archive ran; the archived end state would
          // vanish with it, so fail the ack instead of recording a false success.
          return .send(.archiveWorktreeApplyFailed(worktreeID))
        }
        guard let repository = state.repositories[id: repositoryID],
          let worktree = repository.worktrees[id: worktreeID]
        else {
          repositoriesLogger.warning(
            "archiveWorktreeCommit: worktree \(worktreeID) not found in repository \(repositoryID)"
          )
          state.alert = messageAlert(
            title: "Archive failed",
            message: "The worktree could not be found. It may have already been removed."
          )
          return .send(.archiveWorktreeApplyFailed(worktreeID))
        }
        if state.isWorktreeArchived(worktreeID) {
          state.alert = nil
          // End state already reached, so a pending CLI ack resolves as success.
          return .send(.archiveWorktreeApplied(worktreeID))
        }
        let previousSelection = state.selectedWorktreeID
        let previousSelectedWorktree = state.worktree(for: previousSelection)
        let selectionWasRemoved = state.selectedWorktreeID == worktree.id
        let nextSelection =
          selectionWasRemoved
          ? state.nextWorktreeID(afterRemoving: worktree, in: repository)
          : nil
        withAnimation {
          state.alert = nil
          // Drop the item from its current pinned/unpinned bucket
          // and insert into `.archived` with the timestamp. The
          // seed pass in `reconcileSidebarState` guarantees every
          // live non-main worktree lives in either `.pinned` or
          // `.unpinned` before this runs.
          state.$sidebar.withLock { sidebar in
            let from = sidebar.currentBucket(of: worktreeID, in: repositoryID) ?? .unpinned
            sidebar.archive(worktree: worktreeID, in: repositoryID, from: from, at: now)
          }
          if selectionWasRemoved {
            let nextWorktreeID = nextSelection ?? state.firstAvailableWorktreeID(in: repositoryID)
            state.selection = nextWorktreeID.map(SidebarSelection.worktree)
          }
          Self.syncSidebar(&state)
        }
        let repositories = state.repositories
        let selectedWorktree = state.worktree(for: state.selectedWorktreeID)
        let selectionChanged = state.hasSelectionChanged(
          previousSelectionID: previousSelection,
          previousSelectedWorktree: previousSelectedWorktree,
          selectedWorktreeID: state.selectedWorktreeID,
          selectedWorktree: selectedWorktree,
        )
        var effects: [Effect<Action>] = [
          .send(.delegate(.repositoriesChanged(repositories))),
          .send(.archiveWorktreeApplied(worktree.id)),
        ]
        if selectionChanged {
          effects.append(.send(.delegate(.selectedWorktreeChanged(selectedWorktree))))
        }
        return .merge(effects)

      case .archiveWorktreeApplied, .archiveWorktreeApplyFailed:
        // Outbound completion signals; `AppFeature` resolves the CLI ack. No local state change.
        return .none

      case .unarchiveWorktree(let worktreeID):
        guard let repositoryID = state.repositoryID(containing: worktreeID),
          state.sidebar.isArchived(worktreeID, in: repositoryID)
        else {
          return .none
        }
        withAnimation {
          state.$sidebar.withLock { sidebar in
            sidebar.unarchive(worktree: worktreeID, in: repositoryID)
          }
          Self.syncSidebar(&state)
        }
        let repositories = state.repositories
        return .send(.delegate(.repositoriesChanged(repositories)))

      case .unarchiveWorktrees:
        return .none

      case .archiveQuestion:
        return .none

      case .requestDeleteSidebarItems(let targets):
        // Kind discriminator: folders skip the main-worktree guard
        // (their synthetic worktree IS main). Mixed kind selections
        // get rejected, the context menu already blocks mixed
        // bulk, so this only trips if a hotkey somehow routes a
        // heterogeneous selection here.
        var validTargets: [DeleteWorktreeTarget] = []
        var validKinds: Set<SidebarItemFeature.State.Kind> = []
        var seenWorktreeIDs: Set<Worktree.ID> = []
        var rejectedMainWorktreeCount = 0
        for target in targets {
          guard seenWorktreeIDs.insert(target.worktreeID).inserted,
            let repository = state.repositories[id: target.repositoryID],
            let checked = state.checkedForDeletion(target),
            let worktree = checked.worktree
          else { continue }
          if repository.isGitRepository {
            if state.isMainWorktree(worktree) {
              rejectedMainWorktreeCount += 1
              continue
            }
            validKinds.insert(.gitWorktree)
            validTargets.append(checked)
          } else {
            validKinds.insert(.folder)
            validTargets.append(target)
          }
        }
        guard !validTargets.isEmpty, validKinds.count == 1 else {
          // Single-target main-worktree rejection: surface the same
          // "Delete not allowed" feedback the deeplink path already
          // shows, so palette / hotkey / context-menu entries behave
          // consistently instead of silently no-opping.
          if targets.count == 1, validTargets.isEmpty, rejectedMainWorktreeCount == 1 {
            state.alert = messageAlert(
              title: "Delete not allowed",
              message: "Deleting the main worktree is not allowed."
            )
          }
          return .none
        }
        let count = validTargets.count
        if validKinds == [.folder] {
          let folders = validTargets.compactMap { state.repositories[id: $0.repositoryID] }
          let namesList = folders.map(\.name)
            .sorted(by: { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
            .joined(separator: ", ")
          let title = count == 1 ? "Remove folder?" : "Remove \(count) folders?"
          let messageSubject = count == 1 ? folders.first?.name ?? "this folder" : namesList
          let stayOnDiskCopy =
            count == 1
            ? "managing the folder (it stays on disk)"
            : "managing the folders (they stay on disk)"
          // The trash only ever touches local folders (`localRootURL`); remote
          // ones downgrade to remove-only, so offer it whenever any target is
          // local and spell out the split for mixed selections.
          let localCount = folders.count(where: { $0.host == nil })
          let trashCopy: String =
            if count == 1 {
              "move the folder to the Trash"
            } else if localCount == count {
              "move them to the Trash"
            } else if localCount == 1 {
              "move the local folder to the Trash (remote folders are only removed from Supacode)"
            } else {
              "move the local folders to the Trash (remote folders are only removed from Supacode)"
            }
          state.alert = AlertState {
            TextState(title)
          } actions: {
            ButtonState(
              action: .confirmDeleteSidebarItems(validTargets, disposition: .folderUnlink)
            ) {
              TextState("Remove from Supacode")
            }
            if localCount > 0 {
              ButtonState(
                role: .destructive,
                action: .confirmDeleteSidebarItems(validTargets, disposition: .folderTrash)
              ) {
                TextState("Delete from disk")
              }
            }
            ButtonState(role: .cancel) {
              TextState("Cancel")
            }
          } message: {
            TextState(
              localCount > 0
                ? "Remove \(messageSubject)? Choose \"Remove from Supacode\" to stop "
                  + stayOnDiskCopy
                  + ", or \"Delete from disk\" to " + trashCopy + "."
                : "Remove \(messageSubject)? This stops " + stayOnDiskCopy + "."
            )
          }
          return .none
        }
        // The open alert may already be this one: don't ask a second time.
        guard state.alert == nil else { return .none }
        return loadDeletionLosses(of: validTargets)

      case .deletionLossesLoaded(let targets, let losses):
        guard targets.compactMap(state.checkedForDeletion) == targets else {
          return .concatenate(
            .cancel(id: CancelID.deletionLosses),
            .send(.requestDeleteSidebarItems(targets))
          )
        }
        // Never swap out an alert that opened during the check.
        if state.alert == nil {
          state.alert = confirmationAlertForWorktreeDeletion(targets, losses: losses, state: state)
        }
        return .cancel(id: CancelID.deletionLosses)

      case .alert(.presented(.confirmDeleteSidebarItems(let targets, let disposition))):
        // Kind-and-disposition mapping: folders carry the
        // disposition into `removingRepositoryIDs` so
        // `.deleteScriptCompleted` can route by stored choice later.
        // Git worktrees run the standard per-worktree pipeline and
        // don't record a repo-level disposition. Kind / disposition
        // mismatches are impossible under the current alert surface
        // and a caller bypassing those guards is a bug, so flag it via
        // `reportIssue` instead of dropping silently.
        state.alert = nil
        // The branch or the setting changed under the open dialog: ask about what is there now.
        if disposition == .gitWorktreeDelete, targets.compactMap(state.checkedForDeletion) != targets {
          return .send(.requestDeleteSidebarItems(targets))
        }
        var validTargets: [DeleteWorktreeTarget] = []
        var folderBatchIDs: Set<Repository.ID> = []
        for target in targets {
          guard let repository = state.repositories[id: target.repositoryID],
            state.removingRepositoryIDs[target.repositoryID] == nil
          else { continue }
          if repository.isGitRepository {
            guard disposition == .gitWorktreeDelete else {
              reportIssue(
                """
                confirmDeleteSidebarItems: received \(disposition) for git worktree \
                \(target.worktreeID): git targets only support .gitWorktreeDelete. \
                Dropping target.
                """
              )
              continue
            }
          } else {
            guard disposition.isFolder else {
              reportIssue(
                """
                confirmDeleteSidebarItems: received \(disposition) for folder \
                \(target.repositoryID): folder targets only support .folderUnlink / \
                .folderTrash. Dropping target.
                """
              )
              continue
            }
            folderBatchIDs.insert(target.repositoryID)
          }
          validTargets.append(target)
        }
        guard !validTargets.isEmpty else { return .none }
        if !folderBatchIDs.isEmpty {
          // All folder targets in this batch share the same
          // disposition (the alert only ever produces one), so one
          // record shape per repo keeps disposition + batch id in
          // lockstep.
          let batchID = uuid()
          for repositoryID in folderBatchIDs {
            state.removingRepositoryIDs[repositoryID] = RepositoryRemovalRecord(
              disposition: disposition, batchID: batchID
            )
          }
          Self.syncSidebar(&state)
          state.activeRemovalBatches[batchID] =
            ActiveRemovalBatch(id: batchID, pending: folderBatchIDs)
        }
        return .merge(
          validTargets.map {
            .send(.deleteSidebarItemConfirmed($0.worktreeID, $0.repositoryID))
          }
        )

      default:
        return .none
      }
    }
  }
}
