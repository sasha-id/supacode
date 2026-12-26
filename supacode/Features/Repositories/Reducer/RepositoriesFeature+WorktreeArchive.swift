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
        // Folder repos have a synthesized main-worktree; archive
        // targets it via `isMainWorktree` geometry. Surface the
        // `folderIncompatibleAlert` feedback the deeplink layer
        // already shows so hotkeys don't silently no-op.
        if state.removingRepositoryIDs[repositoryID] == nil,
          let repository = state.repositories[id: repositoryID], !repository.isGitRepository,
          repository.worktrees[id: worktreeID] != nil
        {
          state.alert = folderIncompatibleAlert(action: .archive)
          return .none
        }
        return askOrArchive([.init(worktreeID: worktreeID, repositoryID: repositoryID)], state: &state)

      case .requestArchiveWorktrees(let targets):
        return askOrArchive(targets, state: &state)

      case .archiveQuestion(.presented(.delegate(.archive(let idleOnly)))):
        guard let shown = state.archiveQuestion else { return .none }
        var now = ArchiveQuestionFeature.State(targets: shown.items.map(\.target), in: state)
        let chosen = Set((idleOnly ? shown.idle : shown.items).map(\.id))
        // An agent can have started under the open question.
        guard !now.goesBeyond(shown, for: chosen) else {
          now.hasChanged = true
          state.archiveQuestion = now
          return .none
        }
        state.archiveQuestion = nil
        return archive(now.items.map(\.target).filter { chosen.contains($0.worktreeID) }, state: &state)

      case .scriptCompleted(let worktreeID, let kind, let exitCode, let tabId):
        // `runningScripts` reconciles from the terminal's row projection
        // (sole populator), so completion here only surfaces failures.
        guard case .script(let script) = kind, let exitCode, exitCode != 0 else { return .none }
        // One message per script: a second failure replaces the first.
        let name = script.displayName.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(60)
        var message = SidebarMessage.failure("\(name) failed", id: script.id)
        message.subject = state.worktree(for: worktreeID).map { "in \($0.name)" }
        message.action = .showTab(worktreeID, tabId)
        return .send(.showMessage(message))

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
        guard let script = worktree.currentScript(\.archiveScript) else {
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
          state.archivesToAnnounce.remove(worktreeID)
          return resetLifecycle
        case let code?:
          state.archivesToAnnounce.remove(worktreeID)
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
        let isAnnounced = state.archivesToAnnounce.remove(worktreeID) != nil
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
        let from = state.sidebar.currentBucket(of: worktreeID, in: repositoryID) ?? .unpinned
        var target = ArchiveWorktreeTarget(worktreeID: worktreeID, repositoryID: repositoryID)
        target.place = ArchivedFrom(
          bucket: from,
          index: state.sidebar.sections[repositoryID]?.buckets[from]?.items.index(forKey: worktreeID),
          hadTerminals: state.sidebarItems[id: worktreeID]?.surfaceIDs.isEmpty == false)
        withAnimation {
          state.alert = nil
          // Drop the item from its current pinned/unpinned bucket
          // and insert into `.archived` with the timestamp. The
          // seed pass in `reconcileSidebarState` guarantees every
          // live non-main worktree lives in either `.pinned` or
          // `.unpinned` before this runs.
          state.$sidebar.withLock { sidebar in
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
        if isAnnounced { effects.append(.send(.showMessage(archivedMessage(adding: target, state: state)))) }
        if selectionChanged {
          effects.append(.send(.delegate(.selectedWorktreeChanged(selectedWorktree))))
        }
        return .merge(effects)

      case .rearchiveWorktrees(let targets):
        return rearchive(targets, state: &state)

      case .archiveWorktreeApplied(let worktreeID), .archiveWorktreeApplyFailed(let worktreeID):
        // Outbound completion signals; `AppFeature` resolves the CLI ack.
        state.archivesToAnnounce.remove(worktreeID)
        return .none

      case .unarchiveWorktree(let worktreeID):
        guard let repositoryID = state.repositoryID(containing: worktreeID),
          !unarchive([.init(worktreeID: worktreeID, repositoryID: repositoryID)], state: &state).isEmpty
        else {
          return .none
        }
        return .send(.delegate(.repositoriesChanged(state.repositories)))

      case .unarchiveWorktrees(let targets, let open):
        let unarchived = unarchive(targets, state: &state)
        guard let first = unarchived.first else { return .none }
        let row = state.sidebarItems[id: first.worktreeID]
        let name = row.map { SidebarDisplayName.resolved(custom: $0.customTitle, fallback: $0.name) ?? $0.name }
        let several = "\(unarchived.count) worktrees"
        var message = SidebarMessage(
          id: uuid(), kind: .success, title: "Unarchived", detail: unarchived.count == 1 ? name : several,
          action: .undoUnarchive(unarchived))
        if first.place != nil {
          // Undone: that needs no Undo of its own.
          let hadTerminals = unarchived.contains { $0.place?.hadTerminals == true }
          let isSingle = unarchived.count == 1
          message = SidebarMessage(
            id: uuid(), kind: .success,
            title: isSingle ? "\(DeeplinkQuestion.oneLine(name ?? "Worktree")) is back" : "\(several) are back",
            detail: hadTerminals ? "\(isSingle ? "Its" : "Their") terminals were closed" : nil)
        }
        return .merge(
          .send(.delegate(.repositoriesChanged(state.repositories))),
          .send(.showMessage(message)),
          open ? .send(.selectWorktree(first.worktreeID, focusTerminal: true)) : .none
        )

      case .archiveQuestion:
        return .none

      case .requestDeleteSidebarItems(let targets, let origin, let hasChanged):
        let refusal: Effect<Action> = origin.map { .send(.deletionRefused($0)) } ?? .none
        // Or the automatic delete takes an archived one unasked while this asks, or after a "no".
        if hasChanged {
          for target in targets {
            state.restartArchivePeriod(of: target.worktreeID, in: target.repositoryID, at: now)
          }
        }
        // Kind discriminator: folders skip the main-worktree guard
        // (their synthetic worktree IS main). Mixed kind selections
        // get rejected, the context menu already blocks mixed
        // bulk, so this only trips if a hotkey somehow routes a
        // heterogeneous selection here.
        var validTargets: [DeleteWorktreeTarget] = []
        var validKinds: Set<SidebarItemFeature.State.Kind> = []
        var seenWorktreeIDs: Set<Worktree.ID> = []
        var rejectedMainWorktrees: [DeletionQuestionFeature.MainWorktree] = []
        for target in targets {
          guard seenWorktreeIDs.insert(target.worktreeID).inserted,
            let repository = state.repositories[id: target.repositoryID],
            let checked = state.checkedForDeletion(target),
            let worktree = checked.worktree
          else { continue }
          if repository.isGitRepository {
            if state.isMainWorktree(worktree) {
              rejectedMainWorktrees.append(
                .init(name: worktree.name, repositoryName: state.repositoryName(for: repository.id) ?? repository.name))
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
          // Several at once drop the main worktree silently; alone it gets an answer.
          if targets.count == 1, let mainWorktree = rejectedMainWorktrees.first, state.deletionQuestion == nil {
            state.deletionQuestion = DeletionQuestionFeature.State(mainWorktree: mainWorktree)
          }
          return refusal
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
          let scripts = validTargets.compactMap { state.worktree(for: $0.worktreeID)?.currentScript(\.deleteScript) }
          let scriptCopy =
            switch scripts.count {
            case 0: ""
            case 1: "\n\nThis delete script runs first:\n\(DeeplinkQuestion.visible(scripts[0]))"
            default: "\n\nThe delete scripts of \(scripts.count) folders run first."
            }
          let place = validTargets.first.flatMap { state.distinctRepositoryName(for: $0.repositoryID) } ?? ""
          let asker = origin?.ackToken == nil ? "A link opened outside Supacode" : "A supacode command"
          let originCopy = origin == nil ? "" : "\(asker) asks for this, for \(place).\n\n"
          let removalCopy =
            localCount > 0
            ? "Remove \(messageSubject)? Choose \"Remove from Supacode\" to stop \(stayOnDiskCopy), "
              + "or \"Delete from disk\" to \(trashCopy)."
            : "Remove \(messageSubject)? This stops \(stayOnDiskCopy)."
          state.alert = AlertState {
            TextState(title)
          } actions: {
            ButtonState(
              // Return picks the first button that is not destructive, so from outside there is none.
              role: origin == nil ? nil : .destructive,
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
            TextState(originCopy + removalCopy + scriptCopy)
          }
          return .none
        }
        // The open question may already be this one: don't ask a second time.
        guard !state.isShowingDialog else {
          guard hasChanged else { return refusal }
          let message = "Nothing was deleted: it holds more than when you confirmed. Delete it again to see what."
          return .merge(validTargets.map { .send(.deleteWorktreeFailed(message, worktreeID: $0.worktreeID)) })
        }
        var question = DeletionQuestionFeature.State(targets: validTargets, in: state, origin: origin)
        question.hasChanged = hasChanged
        state.deletionQuestion = question
        return .send(.deletionQuestion(.presented(.checkLosses)))

      case .alert(.presented(.confirmDeleteSidebarItems(let targets, let disposition))):
        // Only folders are confirmed by an alert. They carry the
        // disposition into `removingRepositoryIDs` so
        // `.deleteScriptCompleted` can route by stored choice later.
        // Anything else is a bug in the caller, so flag it via
        // `reportIssue` instead of dropping silently.
        state.alert = nil
        var validTargets: [DeleteWorktreeTarget] = []
        var folderBatchIDs: Set<Repository.ID> = []
        for target in targets {
          guard let repository = state.repositories[id: target.repositoryID],
            state.removingRepositoryIDs[target.repositoryID] == nil
          else { continue }
          guard !repository.isGitRepository, disposition.isFolder else {
            reportIssue(
              """
              confirmDeleteSidebarItems: received \(disposition) for \(target.worktreeID). \
              Folders only support .folderUnlink / .folderTrash, and git worktrees are \
              confirmed by the deletion question. Dropping target.
              """
            )
            continue
          }
          folderBatchIDs.insert(target.repositoryID)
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

  private func rearchive(_ targets: [ArchiveWorktreeTarget], state: inout State) -> Effect<Action> {
    let targets = targets.filter { target in
      // A row that is not idle is being archived or deleted by now.
      state.sidebarItems[id: target.worktreeID]?.lifecycle == .idle
        && state.removingRepositoryIDs[target.repositoryID] == nil
        && state.repositories[id: target.repositoryID]?.worktrees[id: target.worktreeID] != nil
        && !state.isWorktreeArchived(target.worktreeID)
    }
    guard !targets.isEmpty else { return .none }
    let previousSelection = state.selectedWorktreeID
    withAnimation {
      state.$sidebar.withLock { sidebar in
        for target in targets {
          let from = sidebar.currentBucket(of: target.worktreeID, in: target.repositoryID) ?? .unpinned
          sidebar.archive(
            worktree: target.worktreeID, in: target.repositoryID, from: from, at: target.archivedAt ?? now)
        }
      }
      if let open = targets.first(where: { $0.worktreeID == previousSelection }) {
        state.setSingleWorktreeSelection(state.firstAvailableWorktreeID(in: open.repositoryID))
      }
      Self.syncSidebar(&state)
    }
    let changed = Effect<Action>.send(.delegate(.repositoriesChanged(state.repositories)))
    guard state.selectedWorktreeID != previousSelection else { return changed }
    let selected = state.worktree(for: state.selectedWorktreeID)
    return .merge(changed, .send(.delegate(.selectedWorktreeChanged(selected))))
  }

  /// Archives at once where nothing runs, and asks where an agent or a script would be stopped.
  private func askOrArchive(_ targets: [ArchiveWorktreeTarget], state: inout State) -> Effect<Action> {
    let question = ArchiveQuestionFeature.State(targets: targets, in: state)
    guard !question.busy.isEmpty else { return archive(question.items.map(\.target), state: &state) }
    // A second question would wait unseen behind the first.
    guard !state.isShowingDialog else { return .none }
    state.archiveQuestion = question
    return .none
  }

  /// Archives what he chose here. The message with Undo comes once it is done, as a script can run first and fail.
  func archive(_ targets: [ArchiveWorktreeTarget], state: inout State) -> Effect<Action> {
    state.archivesToAnnounce.formUnion(targets.map(\.worktreeID))
    return .merge(targets.map { .send(.archiveWorktreeConfirmed($0.worktreeID, $0.repositoryID)) })
  }

  /// Archiving several is told once: the message on the screen takes `target` in.
  private func archivedMessage(adding target: ArchiveWorktreeTarget, state: State) -> SidebarMessage {
    var targets: [ArchiveWorktreeTarget] = []
    if case .undoArchive(let shown) = state.messages[id: SidebarMessage.archiveID]?.action {
      targets = shown.filter { $0.worktreeID != target.worktreeID && state.isWorktreeArchived($0.worktreeID) }
    }
    targets.append(target)
    let names = targets.compactMap { state.worktree(for: $0.worktreeID)?.name }
    let leaves = names.map { $0.split(separator: "/").last.map(String.init) ?? $0 }
    return SidebarMessage(
      id: SidebarMessage.archiveID, kind: .success,
      title: targets.count == 1 ? "Archived" : "Archived \(targets.count) worktrees",
      detail: DeeplinkQuestion.oneLine((targets.count == 1 ? names : leaves).joined(separator: ", ")),
      action: .undoArchive(targets))
  }

  /// Takes out of the archive what is still in it, and returns that with the date it was archived.
  private func unarchive(_ targets: [ArchiveWorktreeTarget], state: inout State) -> [ArchiveWorktreeTarget] {
    let archived = targets.compactMap { target -> ArchiveWorktreeTarget? in
      // A row that is not idle is being deleted.
      guard state.sidebarItems[id: target.worktreeID]?.lifecycle ?? .idle == .idle,
        state.removingRepositoryIDs[target.repositoryID] == nil,
        state.worktree(for: target.worktreeID) != nil,
        let item = state.sidebar.sections[target.repositoryID]?.buckets[.archived]?.items[target.worktreeID]
      else { return nil }
      var target = target
      target.archivedAt = item.archivedAt
      return target
    }
    guard !archived.isEmpty else { return [] }
    withAnimation {
      state.$sidebar.withLock { sidebar in
        // From the last to the first: each goes to the top, or to the index it had when it was archived.
        for target in archived.reversed() {
          sidebar.move(
            worktree: target.worktreeID, in: target.repositoryID, from: .archived,
            to: target.place?.bucket ?? .unpinned, position: target.place.map { $0.index } ?? 0)
        }
      }
      Self.syncSidebar(&state)
    }
    return archived
  }
}

extension RepositoriesFeature.State {
  /// The worktree of `target`, or `nil` where it cannot be archived now.
  func archivableWorktree(_ target: RepositoriesFeature.ArchiveWorktreeTarget) -> Worktree? {
    guard removingRepositoryIDs[target.repositoryID] == nil,
      let worktree = repositories[id: target.repositoryID]?.worktrees[id: target.worktreeID],
      !isMainWorktree(worktree), !isWorktreeArchived(worktree.id),
      (sidebarItems[id: worktree.id]?.lifecycle ?? .idle) == .idle
    else { return nil }
    return worktree
  }
}
