import ComposableArchitecture
import Foundation
import OrderedCollections
import SupacodeSettingsShared
import SwiftUI

extension RepositoriesFeature {
  /// Delete / remove worktree + repository handlers, split from `worktreeArchiveReducer` so each
  /// `Reduce` closure stays well under the type-checker's complexity limit.
  var worktreeRemovalReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .deleteSidebarItemConfirmed(let worktreeID, let repositoryID, let background, let order):
        guard let repository = state.repositories[id: repositoryID],
          let worktree = repository.worktrees[id: worktreeID]
        else {
          repositoriesLogger.debug(
            "deleteSidebarItemConfirmed: worktree \(worktreeID) not found in repository \(repositoryID)."
          )
          return .none
        }
        // Lifecycle re-entry guard: only the first tap proceeds; rapid repeats no-op
        // so the aggregator batch isn't double-drained.
        let confirmedLifecycle = state.sidebarItems[id: worktree.id]?.lifecycle ?? .idle
        if confirmedLifecycle == .archiving
          || confirmedLifecycle == .deleting
          || confirmedLifecycle == .deletingScript
        {
          return .none
        }
        // F4: folder targets only arrive here after the alert's
        // confirm handler seeded a `RepositoryRemovalRecord`. If a
        // future caller short-circuits to this action without going
        // through `.requestDeleteSidebarItems` → confirm, the
        // aggregator would never drain. Flag the invariant breach
        // loudly (tests fail, release warns) and bail out early so
        // we don't fall through to the git-worktree delete path for
        // a folder.
        if !repository.isGitRepository,
          state.removingRepositoryIDs[repository.id] == nil
        {
          reportIssue(
            """
            deleteSidebarItemConfirmed: folder \(repository.id) missing seeded removal \
            record. Callers must go through .requestDeleteSidebarItems → \
            .confirmDeleteSidebarItems so the batch aggregator is set up.
            """
          )
          return .none
        }
        // NOTE: we do NOT clear `state.alert` here.
        //   - Alert-confirmed path: `.confirmDeleteSidebarItems`
        //     already cleared its own confirm alert at entry.
        //   - Auto-delete / merged-sweep path: this action fires
        //     programmatically; an unconditional clear here would
        //     wipe unrelated alerts, specifically the consolidated
        //     trash-failure alert just set by the batch aggregator.
        //   - Deeplink path: same, the caller decides alert state.
        // Only folder-row intents (`.folderUnlink` / `.folderTrash`)
        // route through the folder-removal success branch.
        // `.gitRepositoryUnlink` is a concurrent git-repo section
        // removal that has no bearing on this worktree's delete flow.
        // `nil` is a git worktree delete (no repo-level intent).
        let folderIntent: DeleteDisposition? = {
          guard let record = state.removingRepositoryIDs[repository.id],
            record.disposition.isFolder
          else { return nil }
          return record.disposition
        }()
        let order = order ?? DeletionOrder(worktree: worktree)
        guard let script = worktree.currentScript(\.deleteScript) else {
          if let folderIntent {
            // Empty script: finish the folder flow immediately,
            // trashing the directory first if the user asked for it.
            let selectionWasRemoved = state.selectedWorktreeID == worktreeID
            // `localRootURL` so a remote folder's synthetic path can never aim
            // the local trash at a same-named local directory; remote targets
            // downgrade to remove-only (the alert copy says so).
            let trashURL = folderIntent == .folderTrash ? repository.localRootURL : nil
            return .merge(
              state.setRowLifecycleEffect(worktree.id, .deleting),
              folderRemovalEffect(
                repositoryID: repository.id,
                selectionWasRemoved: selectionWasRemoved,
                diskDeletionURL: trashURL
              )
            )
          }
          return .send(.deleteWorktreeApply(worktreeID, repositoryID, order))
        }
        if folderIntent == nil { state.deletionOrders[worktreeID] = order }
        return .merge(
          state.setRowLifecycleEffect(worktree.id, .deletingScript),
          .send(
            .delegate(
              .runBlockingScript(
                worktree, repositoryID: repositoryID, kind: .delete, script: script,
                focusing: !background))
          )
        )

      case .deleteScriptCompleted(let worktreeID, let exitCode, let tabId):
        guard state.sidebarItems[id: worktreeID]?.lifecycle == .deletingScript else {
          repositoriesLogger.debug(
            "Ignoring deleteScriptCompleted for \(worktreeID): not running a delete script."
          )
          return .none
        }
        let resetLifecycle = state.setRowLifecycleEffect(worktreeID, .idle)
        let order = state.deletionOrders.removeValue(forKey: worktreeID)
        // Route by recorded intent, not live classification: a
        // `git init` mid-script would otherwise flip the check and
        // lose folder intent. Kind divergence is treated as an
        // explicit error so the user can decide what to do.
        let owningRepo = state.repositories.first(where: {
          $0.worktrees.contains(where: { $0.id == worktreeID })
        })
        // Only a folder-row intent (`.folderUnlink` / `.folderTrash`)
        // routes this completion into repo-level removal.
        // `.gitRepositoryUnlink` is a concurrent git-repo remove
        // running independently; it shouldn't hijack the
        // worktree-delete pipeline. `nil` means plain git worktree
        // delete.
        let folderIntent: DeleteDisposition? =
          owningRepo
          .flatMap { state.removingRepositoryIDs[$0.id] }
          .flatMap { $0.disposition.isFolder ? $0.disposition : nil }
        let followupEffect: Effect<Action>
        switch exitCode {
        case 0:
          if let folderIntent, let owningRepo {
            if owningRepo.isGitRepository {
              // Kind flipped between confirmation and completion. Bail out
              // rather than silently picking a path.
              state.alert = messageAlert(
                title: "Folder is now a git repository",
                message: "Supacode stopped the removal because \(owningRepo.name) became a git "
                  + "repository while the delete script was running. Review it and try again."
              )
              followupEffect = signalFolderRemovalFailure(worktreeID: worktreeID, state: &state)
            } else {
              let selectionWasRemoved = state.selectedWorktreeID == worktreeID
              // `localRootURL` so a remote folder's synthetic path can never aim
              // the local trash at a same-named local directory; remote targets
              // downgrade to remove-only (the alert copy says so).
              let trashURL = folderIntent == .folderTrash ? owningRepo.localRootURL : nil
              followupEffect = folderRemovalEffect(
                repositoryID: owningRepo.id,
                selectionWasRemoved: selectionWasRemoved,
                diskDeletionURL: trashURL
              )
            }
          } else if let repositoryID = state.repositoryID(containing: worktreeID) {
            followupEffect = .send(.deleteWorktreeApply(worktreeID, repositoryID, order))
          } else if state.removingRepositoryIDs[RepositoryID(worktreeID.rawValue)]?.disposition.isFolder
            == true
          {
            // Synthetic folder id + open folder record: drain the aggregator
            // so siblings don't hang. Only surface the alert when no folder
            // record exists.
            repositoriesLogger.warning(
              "Delete script succeeded but repository vanished for folder worktree "
                + "\(worktreeID); draining batch as failure."
            )
            followupEffect = signalFolderRemovalFailure(worktreeID: worktreeID, state: &state)
          } else {
            repositoriesLogger.warning(
              "Delete script succeeded but repository not found for worktree \(worktreeID)"
            )
            followupEffect = .send(
              .deleteWorktreeFailed(
                "The delete script completed successfully, but the worktree could not be found."
                  + " It may have been removed.", worktreeID: worktreeID))
          }
        case nil:
          // User closed the script tab.
          repositoriesLogger.debug(
            "Delete script cancelled or tab closed for worktree \(worktreeID).")
          followupEffect = signalFolderRemovalFailure(worktreeID: worktreeID, state: &state)
        case let code?:
          // Script failed. Show the standard failure alert AND for folder
          // removals signal the aggregator so bulk batches don't hang.
          // Git worktree delete has no batch.
          state.alert = blockingScriptFailureAlert(
            kind: .delete, exitCode: code, worktreeID: worktreeID, tabId: tabId, state: state
          )
          followupEffect = signalFolderRemovalFailure(worktreeID: worktreeID, state: &state)
        }
        return .merge(resetLifecycle, followupEffect)

      case .deleteWorktreeApply(let worktreeID, let repositoryID, let order):
        guard let repository = state.repositories[id: repositoryID],
          let worktree = repository.worktrees[id: worktreeID]
        else {
          repositoriesLogger.warning(
            "deleteWorktreeApply: worktree \(worktreeID) not found in repository \(repositoryID)"
          )
          return .send(
            .deleteWorktreeFailed(
              "The worktree could not be found. It may have already been removed.", worktreeID: worktreeID))
        }
        let selectionWasRemoved = state.selectedWorktreeID == worktree.id
        let nextSelection =
          selectionWasRemoved
          ? state.nextWorktreeID(afterRemoving: worktree, in: repository)
          : nil
        @Shared(.settingsFile) var settingsFile
        var order = order ?? DeletionOrder(worktree: worktree)
        order.deletesBranch = order.deletesBranch && settingsFile.global.deleteBranchOnDeleteWorktree
        // Host-aware: a remote worktree is removed via `git worktree remove`
        // over ssh on the host, not against the local checkout.
        let deleteClient = gitClient(for: worktree)
        return .merge(
          state.setRowLifecycleEffect(worktree.id, .deleting),
          .run { [order, uuid] send in
            do {
              let verdict = try await deleteClient.deletionVerdict(order)
              guard case .proceed(let checked, let deletesBranch, let keptBranch) = verdict else {
                await MainActor.run {
                  send(.sidebarItems(.element(id: worktree.id, action: .lifecycleChanged(.idle))))
                }
                if verdict == .moreLosses {
                  let target = DeleteWorktreeTarget(worktreeID: worktree.id, repositoryID: repository.id)
                  await send(.requestDeleteSidebarItems([target], origin: order.origin, hasChanged: true))
                } else {
                  repositoriesLogger.info("Kept \(worktree.id): the merged branch is not checked out there any more.")
                }
                return
              }
              _ = try await deleteClient.removeWorktree(checked, deletesBranch)
              await send(
                .worktreeDeleted(
                  worktree.id,
                  repositoryID: repository.id,
                  selectionWasRemoved: selectionWasRemoved,
                  nextSelection: nextSelection
                )
              )
              if let keptBranch {
                await send(
                  .showMessage(
                    SidebarMessage(
                      id: uuid(), kind: .success, title: "Deleted the worktree", subject: keptBranch,
                      detail: "Its local branch stays, because it is not as it was when deleting began.")))
              }
            } catch {
              await send(.deleteWorktreeFailed(error.localizedDescription, worktreeID: worktree.id))
            }
          }
        )

      case .worktreeDeleted(
        let worktreeID,
        let repositoryID,
        _,
        let nextSelection
      ):
        let previousSelection = state.selectedWorktreeID
        let previousSelectedWorktree = state.worktree(for: previousSelection)
        withAnimation(.easeOut(duration: 0.2)) {
          state.pendingWorktrees.removeAll { $0.id == worktreeID }
          state.approvedExpiries[worktreeID] = nil
          state.resetRowLifecycleSyncBeforeReconcile(itemID: worktreeID)
          // Drop the worktree from every bucket in its section. The worktree is
          // going away entirely so its current bucket doesn't matter.
          _ = state.$sidebar.withLock { sidebar in
            sidebar.removeAnywhere(worktree: worktreeID, in: repositoryID)
          }
          _ = state.removeWorktree(worktreeID, repositoryID: repositoryID)
          let selectionNeedsUpdate = state.selection == .worktree(worktreeID)
          if selectionNeedsUpdate {
            let nextWorktreeID = nextSelection ?? state.firstAvailableWorktreeID(in: repositoryID)
            state.selection = nextWorktreeID.map(SidebarSelection.worktree)
          }
          Self.syncSidebar(&state)
        }
        let roots = state.repositories.map(\.rootURL)
        let repositories = state.repositories
        let selectedWorktree = state.worktree(for: state.selectedWorktreeID)
        let selectionChanged = state.hasSelectionChanged(
          previousSelectionID: previousSelection,
          previousSelectedWorktree: previousSelectedWorktree,
          selectedWorktreeID: state.selectedWorktreeID,
          selectedWorktree: selectedWorktree,
        )
        var immediateEffects: [Effect<Action>] = [
          .send(.delegate(.repositoriesChanged(repositories)))
        ]
        if selectionChanged {
          immediateEffects.append(.send(.delegate(.selectedWorktreeChanged(selectedWorktree))))
        }
        let followupEffects: [Effect<Action>] = [
          roots.isEmpty ? .none : .send(.reloadRepositories(animated: true))
        ]
        return .concatenate(
          .merge(immediateEffects),
          .merge(followupEffects)
        )

      case .repositoriesMoved(let offsets, let destination):
        var ordered = state.orderedRepositoryIDs()
        guard !offsets.isEmpty, ordered.indices.contains(offsets.min() ?? 0),
          destination <= ordered.count
        else { return .none }
        ordered.move(fromOffsets: offsets, toOffset: destination)
        withAnimation(.snappy(duration: 0.2)) {
          state.$sidebar.withLock { sidebar in
            var reordered: OrderedDictionary<Repository.ID, SidebarState.Section> = [:]
            for id in ordered {
              reordered[id] = sidebar.sections[id] ?? .init()
            }
            // Sections for repos still loading / not yet seen are
            // reliably absent from `ordered`; append them in their
            // original relative order so a live-row reorder doesn't
            // silently reshuffle curation on them.
            for (id, section) in sidebar.sections where reordered[id] == nil {
              reordered[id] = section
            }
            sidebar.sections = reordered
          }
        }
        return .none

      case .pinnedWorktreesMoved(let repositoryID, let offsets, let destination):
        guard let repository = state.repositories[id: repositoryID] else { return .none }
        let currentPinned = state.orderedPinnedWorktreeIDs(in: repository)
        guard currentPinned.count > 1 else { return .none }
        var reordered = currentPinned
        reordered.move(fromOffsets: offsets, toOffset: destination)
        withAnimation(.snappy(duration: 0.2)) {
          state.$sidebar.withLock { sidebar in
            sidebar.reorder(bucket: .pinned, in: repositoryID, to: reordered)
          }
          RepositoriesFeature.syncSidebar(&state)
        }
        return .none

      case .unpinnedWorktreesMoved(let repositoryID, let offsets, let destination):
        guard let repository = state.repositories[id: repositoryID] else { return .none }
        let currentUnpinned = state.orderedUnpinnedWorktreeIDs(in: repository)
        guard currentUnpinned.count > 1 else { return .none }
        var reordered = currentUnpinned
        reordered.move(fromOffsets: offsets, toOffset: destination)
        withAnimation(.snappy(duration: 0.2)) {
          state.$sidebar.withLock { sidebar in
            sidebar.reorder(bucket: .unpinned, in: repositoryID, to: reordered)
          }
          RepositoriesFeature.syncSidebar(&state)
        }
        return .none

      case .deleteWorktreeFailed(let message, let worktreeID):
        state.alert = messageAlert(title: "Unable to delete worktree", message: message)
        guard state.sidebarItems[id: worktreeID]?.lifecycle == .deleting else { return .none }
        return state.setRowLifecycleEffect(worktreeID, .idle)

      case .requestDeleteRepository(let repositoryID):
        state.alert = confirmationAlertForRepositoryRemoval(repositoryID: repositoryID, state: state)
        return .none

      case .requestRemoveFailedRepository(let repositoryID):
        state.alert = confirmationAlertForFailedRepositoryRemoval(
          repositoryID: repositoryID, state: state
        )
        return .none

      case .removeFailedRepository(let repositoryID):
        // Its root is saved elsewhere: left there it would come back, without its name, colour and pins.
        if Self.parseRemoteRoot(repositoryID.rawValue) != nil {
          return .merge(
            state.forgetRemoteTerminals(of: repositoryID),
            .send(.removeRemoteRepository(repositoryID))
          )
        }
        state.loadFailuresByID.removeValue(forKey: repositoryID)
        state.resolvedForgeByRepositoryID.removeValue(forKey: repositoryID)
        state.repositoryRoots.removeAll {
          RepositoryID($0.standardizedFileURL.path(percentEncoded: false)) == repositoryID
        }
        // Drop persisted customization so re-adding the same path doesn't
        // silently restore the old title/color, matching the healthy-repo path.
        state.$sidebar.withLock { sidebar in
          _ = sidebar.sections.removeValue(forKey: repositoryID)
        }
        state.dropStaleFailedRepositorySelection()
        let stopRetries = stopLocalRetries(&state)
        let load = Effect<Action>.run { send in
          let loadedPaths = await repositoryPersistence.loadRoots()
          var seen: Set<String> = []
          let rootPaths = loadedPaths.filter { seen.insert($0).inserted }
          let remaining = rootPaths.filter { $0 != repositoryID.rawValue }
          await repositoryPersistence.saveRoots(remaining)
          await repositoryPersistence.pruneRepositoryConfigs([repositoryID.rawValue])
          let roots = remaining.map { URL(fileURLWithPath: $0) }
          let loadResult = await loadRepositoriesData(roots)
          await send(.gitEnvironmentChanged(loadResult.environmentError))
          await send(
            .repositoriesLoaded(
              loadResult.repositories,
              failures: loadResult.failures,
              roots: roots,
              animated: true
            )
          )
        }
        .cancellable(id: CancelID.load, cancelInFlight: true)
        return .merge(stopRetries, load)

      case .alert(.presented(.confirmRemoveFailedRepository(let repositoryID))):
        state.alert = nil
        return .send(.removeFailedRepository(repositoryID))

      case .alert(.presented(.confirmDeleteRepository(let repositoryID))):
        guard let repository = state.repositories[id: repositoryID] else {
          return .none
        }
        if state.removingRepositoryIDs[repository.id] != nil {
          return .none
        }
        state.alert = nil
        // Remote repos aren't on disk locally, so removing one just drops its
        // persisted config + reloads; the remote files are untouched.
        if repository.host != nil {
          return .send(.removeRemoteRepository(repositoryID))
        }
        // Section-level removal: Supacode never nukes a git repo's
        // on-disk state. No script runs; signal completion
        // immediately and let the aggregator (batch of 1) emit the
        // terminal.
        let selectionWasRemoved =
          state.selectedWorktreeID.map { id in
            repository.worktrees.contains(where: { $0.id == id })
          } ?? false
        let batchID = uuid()
        state.removingRepositoryIDs[repository.id] = RepositoryRemovalRecord(
          disposition: .gitRepositoryUnlink, batchID: batchID
        )
        Self.syncSidebar(&state)
        state.activeRemovalBatches[batchID] =
          ActiveRemovalBatch(id: batchID, pending: [repository.id])
        return .send(
          .repositoryRemovalCompleted(
            repository.id, outcome: .success, selectionWasRemoved: selectionWasRemoved))

      case .repositoryRemovalCompleted(
        let repositoryID, let outcome, let selectionWasRemoved):
        state.resolvedForgeByRepositoryID.removeValue(forKey: repositoryID)
        // Aggregator entry point. Every repo-level removal
        // (successful or not) drains through here so bulk batches
        // fire a single terminal `.repositoriesRemoved` after the
        // last target reports in. `.failure` outcomes keep the
        // batch progressing past failures without removing the
        // repo from state.
        guard let record = state.removingRepositoryIDs[repositoryID],
          var batch = state.activeRemovalBatches[record.batchID]
        else {
          // Orphaned completion: every sender seeds the record +
          // batch before signalling, so arriving here means a bug
          // (e.g. future caller skipped setup). Surface it loudly
          // via `reportIssue` so tests fail and release builds emit
          // a warning, and defensively clean up any state the
          // absent terminal would otherwise leave hanging.
          reportIssue(
            """
            repositoryRemovalCompleted: no active batch for \(repositoryID). \
            This indicates an invariant violation: every confirm handler \
            must seed a batch before per-target work fires.
            """
          )
          state.removingRepositoryIDs[repositoryID] = nil
          // Narrow the cleanup to the folder-synthetic worktree id so a future
          // caller passing a git repo id here can't disturb sibling-worktree state.
          let orphanFolderWorktreeID = state.resolvedFolderRowID(for: repositoryID)
          switch outcome {
          case .success:
            return .send(
              .repositoriesRemoved([repositoryID], selectionWasRemoved: selectionWasRemoved))
          case .failureSilent:
            return state.clearFolderRowLifecycleEffect(orphanFolderWorktreeID)
          case .failureWithMessage(let message):
            state.alert = messageAlert(
              title: "Delete from disk failed", message: message
            )
            return state.clearFolderRowLifecycleEffect(orphanFolderWorktreeID)
          }
        }
        let batchID = record.batchID
        batch.pending.remove(repositoryID)
        batch.selectionWasRemoved = batch.selectionWasRemoved || selectionWasRemoved
        // Failure cleanup is scoped to the folder-synthetic worktree id because only
        // folder dispositions reach a failure completion. Git repo unlink hardcodes success.
        let folderWorktreeIDForFailure: Worktree.ID? =
          record.disposition.isFolder ? state.resolvedFolderRowID(for: repositoryID) : nil
        var rowEffects: [Effect<Action>] = []
        switch outcome {
        case .success:
          batch.succeeded.append(repositoryID)
        // `.repositoriesRemoved` clears `removingRepositoryIDs`
        // for the successful targets as part of the terminal,
        // leave the record in place so the UI keeps showing the
        // "removing" indicator until then.
        case .failureSilent:
          state.removingRepositoryIDs[repositoryID] = nil
          if let folderWorktreeIDForFailure {
            rowEffects.append(state.clearFolderRowLifecycleEffect(folderWorktreeIDForFailure))
          }
          batch.hasSilentFailure = true
        case .failureWithMessage(let message):
          state.removingRepositoryIDs[repositoryID] = nil
          if let folderWorktreeIDForFailure {
            rowEffects.append(state.clearFolderRowLifecycleEffect(folderWorktreeIDForFailure))
          }
          batch.failureMessagesByRepositoryID[repositoryID] = message
        }
        if batch.pending.isEmpty {
          state.activeRemovalBatches[batchID] = nil
          // Consolidated failure alert: when any target in the
          // batch reported a `.failureWithMessage`, surface one
          // alert listing them. Avoids parallel `.presentAlert`
          // races where the last trash failure overwrites the
          // others.
          //
          // When a `.failureSilent` target in the same batch has
          // already set `state.alert` directly (blocking-script
          // failure / user cancel / kind-flip), preserve the
          // caller's alert and log the trash failures instead of
          // clobbering. macOS only shows one alert at a time, and
          // the script-failure alert carries actionable context
          // (the "View Terminal" button) that the consolidated
          // trash alert does not.
          if !batch.failureMessagesByRepositoryID.isEmpty {
            if batch.hasSilentFailure {
              for (id, message) in batch.failureMessagesByRepositoryID {
                let name = state.repositories[id: id]?.name ?? id.rawValue
                repositoriesLogger.warning(
                  "Trash failure for \(name) (\(id)) suppressed "
                    + "(silent-failure alert already showing for sibling target): \(message)"
                )
              }
            } else {
              // Resolve names NOW (while `state.repositories`
              // still has every batch member) so the alert stays
              // user-recognizable even if the downstream
              // `.repositoriesRemoved` → `.repositoriesLoaded`
              // reloads prune an entry before the alert is read.
              var namesByRepositoryID: [Repository.ID: String] = [:]
              for id in batch.failureMessagesByRepositoryID.keys {
                if let name = state.repositoryName(for: id) {
                  namesByRepositoryID[id] = name
                }
              }
              state.alert = consolidatedTrashFailureAlert(
                failureMessagesByRepositoryID: batch.failureMessagesByRepositoryID,
                namesByRepositoryID: namesByRepositoryID
              )
            }
          }
          guard !batch.succeeded.isEmpty else {
            return .merge(rowEffects)
          }
          rowEffects.append(
            .send(
              .repositoriesRemoved(
                batch.succeeded, selectionWasRemoved: batch.selectionWasRemoved))
          )
          return .merge(rowEffects)
        }
        state.activeRemovalBatches[batchID] = batch
        return .merge(rowEffects)

      case .repositoriesRemoved(let repositoryIDs, let selectionWasRemoved):
        // Bulk terminal: mutates `repositories` / `repositoryRoots`
        // synchronously, emits one `.repositoriesLoaded` for
        // reconciliation and a single cancellable persistence save.
        // Firing once per batch (instead of once per target) removes
        // the reload race.
        guard !repositoryIDs.isEmpty else { return .none }
        let idSet = Set(repositoryIDs)
        for id in repositoryIDs {
          state.removingRepositoryIDs[id] = nil
        }
        state.resetRowLifecycleSyncBeforeReconcile(inRepositories: idSet)
        if selectionWasRemoved {
          state.selection = nil
          state.shouldSelectFirstAfterReload = true
        }
        // Drop sidebar sections for explicitly-removed repos before
        // reconcile fires. `preserveOrphanSections` keeps customized
        // tombstones across transient drops (filesystem flutter), but
        // an explicit "Remove Repository" must not silently restore
        // the user's old title / color when the same path is re-added
        // later.
        state.$sidebar.withLock { sidebar in
          for id in repositoryIDs {
            sidebar.sections.removeValue(forKey: id)
          }
        }
        // Remote configs live in `remoteRepositoryRoots`, which the local-root
        // prune below can't touch; drop them here or the roster merge in
        // `.repositoriesLoaded` resurrects the repo the user just removed.
        @Shared(.remoteRepositoryRoots) var remoteRepositoryRoots
        if remoteRepositoryRoots.contains(where: { idSet.contains(RepositoryID($0)) }) {
          $remoteRepositoryRoots.withLock { roots in
            roots.removeAll { idSet.contains(RepositoryID($0)) }
          }
        }
        let selectedWorktree = state.worktree(for: state.selectedWorktreeID)
        let remainingRepositories = Array(state.repositories.filter { !idSet.contains($0.id) })
        let remainingRoots = state.repositoryRoots.filter {
          !idSet.contains(RepositoryID($0.standardizedFileURL.path(percentEncoded: false)))
        }
        let remainingFailures = state.loadFailuresByID
          .filter { !idSet.contains($0.key) }
          .map { LoadFailure(rootID: $0.key, message: $0.value) }
        let pathsToPersist = remainingRoots.map {
          $0.standardizedFileURL.path(percentEncoded: false)
        }
        let removedIDs = Array(idSet)
        return .merge(
          .send(.delegate(.selectedWorktreeChanged(selectedWorktree))),
          .send(
            .repositoriesLoaded(
              remainingRepositories,
              failures: remainingFailures,
              roots: remainingRoots,
              animated: true
            )
          ),
          .run { _ in
            // `saveRoots` replaces the `repositoryRoots` array with
            // the pruned list; `pruneRepositoryConfigs` drops the
            // `repositories` dict entries (scripts / run config /
            // open action) for repos that just left. Without the
            // second step those entries pile up forever,
            // especially visible for folder repos that users add +
            // remove while exploring.
            await repositoryPersistence.saveRoots(pathsToPersist)
            await repositoryPersistence.pruneRepositoryConfigs(removedIDs.map(\.rawValue))
          }
          .cancellable(id: CancelID.persistRoots, cancelInFlight: true)
        )
      case .deletionQuestion(.presented(.delegate(.delete))):
        guard let question = state.deletionQuestion else { return .none }
        state.deletionQuestion = nil
        let targets = question.items.map(\.target)
        let now = DeletionQuestionFeature.State(
          targets: targets.compactMap(state.checkedForDeletion), in: state, origin: question.origin)
        // The branch, the setting or what runs there changed under the open question.
        guard now.items.map(\.target) == targets, !now.doesMore(than: question) else {
          return .send(.requestDeleteSidebarItems(targets, origin: question.origin, hasChanged: true))
        }
        return .merge(
          question.items.map { item in
            .send(
              .deleteSidebarItemConfirmed(
                item.id, item.target.repositoryID, background: question.origin?.background ?? false,
                order: DeletionOrder(
                  worktree: item.worktree, deletesBranch: item.target.deletesBranch, confirmed: item.details,
                  origin: question.origin)))
          })

      case .deletionQuestion(.presented(.delegate(.archive(let targets)))):
        state.deletionQuestion = nil
        return askOrArchive(targets, state: &state)

      case .deletionQuestion:
        return .none

      default:
        return .none
      }
    }
  }
}
