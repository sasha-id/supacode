import ComposableArchitecture
import Foundation
import OrderedCollections
import SupacodeSettingsShared
import SwiftUI

private nonisolated let worktreeCreationProgressLineLimit = 200
private nonisolated let worktreeCreationProgressUpdateStride = 20
/// For a creation whose id carries no UUID.

nonisolated struct WorktreeCreationProgressUpdateThrottle {
  private let stride: Int
  private var hasEmittedFirstLine = false
  private var unsentLineCount = 0

  init(stride: Int) {
    precondition(stride > 0)
    self.stride = stride
  }

  mutating func recordLine() -> Bool {
    unsentLineCount += 1
    if !hasEmittedFirstLine {
      hasEmittedFirstLine = true
      unsentLineCount = 0
      return true
    }
    if unsentLineCount >= stride {
      unsentLineCount = 0
      return true
    }
    return false
  }

  mutating func flush() -> Bool {
    guard unsentLineCount > 0 else {
      return false
    }
    unsentLineCount = 0
    return true
  }
}

extension RepositoriesFeature {
  /// The New Worktree prompt and what happens to a creation once git is done.
  var worktreeCreationReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .createRandomWorktree:
        guard let repositoryID = state.newWorktreeRepositoryID else {
          let message: String
          if state.repositories.isEmpty {
            message = "Open a repository to create a worktree."
          } else if state.selectedWorktreeID == nil && state.repositories.count > 1 {
            message = "Select a worktree to choose which repository to use."
          } else {
            message = "Unable to resolve a repository for the new worktree."
          }
          state.show(.failure("Unable to create worktree", detail: message))
          return .none
        }
        return .send(.createRandomWorktreeInRepository(repositoryID))

      case .createRandomWorktreeInRepository(
        let repositoryID, let branchName, let upstream, let pendingID, let background, let pin,
        let linkQuestion):
        // Drain a parked CLI ack when a guard rejects, so it can't only time out.
        let cancelAck: Effect<Action> =
          pendingID.map { .send(.cliWorktreeAckCancelled(pendingID: $0)) } ?? .none
        guard let repository = state.repositories[id: repositoryID] else {
          state.show(
            .failure(
              "Unable to create worktree",
              detail: "Unable to resolve a repository for the new worktree."
            ))
          return cancelAck
        }
        // Worktree creation needs a git repository. Folder-kind entries
        // surface the same menu / hotkey / deeplink path, so reject
        // them up front with a clear message instead of letting the
        // request fall into `gitClient.createWorktreeStream` and fail
        // with a raw subprocess error.
        if !repository.isGitRepository {
          state.show(
            .failure(
              "Unable to create worktree",
              detail: "Worktrees are only supported for git repositories."
            ))
          return cancelAck
        }
        if state.removingRepositoryIDs[repository.id] != nil {
          state.show(
            .failure(
              "Unable to create worktree",
              detail: "This repository is being removed."
            ))
          return cancelAck
        }
        @Shared(.settingsFile) var settingsFile
        if !settingsFile.global.promptForWorktreeCreation {
          return .merge(
            .cancel(id: CancelID.worktreePromptLoad),
            .send(
              .createWorktreeInRepository(
                repositoryID: repository.id,
                nameSource: branchName.map { .explicit($0) } ?? .random,
                baseRefSource: .repositorySetting,
                upstream: upstream,
                fetchOrigin: settingsFile.global.fetchOriginBeforeWorktreeCreation,
                pendingID: pendingID,
                background: background,
                pin: pin,
                linkQuestion: linkQuestion
              )
            )
          )
        }
        if state.worktreeCreationPrompt?.isInUse == true {
          return pendingID.map {
            .send(
              .cliWorktreeAckCancelled(
                pendingID: $0, message: "The New Worktree dialog is open. Finish or close it, then try again."))
          } ?? .none
        }
        // The interactive prompt mints the worktree later; park the CLI ack id so
        // the prompt's create threads it and a cancel / dismiss drains it. A new
        // prompt supersedes any prior one (single slot), so drain a stale parked
        // id first instead of orphaning it (covers a user prompt replacing a CLI
        // one, and back-to-back CLI prompts).
        let supersededAckEffects: [Effect<Action>] = state.parkedWorktreeRequests.values
          .compactMap(\.pendingID)
          .map { .send(.cliWorktreeAckCancelled(pendingID: $0)) }
        state.parkedWorktreeRequests.removeAll()
        // Parked even without an ack id, so a URL-scheme caller's opt-out still
        // reaches the create the prompt eventually dispatches.
        state.parkedWorktreeRequests[repository.id] = .init(
          pendingID: pendingID, background: background, pin: pin, upstream: upstream, branchName: branchName)
        if state.worktreeCreationPrompt?.repositoryID == repository.id {
          // Already open: only an explicit choice replaces a pick.
          if upstream != .automatic { state.worktreeCreationPrompt?.selectedUpstream = upstream }
          if let branchName { state.worktreeCreationPrompt?.branchName = branchName }
          state.worktreeCreationPrompt?.isRepositoryFixed = pendingID != nil
        } else {
          state.worktreeCreationPrompt = makePrompt(for: repository, state: state)
        }
        state.worktreeCreationPrompt?.linkQuestion = linkQuestion
        // The question names the setup script of this repository.
        if linkQuestion != nil {
          state.worktreeCreationPrompt?.isRepositoryFixed = true
          // What the link chose has to be seen.
          if upstream != .automatic { state.worktreeCreationPrompt?.showAdvancedOptions = true }
        }
        let checkEffect: Effect<Action> =
          branchName == nil ? .none : .send(.worktreeCreationPrompt(.presented(.checkBranch)))
        return .merge(supersededAckEffects + [loadPromptData(for: repository), checkEffect])

      case .promptedWorktreeCreationDataLoaded(let repositoryID, let automaticBaseRef, let remoteNames):
        guard state.worktreeCreationPrompt?.repositoryID == repositoryID else { return .none }
        state.worktreeCreationPrompt?.automaticBaseRef = automaticBaseRef
        state.worktreeCreationPrompt?.remoteNames = remoteNames
        return .none

      case .promptedWorktreeBranchesLoaded(let repositoryID, let inventory):
        guard var prompt = state.worktreeCreationPrompt, prompt.repositoryID == repositoryID else {
          return .none
        }
        let branches = BranchList(inventory, automatic: prompt.automaticBaseRef)
        prompt.branches = branches
        if branches.names.contains(prompt.suggestedName) {
          prompt.suggestName(excluding: state.takenWorktreeNames(in: repositoryID))
        }
        if prompt.failedCreationID == nil, prompt.baseRefProblem != nil {
          // Only the settings chose it, so the automatic one takes its place.
          prompt.selectedBaseRef = nil
        }
        if prompt.upstreamProblem != nil { prompt.showAdvancedOptions = true }
        if prompt.problem?.field == nil, prompt.baseRefProblem != nil || prompt.upstreamProblem != nil {
          // Says better what went wrong than Git did.
          prompt.problem = nil
        }
        state.worktreeCreationPrompt = prompt
        return .none

      case .worktreeCreationPrompt(.presented(.delegate(.cancel))), .worktreeCreationPrompt(.dismiss):
        // `.dismiss` also follows a creation that already took the parked request; draining is inert then.
        return closePrompt(&state)

      case .worktreeCreationPrompt(.presented(.delegate(.selectRepository(let repositoryID)))):
        guard var prompt = state.worktreeCreationPrompt, let repository = state.repositories[id: repositoryID] else {
          return .none
        }
        // A command-line request follows the person to the repository they picked.
        state.parkedWorktreeRequests[repositoryID] =
          state.parkedWorktreeRequests.removeValue(forKey: prompt.repositoryID)
        prompt.move(to: makePrompt(for: repository, state: state))
        state.worktreeCreationPrompt = prompt
        return .merge(
          .cancel(id: CancelID.worktreePromptValidation),
          loadPromptData(for: repository),
          .send(.worktreeCreationPrompt(.presented(.checkBranch)))
        )

      case .worktreeCreationPrompt(.presented(.delegate(.showWorktree(let branch)))):
        guard let prompt = state.worktreeCreationPrompt else { return .none }
        let name = branch.lowercased()
        let worktree = state.repositories[id: prompt.repositoryID]?.worktrees
          .first { $0.isAttached && $0.name.lowercased() == name }
        if let worktree, !state.isWorktreeArchived(worktree.id) {
          return .concatenate(closePrompt(&state), .send(.selectWorktree(worktree.id, focusTerminal: true)))
        }
        if worktree != nil {
          state.worktreeCreationPrompt?.problem = .init(
            field: .name, message: "The worktree of this branch is archived. Unarchive it to use it.")
        } else if case .checkedOut(let path) = prompt.branchAvailability {
          state.worktreeCreationPrompt?.problem = .init(
            field: .name, message: ExistingBranchReuse.checkedOutMessage(path))
        }
        return .none

      case .worktreeCreationPrompt(
        .presented(
          .delegate(
            .submit(
              let repositoryID,
              let branchName,
              let baseRef,
              let upstream,
              let fetchOrigin,
              let placement,
              let reuseExistingBranch
            )
          )
        )
      ):
        state.worktreeCreationPrompt?.isValidating = true
        return .send(
          .startPromptedWorktreeCreation(
            repositoryID: repositoryID,
            branchName: branchName,
            baseRef: baseRef,
            upstream: upstream,
            fetchOrigin: fetchOrigin,
            placement: placement,
            reuseExistingBranch: reuseExistingBranch
          )
        )

      case .startPromptedWorktreeCreation(
        let repositoryID,
        let branchName,
        let baseRef,
        let upstream,
        let fetchOrigin,
        let placement,
        let reuseExistingBranch
      ):
        guard let repository = state.repositories[id: repositoryID],
          state.removingRepositoryIDs[repositoryID] == nil
        else {
          state.worktreeCreationPrompt?.isValidating = false
          state.worktreeCreationPrompt?.problem = .init(message: "This repository was removed. Pick another one.")
          return .none
        }
        state.worktreeCreationPrompt?.problem = nil
        state.worktreeCreationPrompt?.isValidating = true
        let normalizedBranchName = branchName.lowercased()
        // A suggested name that is taken is replaced after the check below.
        if state.worktreeCreationPrompt?.usesSuggestedName != true,
          let existing = repository.worktrees.first(where: { $0.name.lowercased() == normalizedBranchName })
        {
          state.worktreeCreationPrompt?.isValidating = false
          if existing.isAttached {
            // The sheet says so itself and offers the worktree.
            state.worktreeCreationPrompt?.setBranchAvailability(
              .checkedOut(worktreePath: existing.workingDirectory.path(percentEncoded: false)), for: branchName)
          } else {
            // A detached worktree is named after its folder, not after a branch.
            state.worktreeCreationPrompt?.problem = .init(
              field: .name, message: "A worktree with this name already exists.")
          }
          return .none
        }
        let gitClient = gitClient(for: repository)
        let rootURL = repository.rootURL
        let isRemote = repository.host != nil
        return .run { send in
          let localBranchNames = (try? await gitClient.localBranchNames(rootURL)) ?? []
          var duplicateMessage: String?
          var branchAvailability: GitBranchAvailability?
          if reuseExistingBranch || localBranchNames.contains(normalizedBranchName) {
            branchAvailability = isRemote ? nil : try? await gitClient.branchAvailability(branchName, rootURL)
            duplicateMessage = ExistingBranchReuse.promptMessage(
              branch: branchName, isRemote: isRemote, reuseExistingBranch: reuseExistingBranch,
              availability: branchAvailability)
          }
          await send(
            .promptedWorktreeCreationChecked(
              repositoryID: repositoryID,
              branchName: branchName,
              baseRef: baseRef,
              upstream: upstream,
              fetchOrigin: fetchOrigin,
              placement: placement,
              reuseExistingBranch: reuseExistingBranch,
              duplicateMessage: duplicateMessage,
              branchAvailability: branchAvailability
            )
          )
        }
        .cancellable(id: CancelID.worktreePromptValidation, cancelInFlight: true)

      case .promptedWorktreeCreationChecked(
        let repositoryID,
        let branchName,
        let baseRef,
        // The submitted snapshot is authoritative; a prompt mutation racing the
        // duplicate check must not replace what the user submitted.
        let upstream,
        let fetchOrigin,
        let placement,
        let reuseExistingBranch,
        let duplicateMessage,
        let branchAvailability
      ):
        guard var prompt = state.worktreeCreationPrompt, prompt.repositoryID == repositoryID else {
          return .none
        }
        if let duplicateMessage {
          prompt.isValidating = false
          defer { state.worktreeCreationPrompt = prompt }
          if prompt.usesSuggestedName {
            // The suggestion was made before the branches were known. Nobody typed it, so take another one.
            prompt.suggestName(excluding: state.takenWorktreeNames(in: repositoryID).union([branchName.lowercased()]))
            return .send(.worktreeCreationPrompt(.presented(.createButtonTapped)))
          }
          prompt.setBranchAvailability(branchAvailability, for: branchName)
          // Otherwise the sheet offers the existing branch or its worktree.
          if prompt.step == .create {
            prompt.problem = .init(field: .name, message: duplicateMessage)
          }
          return .none
        }
        // Consume the parked CLI ack id so it threads into this creation and the
        // subsequent success-path dismiss doesn't mistake it for a cancel.
        let parked = state.parkedWorktreeRequests.removeValue(forKey: repositoryID)
        prompt.isRepositoryFixed = false
        let linkQuestion = prompt.linkQuestion
        let failed = state.pendingWorktrees.first { $0.id == prompt.failedCreationID }
        // The row of the failed try becomes the row of this one, unless the repository was changed.
        let retried = failed.flatMap { $0.repositoryID == repositoryID ? $0 : nil }
        let pendingID =
          parked?.pendingID ?? retried?.id ?? WorktreeID("\(WorktreeID.pendingPrefix)\(uuid().uuidString)")
        let dismissFailed: Effect<Action> =
          failed.map { $0.id == pendingID ? .none : .send(.dismissFailedCreation($0.id)) } ?? .none
        let creation = WorktreeCreationPromptFeature.Creation(id: pendingID, name: branchName)
        if prompt.hostAlias != nil {
          // Nothing in the sidebar stands for a remote creation, so the sheet waits for its end.
          prompt.creation = creation
          state.worktreeCreationPrompt = prompt
        } else {
          var draft = prompt
          draft.isValidating = false
          draft.creation = nil
          let pending = PendingWorktree(
            id: pendingID,
            repositoryID: repositoryID,
            progress: WorktreeCreationProgress(stage: .loadingLocalBranches, worktreeName: branchName),
            reusesExistingBranch: reuseExistingBranch,
            draft: draft,
            startedAt: now
          )
          state.setPendingWorktree(pending)
          if prompt.addsAnother {
            prompt.startNext(after: creation, excluding: state.takenWorktreeNames(in: repositoryID))
            state.worktreeCreationPrompt = prompt
          } else {
            state.worktreeCreationPrompt = nil
          }
        }
        return .concatenate(
          dismissFailed,
          .send(
            .createWorktreeInRepository(
              repositoryID: repositoryID,
              nameSource: .explicit(branchName),
              baseRefSource: .explicit(baseRef),
              upstream: upstream,
              fetchOrigin: fetchOrigin,
              placement: placement,
              reuseExistingBranch: reuseExistingBranch,
              pendingID: pendingID,
              background: parked?.background ?? retried?.background ?? false,
              pin: parked?.pin ?? retried?.pinned ?? false,
              linkQuestion: linkQuestion
            )
          )
        )

      case .pendingWorktreeProgressUpdated(let id, let progress):
        // A cancelled random creation picks its name later; keep that name reserved too.
        state.cancelledPendingWorktrees[id]?.progress = progress
        guard state.updatePendingWorktreeProgress(id, progress: progress, now: now) else { return .none }
        Self.syncSidebar(&state)
        return .none

      case .cancelPendingWorktree(let worktreeID):
        return cancelPendingWorktree(worktreeID, state: &state)

      case .createRandomWorktreeSucceeded(
        let worktree,
        let repositoryID,
        let pendingID
      ):
        if let cancelled = state.cancelledPendingWorktrees.removeValue(forKey: pendingID) {
          return deleteCancelledCreation(worktree, keepsBranch: cancelled.reusesExistingBranch)
        }
        if state.worktreeCreationPrompt?.creation?.id == pendingID {
          state.worktreeCreationPrompt?.creation = nil
        }
        // Capture the pending row's cargo (pin intent, background
        // opt-out) BEFORE the pending drops so the bucketed Item reflects it from
        // the first paint after the swap to the real worktree.
        let carried = state.pendingWorktrees.first(where: { $0.id == pendingID })
        if carried == nil {
          // Either the roster-reload transfer already landed the pin
          // on the real id, or the row was pruned and the cargo is lost; log rather
          // than silently stealing focus.
          repositoriesLogger.warning("Pending worktree \(pendingID) vanished before its creation landed.")
        }
        let carriedBackground = carried?.background ?? false
        state.resolvedPendingWorktrees[pendingID] = .init(
          worktreeID: worktree.id,
          repositoryID: repositoryID
        )
        state.removePendingWorktree(pendingID)
        if state.selection == .worktree(pendingID) {
          // History was already recorded when the pending row was
          // selected (real → pending). Treat the swap into the real
          // worktree id as a continuation of that same navigation
          // so the back stack ends with the real id, not the
          // throwaway pending id.
          state.setSingleWorktreeSelection(worktree.id, recordHistory: false)
        }
        state.insertWorktree(worktree, repositoryID: repositoryID)
        state.$sidebar.withLock { sidebar in
          sidebar.placeCreated(worktree: worktree.id, in: repositoryID, isPinned: carried?.pinned == true)
        }
        Self.syncSidebar(&state)
        // Synchronous so the detail body never observes a brief `.idle` window
        // between the real-worktree swap and the setup-script path.
        // Only a `.pending` row runs its setup script.
        if Self.mayRunSetupScript(in: worktree, after: carried?.linkQuestion) {
          state.sidebarItems[id: worktree.id]?.lifecycle = .pending
          state.sidebarItems[id: worktree.id]?.stepSince = carried?.startedAt
        } else {
          state.show(
            .failure(
              "Setup script not run", id: .init("setup", worktree.id), subject: .init(worktree.name),
              detail: "It changed after you allowed the link. Look at it, then run it yourself if you trust it.",
              action: .showWorktree(worktree.id)))
        }
        return .merge(
          carriedBackground
            ? .none
            : .send(.sidebarItems(.element(id: worktree.id, action: .focusTerminalRequested))),
          .send(.reloadRepositories(animated: false)),
          .send(.delegate(.repositoriesChanged(state.repositories))),
          .send(.delegate(.selectedWorktreeChanged(state.worktree(for: state.selectedWorktreeID)))),
          .send(.delegate(.worktreeCreated(worktree)))
        )

      case .createRandomWorktreeFailed(
        _,
        let message,
        let pendingID,
        let previousSelection,
        _
      ):
        let previousSelectedWorktree = state.worktree(for: previousSelection)
        // A cancelled creation failing is the expected outcome, not an error worth reporting.
        let wasCancelled = state.cancelledPendingWorktrees.removeValue(forKey: pendingID) != nil
        let pending = state.pendingWorktrees.first { $0.id == pendingID }
        let keepsRow = pending?.draft != nil
        if keepsRow, var failed = pending {
          // The row stays with what was typed, until it is edited or dismissed. Its page stays open too.
          failed.failure = RowFailure(title: message, since: now)
          failed.progress.failure = message
          state.setPendingWorktree(failed)
          Self.syncSidebar(&state)
        } else {
          state.removePendingWorktree(pendingID)
        }
        // A roster reload can have resolved this pending just before the
        // failure; the failed id must not retarget onto what git left behind.
        state.resolvedPendingWorktrees.removeValue(forKey: pendingID)
        if !keepsRow { state.restoreSelection(previousSelection, pendingID: pendingID) }
        let isInSheet = state.worktreeCreationPrompt?.creation?.id == pendingID
        if isInSheet, state.worktreeCreationPrompt?.hostAlias != nil {
          state.worktreeCreationPrompt?.creation = nil
          state.worktreeCreationPrompt?.isValidating = false
          state.worktreeCreationPrompt?.problem = .init(message: message)
        } else if !wasCancelled {
          if isInSheet { state.worktreeCreationPrompt?.creation?.hasFailed = true }
          state.messages.updateOrAppend(
            SidebarMessage(
              id: Self.creationMessageID(pendingID),
              kind: .failure,
              title: "Worktree not created",
              subject: (pending?.progress.worktreeName).map { SidebarMessage.Subject($0) },
              detail: message,
              action: pending?.draft == nil ? nil : .editCreation(pendingID)
            )
          )
        }
        guard !keepsRow else { return .none }
        let selectedWorktree = state.worktree(for: state.selectedWorktreeID)
        let selectionChanged = state.hasSelectionChanged(
          previousSelectionID: previousSelection,
          previousSelectedWorktree: previousSelectedWorktree,
          selectedWorktreeID: state.selectedWorktreeID,
          selectedWorktree: selectedWorktree,
        )
        return selectionChanged ? .send(.delegate(.selectedWorktreeChanged(selectedWorktree))) : .none

      case .worktreeCreationSettled(let id):
        // The end of a remote creation; a failed one is no longer in the sheet by now.
        if let prompt = state.worktreeCreationPrompt, prompt.hostAlias != nil, prompt.creation?.id == id {
          guard prompt.addsAnother else { return closePrompt(&state) }
          let taken = state.takenWorktreeNames(in: prompt.repositoryID).union([prompt.resolvedBranchName])
          state.worktreeCreationPrompt?.startNext(after: nil, excluding: taken)
          return .none
        }
        guard state.sidebarItems[id: id]?.lifecycle == .pending else { return .none }
        return .send(.sidebarItems(.element(id: id, action: .lifecycleChanged(.idle))))

      case .reopenFailedCreation(let id):
        return reopenFailedCreation(id, state: &state)

      case .dismissFailedCreation(let id):
        guard state.pendingWorktree(for: id)?.failure != nil else { return .none }
        return cancelPendingWorktree(id, state: &state)

      default:
        return .none
      }
    }
  }

  /// `createWorktreeInRepository` is the single heaviest action arm; it lives in its own reducer
  /// so `body` stays under the Swift type-checker's complexity limit.
  var worktreeCreateInRepoReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .createWorktreeInRepository(
        let repositoryID,
        let nameSource,
        let baseRefSource,
        let upstream,
        let fetchOrigin,
        let placement,
        let reuseExistingBranch,
        let providedPendingID,
        let background,
        let pin,
        let linkQuestion
      ):
        guard let repository = state.repositories[id: repositoryID] else {
          state.show(
            .failure(
              "Unable to create worktree",
              detail: "Unable to resolve a repository for the new worktree."
            ))
          return .none
        }
        // Guard against folder-kind entries arriving here via deeplink / palette paths that bypass
        // `.createRandomWorktreeInRepository`.
        if !repository.isGitRepository {
          state.show(
            .failure(
              "Unable to create worktree",
              detail: "Worktrees are only supported for git repositories."
            ))
          return .none
        }
        // Honor a deeplink-supplied pending id so a CLI completion ack can
        // correlate this exact creation through to its success / failure.
        let pendingID = providedPendingID ?? WorktreeID("\(WorktreeID.pendingPrefix)\(uuid().uuidString)")
        // Read anew, as the question of a link that creates a worktree shows them.
        let repositorySettings = RepositorySettingsKey(rootURL: repository.rootURL, host: repository.host)
          .currentSettings()
        let baseRef = if case .explicit(let ref) = baseRefSource { ref } else { repositorySettings.worktreeBaseRef }
        if let problem = Self.requestProblem(name: nameSource, refs: [baseRef, upstream.deeplinkValue]) {
          return .send(
            .createRandomWorktreeFailed(
              title: "Unable to create worktree", message: problem, pendingID: pendingID,
              previousSelection: state.selectedWorktreeID, repositoryID: repositoryID))
        }
        // Remote repos create worktrees over ssh via `git worktree add`, then
        // reload to re-list. This bypasses the local pending/stream flow below
        // (so `pin` has no pending row to ride on and is ignored), but honors
        // the same name + base-ref choices from the prompt.
        if repository.host != nil {
          let selection = state.selectedWorktreeID
          return .concatenate(
            remoteCreateWorktree(
              repository: repository,
              nameSource: nameSource,
              baseRefSource: baseRefSource,
              upstream: upstream,
              fetchOrigin: fetchOrigin,
              placement: placement
            ) {
              .createRandomWorktreeFailed(
                title: $0, message: $1, pendingID: pendingID, previousSelection: selection, repositoryID: repositoryID)
            },
            .send(.worktreeCreationSettled(pendingID))
          )
        }
        if state.removingRepositoryIDs[repository.id] != nil {
          state.show(
            .failure(
              "Unable to create worktree",
              detail: "This repository is being removed."
            ))
          return .none
        }
        let previousSelection = state.selectedWorktreeID
        @Shared(.settingsFile) var settingsFile
        let globalDefaultWorktreeBaseDirectoryPath = settingsFile.global.defaultWorktreeBaseDirectoryPath
        let worktreeBaseDirectory = SupacodePaths.worktreeBaseDirectory(
          for: repository.rootURL,
          globalDefaultPath: globalDefaultWorktreeBaseDirectoryPath,
          repositoryOverridePath: repositorySettings.worktreeBaseDirectoryPath
        )
        let selectedBaseRef = repositorySettings.worktreeBaseRef
        let globalSettings = settingsFile.global
        let copyIgnoredOnWorktreeCreate =
          repositorySettings.copyIgnoredOnWorktreeCreate ?? globalSettings.copyIgnoredOnWorktreeCreate
        let copyUntrackedOnWorktreeCreate =
          repositorySettings.copyUntrackedOnWorktreeCreate ?? globalSettings.copyUntrackedOnWorktreeCreate
        let initialWorktreeName: String? = if case .explicit(let name) = nameSource { name } else { nil }
        // The prompt left a row under this id, with what was typed.
        let draft = state.pendingWorktree(for: pendingID)?.draft
        state.setPendingWorktree(
          PendingWorktree(
            id: pendingID,
            repositoryID: repository.id,
            progress: WorktreeCreationProgress(stage: .loadingLocalBranches, worktreeName: initialWorktreeName),
            background: background,
            pinned: pin,
            reusesExistingBranch: reuseExistingBranch,
            draft: draft,
            linkQuestion: linkQuestion,
            startedAt: now
          )
        )
        Self.syncSidebar(&state)
        if !background {
          state.setSingleWorktreeSelection(pendingID)
        }
        // A sibling creation's branch may not exist yet, but `wt` would hand its worktree back to us.
        let existingNames = state.takenWorktreeNames(in: repository.id, except: pendingID)
        let createWorktreeStream = gitClient.createWorktreeStream
        let isValidBranchName = gitClient.isValidBranchName
        return .run { send in
          var didStartCreation = false
          var progress = WorktreeCreationProgress(
            stage: .loadingLocalBranches,
            worktreeName: initialWorktreeName
          )
          var progressUpdateThrottle = WorktreeCreationProgressUpdateThrottle(
            stride: worktreeCreationProgressUpdateStride
          )
          do {
            await send(
              .pendingWorktreeProgressUpdated(
                id: pendingID,
                progress: progress
              )
            )
            let branchNames = try await gitClient.localBranchNames(repository.rootURL)
            let existing = existingNames.union(branchNames)
            let name: String
            switch nameSource {
            case .random:
              progress.stage = .choosingWorktreeName
              await send(
                .pendingWorktreeProgressUpdated(
                  id: pendingID,
                  progress: progress
                )
              )
              let generatedName = await MainActor.run {
                WorktreeNameGenerator.nextName(excluding: existing)
              }
              guard let generatedName else {
                let message =
                  "All default adjective-animal names are already in use. "
                  + "Delete a worktree or rename a branch, then try again."
                await send(
                  .createRandomWorktreeFailed(
                    title: "No available worktree names",
                    message: message,
                    pendingID: pendingID,
                    previousSelection: previousSelection,
                    repositoryID: repository.id
                  )
                )
                return
              }
              name = generatedName
            case .explicit(let explicitName):
              let trimmed = explicitName.trimmingCharacters(in: .whitespacesAndNewlines)
              guard !trimmed.isEmpty else {
                await send(
                  .createRandomWorktreeFailed(
                    title: "Branch name required",
                    message: "Enter a branch name to create a worktree.",
                    pendingID: pendingID,
                    previousSelection: previousSelection,
                    repositoryID: repository.id
                  )
                )
                return
              }
              guard await isValidBranchName(trimmed, repository.rootURL) else {
                await send(
                  .createRandomWorktreeFailed(
                    title: "Branch name invalid",
                    message: "Enter a valid git branch name and try again.",
                    pendingID: pendingID,
                    previousSelection: previousSelection,
                    repositoryID: repository.id
                  )
                )
                return
              }
              guard reuseExistingBranch || !existing.contains(trimmed.lowercased()) else {
                await send(
                  .createRandomWorktreeFailed(
                    title: "Branch name already exists",
                    message: "Choose a different branch name and try again.",
                    pendingID: pendingID,
                    previousSelection: previousSelection,
                    repositoryID: repository.id
                  )
                )
                return
              }
              name = trimmed
            }
            // Validate the name leaf here too: the prompt guards it, but the
            // CLI / deeplink entry points reach this path without that check.
            if let nameError = WorktreePlacementOverride.nameValidationError(placement?.name) {
              await send(
                .createRandomWorktreeFailed(
                  title: "Worktree name invalid",
                  message: nameError,
                  pendingID: pendingID,
                  previousSelection: previousSelection,
                  repositoryID: repository.id
                )
              )
              return
            }
            var worktreeDirectoryURL = SupacodePaths.resolvedWorktreeDirectory(
              defaultBaseDirectory: worktreeBaseDirectory,
              repositoryRootURL: repository.rootURL,
              nameOverride: placement?.name,
              pathOverride: placement?.path,
              branchName: name
            )
            func refuse(_ refusal: ExistingBranchReuse.Refusal) async {
              await send(
                .createRandomWorktreeFailed(
                  title: refusal.title,
                  message: refusal.message,
                  pendingID: pendingID,
                  previousSelection: previousSelection,
                  repositoryID: repository.id
                )
              )
            }
            let folder =
              worktreeDirectoryURL
              ?? worktreeBaseDirectory.standardizedFileURL.appending(path: name, directoryHint: .isDirectory)
            var refusal = ExistingBranchReuse.folderRefusal(folder)
            if reuseExistingBranch {
              // `wt` checks out an existing branch only at an explicit path.
              worktreeDirectoryURL = folder
              refusal = ExistingBranchReuse.refusal(
                branch: name,
                availability: try await gitClient.branchAvailability(name, repository.rootURL),
                isNameInUse: existingNames.contains(name.lowercased()),
                folder: folder
              )
            }
            if let refusal {
              await refuse(refusal)
              return
            }
            // A reused branch keeps its commit and upstream. Naming it as the base makes `wt` fail,
            // rather than create a new branch, when it is deleted in the meantime.
            let baseRefSource: WorktreeCreationBaseRefSource =
              reuseExistingBranch ? .explicit("refs/heads/\(name)") : baseRefSource
            let upstream: WorktreeUpstreamPreference = reuseExistingBranch ? .automatic : upstream
            let fetchOrigin = fetchOrigin && !reuseExistingBranch
            progress.worktreeName = name
            progress.stage = .checkingRepositoryMode
            await send(
              .pendingWorktreeProgressUpdated(
                id: pendingID,
                progress: progress
              )
            )
            let isBareRepository = (try? await gitClient.isBareRepository(repository.rootURL)) ?? false
            let copyIgnored = isBareRepository ? false : copyIgnoredOnWorktreeCreate
            let copyUntracked = isBareRepository ? false : copyUntrackedOnWorktreeCreate
            progress.stage = .resolvingBaseReference
            await send(
              .pendingWorktreeProgressUpdated(
                id: pendingID,
                progress: progress
              )
            )
            let resolvedBaseRef: String
            switch baseRefSource {
            case .repositorySetting:
              if (selectedBaseRef ?? "").isEmpty {
                resolvedBaseRef = await gitClient.automaticWorktreeBaseRef(repository.rootURL) ?? ""
              } else {
                resolvedBaseRef = selectedBaseRef ?? ""
              }
            case .explicit(let explicitBaseRef):
              if let explicitBaseRef, !explicitBaseRef.isEmpty {
                resolvedBaseRef = explicitBaseRef
              } else {
                resolvedBaseRef = await gitClient.automaticWorktreeBaseRef(repository.rootURL) ?? ""
              }
            }
            progress.baseRef = reuseExistingBranch ? name : resolvedBaseRef
            if fetchOrigin {
              let remotes: [String]
              do {
                remotes = try await gitClient.remoteNames(repository.rootURL)
              } catch {
                let repoPath = repository.rootURL.path(percentEncoded: false)
                repositoriesLogger.warning(
                  "git remote listing failed for \(repoPath): \(error.localizedDescription)"
                )
                remotes = []
              }
              let matchedRemote = resolvedBaseRef.matchingRemote(from: remotes)
              if let matchedRemote {
                progress.fetchRemoteName = matchedRemote
                progress.stage = .fetchingOrigin
                await send(
                  .pendingWorktreeProgressUpdated(
                    id: pendingID,
                    progress: progress
                  )
                )
                do {
                  try await gitClient.fetchRemote(matchedRemote, repository.rootURL)
                } catch {
                  repositoriesLogger.warning(
                    "git fetch \(matchedRemote) failed for \(repository.rootURL.path(percentEncoded: false)): \(error)"
                  )
                  progress.appendOutputLine(
                    "Fetch failed: \(error.localizedDescription)",
                    maxLines: worktreeCreationProgressLineLimit
                  )
                  await send(
                    .pendingWorktreeProgressUpdated(id: pendingID, progress: progress)
                  )
                }
              } else {
                repositoriesLogger.debug(
                  "Skipping fetch: no matching remote for base ref '\(resolvedBaseRef)'"
                )
              }
            }
            // A dead or unverifiable upstream fails here, before `git worktree
            // add` creates anything, so there is nothing to clean up yet.
            if case .branch(let upstreamRef) = upstream {
              func failCreation(title: String, message: String) async {
                await send(
                  .createRandomWorktreeFailed(
                    title: title,
                    message: message,
                    pendingID: pendingID,
                    previousSelection: previousSelection,
                    repositoryID: repository.id
                  )
                )
              }
              do {
                guard try await gitClient.upstreamBranchExists(upstreamRef, repository.rootURL) else {
                  await failCreation(
                    title: "Upstream branch not found",
                    message: "'\(upstreamRef)' isn't a local or remote-tracking branch in this repository."
                  )
                  return
                }
              } catch {
                await failCreation(title: "Unable to create worktree", message: error.localizedDescription)
                return
              }
            }
            // Resolve the layered `supaignore` filter. On effective patterns,
            // Supacode copies the surviving ignored / untracked files itself
            // (after `wt` creates the worktree); on a read failure it copies
            // nothing rather than let `wt` copy everything unfiltered.
            let supaignoreResolution =
              (copyIgnored || copyUntracked)
              ? await gitClient.resolveSupaignore(
                repository.rootURL,
                resolvedBaseRef,
                SupacodePaths.configBaseDirectory
                  .appending(path: SupaignoreMerge.fileName, directoryHint: .notDirectory),
                worktreeBaseDirectory
                  .appending(path: SupaignoreMerge.fileName, directoryHint: .notDirectory)
              )
              : .absent
            let supaignoreActive = supaignoreResolution.governsCopy
            var supaignoreCopyPlan: WorktreeCopyPlan?
            var supaignorePlanFailure: String?
            switch supaignoreResolution {
            case .absent:
              break
            case .failed(let reason):
              supaignorePlanFailure = "The filtered file copy was skipped: \(reason)"
            case .resolved(let patterns):
              do {
                supaignoreCopyPlan = try await gitClient.worktreeCopyPlan(
                  repository.rootURL, copyIgnored, copyUntracked, patterns.value)
              } catch {
                // Copy nothing rather than fall back to wt's unfiltered copy so
                // the excluded files never leak, but surface it rather than
                // silently reporting zero files.
                repositoriesLogger.error(
                  "supaignore copy plan failed for "
                    + "\(repository.rootURL.path(percentEncoded: false)): \(error.localizedDescription)"
                )
                supaignorePlanFailure =
                  "The filtered file copy was skipped: \(error.localizedDescription)"
              }
            }
            // When supaignore drives the copy, `wt` must not copy anything.
            let wtCopyIgnored = copyIgnored && !supaignoreActive
            let wtCopyUntracked = copyUntracked && !supaignoreActive
            progress.copyIgnored = copyIgnored
            progress.copyUntracked = copyUntracked
            if supaignoreActive {
              // Counts reflect only the files that survive filtering.
              progress.ignoredFilesToCopyCount = supaignoreCopyPlan?.ignored.count ?? 0
              progress.untrackedFilesToCopyCount = supaignoreCopyPlan?.untracked.count ?? 0
            } else {
              progress.ignoredFilesToCopyCount =
                copyIgnored ? ((try? await gitClient.ignoredFileCount(repository.rootURL)) ?? 0) : 0
              progress.untrackedFilesToCopyCount =
                copyUntracked ? ((try? await gitClient.untrackedFileCount(repository.rootURL)) ?? 0) : 0
            }
            progress.stage = .creatingWorktree
            var commandText = worktreeCreateCommand(
              baseDirectoryURL: worktreeBaseDirectory,
              name: name,
              copyFiles: (ignored: wtCopyIgnored, untracked: wtCopyUntracked),
              baseRef: resolvedBaseRef,
              upstream: upstream,
              directoryOverride: worktreeDirectoryURL
            )
            // Only claim a copy when one will actually happen (a resolved plan,
            // not a resolution failure).
            if supaignoreActive, supaignorePlanFailure == nil {
              commandText += "\n# supaignore filter active: Supacode copies the surviving files"
            }
            progress.commandText = commandText
            await send(
              .pendingWorktreeProgressUpdated(
                id: pendingID,
                progress: progress
              )
            )
            didStartCreation = true
            let stream = createWorktreeStream(
              name,
              repository.rootURL,
              worktreeBaseDirectory,
              wtCopyIgnored,
              wtCopyUntracked,
              resolvedBaseRef,
              worktreeDirectoryURL
            )
            var didCheckOutBranch = false
            for try await event in stream {
              switch event {
              case .outputLine(let outputLine):
                let line = outputLine.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if ExistingBranchReuse.isCheckoutAnnouncement(line, branch: name) {
                  didCheckOutBranch = true
                }
                guard !line.isEmpty else {
                  continue
                }
                progress.appendOutputLine(line, maxLines: worktreeCreationProgressLineLimit)
                if progressUpdateThrottle.recordLine() {
                  await send(
                    .pendingWorktreeProgressUpdated(
                      id: pendingID,
                      progress: progress
                    )
                  )
                }
              case .finished(let newWorktree):
                if didCheckOutBranch != reuseExistingBranch {
                  // Somebody else took the branch, or made one of this name, since the checks above.
                  await refuse(
                    ExistingBranchReuse.checkedOutRefusal(
                      worktreePath: newWorktree.workingDirectory.path(percentEncoded: false)))
                  await send(.reloadRepositories(animated: true))
                  return
                }
                // Perform the supaignore-filtered copy now that `wt` created the
                // worktree. A copy (or earlier plan) failure is non-fatal (the
                // worktree exists), so it surfaces as a message, never a failed
                // creation.
                var copyFailureMessage: String? = supaignorePlanFailure
                if supaignoreActive, let plan = supaignoreCopyPlan, !plan.isEmpty {
                  progress.appendOutputLine(
                    "Copying \(plan.ignored.count + plan.untracked.count) filtered files",
                    maxLines: worktreeCreationProgressLineLimit
                  )
                  await send(.pendingWorktreeProgressUpdated(id: pendingID, progress: progress))
                  let outcome = await gitClient.copyWorktreeArtifacts(
                    plan, repository.rootURL, newWorktree.workingDirectory)
                  if outcome.failed > 0 {
                    copyFailureMessage =
                      "\(outcome.failed) file(s) could not be copied. \(outcome.firstErrorDescription ?? "")"
                      .trimmingCharacters(in: .whitespaces)
                  }
                }
                // The worktree exists either way; a failed tracking update
                // surfaces as a message instead of failing the creation.
                var upstreamFailureMessage: String?
                do {
                  switch upstream {
                  case .automatic:
                    break
                  case .unset:
                    try await gitClient.unsetUpstreamBranch(name, repository.rootURL)
                  case .branch(let upstreamRef):
                    try await gitClient.setUpstreamBranch(name, upstreamRef, repository.rootURL)
                  }
                } catch {
                  upstreamFailureMessage = error.localizedDescription
                }
                if progressUpdateThrottle.flush() {
                  await send(
                    .pendingWorktreeProgressUpdated(
                      id: pendingID,
                      progress: progress
                    )
                  )
                }
                await send(
                  .createRandomWorktreeSucceeded(
                    newWorktree,
                    repositoryID: repository.id,
                    pendingID: pendingID
                  )
                )
                // One message for both, as they share its place.
                let warnings = [copyFailureMessage, upstreamFailureMessage].compactMap(\.self)
                if !warnings.isEmpty {
                  let title =
                    if upstreamFailureMessage == nil {
                      "Worktree created, some files not copied"
                    } else if copyFailureMessage == nil {
                      "Worktree created, upstream not updated"
                    } else {
                      "Worktree created with warnings"
                    }
                  await send(
                    .showMessage(
                      SidebarMessage(
                        id: Self.creationMessageID(newWorktree.id),
                        kind: .failure,
                        title: title,
                        detail: warnings.joined(separator: "\n\n"),
                        action: .showWorktree(newWorktree.id)
                      )
                    )
                  )
                }
                return
              }
            }
            throw GitClientError.commandFailed(
              command: "wt sw",
              message: "Worktree creation finished without a result."
            )
          } catch {
            if progressUpdateThrottle.flush() {
              await send(
                .pendingWorktreeProgressUpdated(
                  id: pendingID,
                  progress: progress
                )
              )
            }
            let leftoverNotice =
              "\n\nSupacode didn't remove anything. Git may have left a branch or worktree behind. "
              + "Check the sidebar before trying again."
            await send(
              .createRandomWorktreeFailed(
                title: "Unable to create worktree",
                message: error.localizedDescription + (didStartCreation ? leftoverNotice : ""),
                pendingID: pendingID,
                previousSelection: previousSelection,
                repositoryID: repository.id
              )
            )
            if didStartCreation {
              await send(.reloadRepositories(animated: true))
            }
          }
        }
      default:
        return .none
      }
    }
  }

  /// One message per creation, so that a new try replaces it. Once it is made, `worktreeID` is its real one.
  nonisolated static func creationMessageID(_ worktreeID: Worktree.ID) -> SidebarMessage.ID {
    .init("create", worktreeID)
  }

  /// Whether the script is still the one the link's question showed. Without a question the person asked themselves.
  private static func mayRunSetupScript(in worktree: Worktree, after question: DeeplinkQuestion?) -> Bool {
    guard let question, let script = worktree.currentScript(\.setupScript) else { return true }
    return question.command == DeeplinkQuestion.visible(script)
  }

  /// The one check of what the sheet, the command line or a link asks for, before any git runs.
  private static func requestProblem(name: WorktreeCreationNameSource, refs: [String?]) -> String? {
    if case .explicit(let name) = name,
      let problem = BranchNameRules.problemWhenDone(in: name.trimmingCharacters(in: .whitespacesAndNewlines))
    {
      return problem
    }
    // Git would read it as an option.
    return refs.compactMap(\.self).first { $0.hasPrefix("-") }.map { "“\($0)” is not a branch." }
  }

  private func makePrompt(for repository: Repository, state: State) -> WorktreeCreationPromptFeature.State {
    @Shared(.settingsFile) var settingsFile
    let repositorySettings = RepositorySettingsKey(rootURL: repository.rootURL, host: repository.host)
      .currentSettings()
    let defaultFolder = SupacodePaths.worktreeBaseDirectory(
      for: repository.rootURL,
      globalDefaultPath: settingsFile.global.defaultWorktreeBaseDirectoryPath,
      repositoryOverridePath: repositorySettings.worktreeBaseDirectoryPath
    )
    var prompt = WorktreeCreationPromptFeature.State(
      repositoryID: repository.id,
      repositoryRootURL: repository.rootURL,
      repositoryName: state.worktreeCreationTitle(of: repository),
      hostAlias: repository.host?.alias,
      repositories: state.worktreeCreationChoices,
      branchName: state.parkedWorktreeRequests[repository.id]?.branchName ?? "",
      selectedBaseRef: repositorySettings.worktreeBaseRef,
      // Seed a parked CLI / deeplink upstream so the flag survives the prompt.
      selectedUpstream: state.parkedWorktreeRequests[repository.id]?.upstream ?? .automatic,
      fetchOrigin: settingsFile.global.fetchOriginBeforeWorktreeCreation,
      defaultWorktreeBaseDirectory: repository.host == nil ? defaultFolder.path(percentEncoded: false) : ""
    )
    // The caller waits for a worktree in this repository.
    prompt.isRepositoryFixed = state.parkedWorktreeRequests[repository.id]?.pendingID != nil
    prompt.suggestName(excluding: state.takenWorktreeNames(in: repository.id))
    return prompt
  }

  /// Loads what the open prompt can do without: first the automatic base, then all branches. A remote
  /// repository answers over ssh.
  private func loadPromptData(for repository: Repository) -> Effect<Action> {
    let gitClient = gitClient(for: repository)
    let rootURL = repository.rootURL
    return .run { [repositoryID = repository.id, host = repository.host] send in
      let automaticBaseRef = await gitClient.automaticWorktreeBaseRef(rootURL) ?? "HEAD"
      guard !Task.isCancelled else { return }
      let remoteNames = (try? await gitClient.remoteNames(rootURL)) ?? []
      guard !Task.isCancelled else { return }
      await send(
        .promptedWorktreeCreationDataLoaded(
          repositoryID: repositoryID,
          automaticBaseRef: automaticBaseRef,
          remoteNames: remoteNames
        )
      )
      let inventory = (try? await gitClient.branchInventory(rootURL, remoteNames)) ?? GitBranchInventory()
      guard !Task.isCancelled else { return }
      await send(.promptedWorktreeBranchesLoaded(repositoryID: repositoryID, inventory: inventory))
      guard let host,
        let folder = try? await Self.remoteWorktreeParentDirectory(host: host, repoRoot: rootURL, placementPath: nil)
      else { return }
      await send(.worktreeCreationPrompt(.presented(.parentFolderLoaded(folder.path(percentEncoded: false)))))
    }
    .cancellable(id: CancelID.worktreePromptLoad, cancelInFlight: true)
  }

  /// Closes the prompt; a request still parked was backed out of.
  private func closePrompt(_ state: inout State) -> Effect<Action> {
    var effects: [Effect<Action>] = [
      .cancel(id: CancelID.worktreePromptLoad),
      .cancel(id: CancelID.worktreePromptValidation),
    ]
    if let repositoryID = state.worktreeCreationPrompt?.repositoryID {
      effects.append(Self.drainParkedRequest(repositoryID, state: &state))
    }
    state.worktreeCreationPrompt = nil
    return .merge(effects)
  }

  private func reopenFailedCreation(_ id: Worktree.ID, state: inout State) -> Effect<Action> {
    guard state.worktreeCreationPrompt == nil else { return .none }
    guard let pending = state.pendingWorktree(for: id), let failure = pending.failure, var prompt = pending.draft,
      let repository = state.repositories[id: pending.repositoryID]
    else {
      // Git had made the worktree after all, and it took the place of the failed row.
      guard let made = state.resolvedPendingWorktrees[id] else { return .none }
      return .send(.selectWorktree(made.worktreeID, focusTerminal: true))
    }
    prompt.failedCreationID = id
    prompt.problem = .init(message: failure.title)
    prompt.repositories = state.worktreeCreationChoices
    prompt.branches = nil
    state.worktreeCreationPrompt = prompt
    state.messages.remove(id: Self.creationMessageID(id))
    return loadPromptData(for: repository)
  }

  /// Drains any parked request for `repositoryID`, cancelling its CLI ack when one
  /// was parked. Inert for a request that carried only a focus intent.
  private static func drainParkedRequest(
    _ repositoryID: Repository.ID,
    state: inout State
  ) -> Effect<Action> {
    guard let pendingID = state.parkedWorktreeRequests.removeValue(forKey: repositoryID)?.pendingID
    else { return .none }
    return .send(.cliWorktreeAckCancelled(pendingID: pendingID))
  }

  /// Cancelled mid-flight but the add ran to completion: delete the
  /// materialized worktree (and its branch, unless that was reused) instead of adopting it.
  private func deleteCancelledCreation(_ worktree: Worktree, keepsBranch: Bool) -> Effect<Action> {
    let cleanupClient = gitClient(for: worktree)
    return .run { send in
      do {
        // A reused branch stays, so its own commits are no reason to keep the worktree.
        let losesCommits = keepsBranch ? false : try await cleanupClient.branchHasOwnCommits(worktree)
        guard !losesCommits else {
          await send(
            .showMessage(
              .failure(
                "Cancelled worktree kept", id: .init("clean up", worktree.id),
                detail: "\(worktree.name) already has its own commits. Delete it in the sidebar if you don't need them."
              ))
          )
          await send(.reloadRepositories(animated: false))
          return
        }
        // It can have been opened from the sidebar since. Its commits were checked above.
        let order = DeletionOrder(worktree: worktree, deletesBranch: false, isAutomatic: true)
        if case .unsavedWork(let work) = try await cleanupClient.deletionVerdict(order) {
          await send(
            .showMessage(
              .failure(
                "Cancelled worktree kept", id: .init("clean up", worktree.id), subject: .init(worktree.name),
                detail: "\(DeletionDetails.whyKept(work)). Delete it in the sidebar if you don't need it."
              ))
          )
          await send(.reloadRepositories(animated: false))
          return
        }
        _ = try await cleanupClient.removeWorktree(worktree, !keepsBranch)
      } catch {
        repositoriesLogger.error("Cancelled worktree \(worktree.name) survived cleanup: \(error.localizedDescription)")
        await send(
          .showMessage(
            .failure(
              "Unable to clean up cancelled worktree", id: .init("clean up", worktree.id),
              detail: error.localizedDescription
            ))
        )
      }
      await send(.reloadRepositories(animated: false))
    }
  }

  /// Drops a still-creating row now and flags the id so the creation's
  /// terminal action cleans up instead of adopting the result. Extracted from
  /// `body` to stay under the type-checker's complexity limit.
  func cancelPendingWorktree(
    _ worktreeID: Worktree.ID,
    state: inout State
  ) -> Effect<Action> {
    guard let pending = state.pendingWorktrees.first(where: { $0.id == worktreeID }) else {
      // Double-cancels are benign; anything else means a stale snapshot
      // dispatched after the creation settled, which must not turn into a
      // silent intent drop.
      if state.cancelledPendingWorktrees[worktreeID] == nil {
        repositoriesLogger.warning(
          "Ignoring cancel for unresolvable pending worktree \(worktreeID); the creation may have finished."
        )
      }
      return .none
    }
    // The git work may be past the point of no return; flag the id so the
    // creation's terminal action cleans up instead of adopting the result.
    // A failed one had its terminal action already.
    if pending.failure == nil { state.cancelledPendingWorktrees[worktreeID] = pending }
    state.messages.remove(id: Self.creationMessageID(worktreeID))
    let previousSelection = state.selectedWorktreeID
    let previousSelectedWorktree = state.worktree(for: previousSelection)
    withAnimation(.easeOut(duration: 0.2)) {
      // Reset the leaf synchronously so the same-tick reconcile drops it
      // instead of carrying it forward as an in-flight row.
      state.resetRowLifecycleSyncBeforeReconcile(itemID: worktreeID)
      state.removePendingWorktree(worktreeID)
      if state.selection == .worktree(worktreeID) {
        let nextWorktreeID = state.firstAvailableWorktreeID(in: pending.repositoryID)
        state.setSingleWorktreeSelection(nextWorktreeID, recordHistory: false)
        // Mirror `restoreSelection`: the pending selection pushed this entry,
        // so restoring to it must not leave a self-referential top.
        if let nextWorktreeID, state.worktreeHistoryBackStack.last == nextWorktreeID {
          state.worktreeHistoryBackStack.removeLast()
        }
      }
      Self.syncSidebar(&state)
    }
    let selectedWorktree = state.worktree(for: state.selectedWorktreeID)
    let selectionChanged = state.hasSelectionChanged(
      previousSelectionID: previousSelection,
      previousSelectedWorktree: previousSelectedWorktree,
      selectedWorktreeID: state.selectedWorktreeID,
      selectedWorktree: selectedWorktree,
    )
    return .merge(
      .send(.cliWorktreeAckCancelled(pendingID: worktreeID)),
      selectionChanged
        ? .send(.delegate(.selectedWorktreeChanged(selectedWorktree)))
        : .none
    )
  }
}

extension RepositoriesFeature.State {
  /// Where New Worktree starts; `nil` when it cannot say which repository is meant.
  var newWorktreeRepositoryID: Repository.ID? {
    if let repository = repositoryForWorktreeCreation { return repository.id }
    @Shared(.settingsFile) var settingsFile
    // The sheet lets the person pick the repository, so any will do to open it.
    return settingsFile.global.promptForWorktreeCreation ? worktreeCreationRepositories.first?.id : nil
  }

  private var worktreeCreationRepositories: [Repository] {
    orderedRepositoryIDs().compactMap { repositories[id: $0] }
      .filter { $0.isGitRepository && removingRepositoryIDs[$0.id] == nil }
  }

  /// What the New Worktree sheet offers, in sidebar order.
  fileprivate var worktreeCreationChoices: [WorktreeCreationPromptFeature.RepositoryChoice] {
    worktreeCreationRepositories.map { .init(id: $0.id, title: worktreeCreationTitle(of: $0)) }
  }

  fileprivate func worktreeCreationTitle(of repository: Repository) -> String {
    let name = Repository.sidebarDisplayName(custom: sidebar.customTitle(for: repository), fallback: repository.name)
    return repository.host.map { "\(name) on \($0.alias)" } ?? name
  }

  /// Names in lower case that worktrees have or creations are about to take.
  fileprivate func takenWorktreeNames(
    in repositoryID: Repository.ID, except pendingID: Worktree.ID? = nil
  ) -> Set<String> {
    let creations = (pendingWorktrees + cancelledPendingWorktrees.values)
      .filter { $0.repositoryID == repositoryID && $0.id != pendingID && $0.failure == nil }
      .compactMap(\.progress.worktreeName)
    let worktrees = repositories[id: repositoryID]?.worktrees.map(\.name) ?? []
    return Set((worktrees + creations).map { $0.lowercased() })
  }

  /// Adds the row, or replaces the one with the same id in its place.
  fileprivate mutating func setPendingWorktree(_ pending: PendingWorktree) {
    if let index = pendingWorktrees.firstIndex(where: { $0.id == pending.id }) {
      pendingWorktrees[index] = pending
    } else {
      pendingWorktrees.append(pending)
    }
  }
}

// swiftlint:disable:next function_parameter_count
private nonisolated func worktreeCreateCommand(
  baseDirectoryURL: URL,
  name: String,
  copyFiles: (ignored: Bool, untracked: Bool),
  baseRef: String,
  upstream: WorktreeUpstreamPreference,
  directoryOverride: URL?
) -> String {
  let baseDir = baseDirectoryURL.path(percentEncoded: false)
  var parts = ["wt", "--base-dir", baseDir, "sw"]
  if copyFiles.ignored {
    parts.append("--copy-ignored")
  }
  if copyFiles.untracked {
    parts.append("--copy-untracked")
  }
  if !baseRef.isEmpty {
    parts.append("--from")
    parts.append(baseRef)
  }
  if let directoryOverride {
    parts.append("--path")
    parts.append(directoryOverride.path(percentEncoded: false))
  }
  if copyFiles.ignored || copyFiles.untracked {
    parts.append("--verbose")
  }
  parts.append(name)
  switch upstream {
  case .automatic:
    break
  case .unset:
    parts.append(contentsOf: ["&&", "git", "branch", "--unset-upstream", name])
  case .branch(let ref):
    parts.append(contentsOf: ["&&", "git", "branch", "--set-upstream-to", ref, name])
  }
  return parts.map(shellQuote).joined(separator: " ")
}

private nonisolated func shellQuote(_ value: String) -> String {
  let needsQuoting = value.contains { character in
    character.isWhitespace || character == "\"" || character == "'" || character == "\\"
  }
  guard needsQuoting else {
    return value
  }
  return "'\(value.replacing("'", with: "'\"'\"'"))'"
}
