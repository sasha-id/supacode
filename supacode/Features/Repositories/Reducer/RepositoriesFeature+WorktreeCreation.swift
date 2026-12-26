import ComposableArchitecture
import Foundation
import OrderedCollections
import SupacodeSettingsShared
import SwiftUI

private nonisolated let worktreeCreationProgressLineLimit = 200
private nonisolated let worktreeCreationProgressUpdateStride = 20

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
        guard let repository = state.repositoryForWorktreeCreation else {
          let message: String
          if state.repositories.isEmpty {
            message = "Open a repository to create a worktree."
          } else if state.selectedWorktreeID == nil && state.repositories.count > 1 {
            message = "Select a worktree to choose which repository to use."
          } else {
            message = "Unable to resolve a repository for the new worktree."
          }
          state.alert = messageAlert(title: "Unable to create worktree", message: message)
          return .none
        }
        return .send(.createRandomWorktreeInRepository(repository.id))

      case .createRandomWorktreeInRepository(
        let repositoryID, let branchName, let upstream, let pendingID, let background, let pin):
        // Drain a parked CLI ack when a guard rejects, so it can't only time out.
        let cancelAck: Effect<Action> =
          pendingID.map { .send(.cliWorktreeAckCancelled(pendingID: $0)) } ?? .none
        guard let repository = state.repositories[id: repositoryID] else {
          state.alert = messageAlert(
            title: "Unable to create worktree",
            message: "Unable to resolve a repository for the new worktree."
          )
          return cancelAck
        }
        // Worktree creation needs a git repository. Folder-kind entries
        // surface the same menu / hotkey / deeplink path, so reject
        // them up front with a clear alert instead of letting the
        // request fall into `gitClient.createWorktreeStream` and fail
        // with a raw subprocess error.
        if !repository.isGitRepository {
          state.alert = messageAlert(
            title: "Unable to create worktree",
            message: "Worktrees are only supported for git repositories."
          )
          return cancelAck
        }
        if state.removingRepositoryIDs[repository.id] != nil {
          state.alert = messageAlert(
            title: "Unable to create worktree",
            message: "This repository is being removed."
          )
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
                pin: pin
              )
            )
          )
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
        // Seed an already-open prompt so its own create picks the flag up; only
        // an explicit choice seeds, so a default request can't clobber a pick.
        if upstream != .automatic, state.worktreeCreationPrompt?.repositoryID == repository.id {
          state.worktreeCreationPrompt?.selectedUpstream = upstream
        }
        @Shared(.repositorySettings(repository.rootURL, host: repository.host)) var repositorySettings
        let selectedBaseRef = repositorySettings.worktreeBaseRef
        // Remote repos load the prompt's branch lists over ssh (host-aware
        // client); local uses the injected client. The dialog loads these in
        // the background, so the ssh round-trips (multiplexed over the warm
        // ControlMaster) don't block presentation.
        let gitClient = gitClient(for: repository)
        let rootURL = repository.rootURL
        // Resolve the cheap quick-picks (auto ref + matching local
        // branch) and present the prompt right away, then load the
        // full local / remote branch lists in the background so the
        // dialog never blocks on `git for-each-ref`.
        let loadEffect: Effect<Action> = .run { send in
          let automaticBaseRef = await gitClient.automaticWorktreeBaseRef(rootURL) ?? "HEAD"
          guard !Task.isCancelled else {
            return
          }
          let remoteNames = (try? await gitClient.remoteNames(rootURL)) ?? []
          let defaultBranch = GitReferenceQueries.localBranchName(
            fromRemoteRef: automaticBaseRef,
            remoteNames: remoteNames
          )
          guard !Task.isCancelled else {
            return
          }
          await send(
            .promptedWorktreeCreationDataLoaded(
              repositoryID: repositoryID,
              automaticBaseRef: automaticBaseRef,
              defaultBranch: defaultBranch,
              remoteNames: remoteNames,
              selectedBaseRef: selectedBaseRef
            )
          )
          let inventory =
            (try? await gitClient.branchInventory(rootURL, remoteNames)) ?? GitBranchInventory()
          guard !Task.isCancelled else {
            return
          }
          await send(
            .promptedWorktreeBranchesLoaded(repositoryID: repositoryID, inventory: inventory)
          )
        }
        .cancellable(id: CancelID.worktreePromptLoad, cancelInFlight: true)
        return .merge(supersededAckEffects + [loadEffect])

      case .promptedWorktreeCreationDataLoaded(
        let repositoryID,
        let automaticBaseRef,
        let defaultBranch,
        let remoteNames,
        let selectedBaseRef
      ):
        guard let repository = state.repositories[id: repositoryID] else {
          // The repo vanished mid-load, so the prompt never opens; drain the
          // parked ack instead of leaving it for the watchdog.
          return Self.drainParkedRequest(repositoryID, state: &state)
        }
        @Shared(.settingsFile) var promptSettingsFile
        @Shared(.repositorySettings(repository.rootURL, host: repository.host)) var promptRepositorySettings
        let defaultWorktreeBaseDirectory = SupacodePaths.worktreeBaseDirectory(
          for: repository.rootURL,
          globalDefaultPath: promptSettingsFile.global.defaultWorktreeBaseDirectoryPath,
          repositoryOverridePath: promptRepositorySettings.worktreeBaseDirectoryPath
        )
        .path(percentEncoded: false)
        state.worktreeCreationPrompt = WorktreeCreationPromptFeature.State(
          repositoryID: repository.id,
          repositoryRootURL: repository.rootURL,
          repositoryName: Repository.sidebarDisplayName(
            custom: state.sidebar.customTitle(for: repository),
            fallback: repository.name
          ),
          isRemote: repository.host != nil,
          automaticBaseRef: automaticBaseRef,
          defaultBranch: defaultBranch,
          remoteNames: remoteNames,
          branchMenu: nil,
          branchName: "",
          selectedBaseRef: selectedBaseRef,
          // Seed a parked CLI / deeplink upstream so the flag survives the prompt.
          selectedUpstream: state.parkedWorktreeRequests[repository.id]?.upstream ?? .automatic,
          fetchOrigin: promptSettingsFile.global.fetchOriginBeforeWorktreeCreation,
          defaultWorktreeBaseDirectory: defaultWorktreeBaseDirectory,
          validationMessage: nil
        )
        guard let branchName = state.parkedWorktreeRequests[repository.id]?.branchName else { return .none }
        // Through the binding, so the name is checked like a typed one. The cast only adds `Sendable`, which the
        // compiler withholds from key paths into main-actor state.
        let keyPath = unsafeBitCast(
          \WorktreeCreationPromptFeature.State.branchName,
          to: _SendableWritableKeyPath<WorktreeCreationPromptFeature.State, String>.self
        )
        return .send(.worktreeCreationPrompt(.presented(.binding(.set(keyPath, branchName)))))

      case .promptedWorktreeBranchesLoaded(let repositoryID, let inventory):
        guard var prompt = state.worktreeCreationPrompt, prompt.repositoryID == repositoryID else {
          return .none
        }
        // Drop the default-branch quick pick if no local branch of that name
        // actually exists (e.g. a fresh clone with only `origin/main`), so it
        // can't submit a missing ref. Guard on a non-empty inventory so a
        // failed load doesn't hide a valid quick pick.
        if !inventory.isEmpty, let defaultBranch = prompt.defaultBranch,
          !inventory.localBranches.contains(defaultBranch)
        {
          prompt.defaultBranch = nil
        }
        prompt.branchMenu = BaseRefBranchMenu(
          inventory: inventory,
          hoistedLocalBranch: prompt.defaultBranch
        )
        // A persisted base ref (from repository settings) can point at a branch
        // that no longer exists. Fall back to Auto so the prompt doesn't show an
        // invisible selection and submit a dead ref to `git worktree add`. Only
        // reconcile against a non-empty inventory so a failed load doesn't wipe a
        // still-valid ref.
        if let selectedBaseRef = prompt.selectedBaseRef, !inventory.isEmpty,
          selectedBaseRef != prompt.automaticBaseRef,
          !inventory.contains(ref: selectedBaseRef)
        {
          prompt.selectedBaseRef = nil
        }
        // Same reconciliation for a seeded upstream, so a typo'd CLI --upstream
        // falls back to Auto in the picker instead of dead-ending the submit.
        // Qualified refs are skipped: the inventory only carries short names.
        if case .branch(let upstreamRef) = prompt.selectedUpstream, !inventory.isEmpty,
          !upstreamRef.hasPrefix("refs/"),
          !inventory.contains(ref: upstreamRef)
        {
          prompt.selectedUpstream = .automatic
        }
        state.worktreeCreationPrompt = prompt
        return .none

      case .worktreeCreationPrompt(.presented(.delegate(.cancel))):
        var cancelEffects: [Effect<Action>] = [
          .cancel(id: CancelID.worktreePromptLoad),
          .cancel(id: CancelID.worktreePromptValidation),
        ]
        if let repositoryID = state.worktreeCreationPrompt?.repositoryID {
          state.dropPendingCustomization(repositoryID: repositoryID)
          cancelEffects.append(Self.drainParkedRequest(repositoryID, state: &state))
        }
        state.worktreeCreationPrompt = nil
        return .merge(cancelEffects)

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
              let title,
              let color,
              let reuseExistingBranch
            )
          )
        )
      ):
        // Overwrite (or clear) any stale entry for the same (repo, branch) so a user who typed a
        // title, hit a validation error, blanked the field, and re-submitted doesn't keep the
        // dropped value alive.
        if title != nil || color != nil {
          state.pendingCreationCustomizations[repositoryID, default: [:]][branchName] =
            PendingWorktree.Customization(title: title, color: color)
        } else {
          state.dropPendingCustomization(repositoryID: repositoryID, branchName: branchName)
        }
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
        guard let repository = state.repositories[id: repositoryID] else {
          state.worktreeCreationPrompt = nil
          state.alert = messageAlert(
            title: "Unable to create worktree",
            message: "Unable to resolve a repository for the new worktree."
          )
          // Drain the just-stashed customization so a later retry with the same name doesn't pick
          // up the orphaned entry.
          state.dropPendingCustomization(repositoryID: repositoryID, branchName: branchName)
          return Self.drainParkedRequest(repositoryID, state: &state)
        }
        state.worktreeCreationPrompt?.validationMessage = nil
        state.worktreeCreationPrompt?.isValidating = true
        let normalizedBranchName = branchName.lowercased()
        if let existing = repository.worktrees.first(where: { $0.name.lowercased() == normalizedBranchName }) {
          state.worktreeCreationPrompt?.isValidating = false
          // A detached worktree is named after its folder, not after a branch.
          let path = existing.workingDirectory.path(percentEncoded: false)
          state.worktreeCreationPrompt?.validationMessage =
            existing.isAttached ? ExistingBranchReuse.checkedOutMessage(path) : "Branch name already exists."
          state.worktreeCreationPrompt?.setBranchAvailability(
            existing.isAttached ? .checkedOut(worktreePath: path) : nil, for: branchName)
          // Synchronous duplicate rejection. Drop the stashed customization so it can't be
          // re-applied if the user retries with a different branch name.
          state.dropPendingCustomization(repositoryID: repositoryID, branchName: branchName)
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
        guard let prompt = state.worktreeCreationPrompt, prompt.repositoryID == repositoryID else {
          return .none
        }
        state.worktreeCreationPrompt?.isValidating = false
        if let duplicateMessage {
          state.worktreeCreationPrompt?.validationMessage = duplicateMessage
          state.worktreeCreationPrompt?.setBranchAvailability(branchAvailability, for: branchName)
          // Async-validation duplicate rejection. Same drop reasoning as the sync path.
          state.dropPendingCustomization(repositoryID: repositoryID, branchName: branchName)
          return .none
        }
        state.worktreeCreationPrompt = nil
        // Consume the parked CLI ack id so it threads into this creation and the
        // subsequent success-path dismiss doesn't mistake it for a cancel.
        let parked = state.parkedWorktreeRequests.removeValue(forKey: repositoryID)
        return .send(
          .createWorktreeInRepository(
            repositoryID: repositoryID,
            nameSource: .explicit(branchName),
            baseRefSource: .explicit(baseRef),
            upstream: upstream,
            fetchOrigin: fetchOrigin,
            placement: placement,
            reuseExistingBranch: reuseExistingBranch,
            pendingID: parked?.pendingID,
            background: parked?.background ?? false,
            pin: parked?.pin ?? false
          )
        )

      case .worktreeCreationPrompt(.dismiss):
        // Don't drain `pendingCreationCustomizations` here: `.dismiss` also fires on the success
        // path (when the reducer nils the prompt after validation passes) and the in-flight
        // creation still needs the customization. Only `.cancel` is an explicit user back-out.
        var dismissEffects: [Effect<Action>] = [
          .cancel(id: CancelID.worktreePromptLoad),
          .cancel(id: CancelID.worktreePromptValidation),
        ]
        // A still-parked ack means this dismiss is a back-out (the success path
        // consumes it first), so drain it instead of stranding it.
        if let repositoryID = state.worktreeCreationPrompt?.repositoryID {
          dismissEffects.append(Self.drainParkedRequest(repositoryID, state: &state))
        }
        state.worktreeCreationPrompt = nil
        return .merge(dismissEffects)

      case .pendingWorktreeProgressUpdated(let id, let progress):
        // A cancelled random creation picks its name later; keep that name reserved too.
        state.cancelledPendingWorktrees[id]?.progress = progress
        guard state.updatePendingWorktreeProgress(id, progress: progress) else { return .none }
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
        // Capture the pending row's cargo (customization, pin intent, background
        // opt-out) BEFORE the pending drops so the bucketed Item reflects it from
        // the first paint after the swap to the real worktree.
        let carried = state.pendingWorktrees.first(where: { $0.id == pendingID })
        if carried == nil {
          // Either the roster-reload transfer already landed the pin / customization
          // on the real id, or the row was pruned and the cargo is lost; log rather
          // than silently stealing focus.
          repositoriesLogger.warning("Pending worktree \(pendingID) vanished before its creation landed.")
        }
        let carriedCustomization = carried?.customization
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
        if carried?.pinned == true {
          // Pin before the customization merge so the merged Item lands on the
          // `.pinned` bucket instead of manufacturing an `.unpinned` sibling.
          state.$sidebar.withLock { sidebar in
            sidebar.pin(worktree: worktree.id, in: repositoryID)
          }
        }
        if let carriedCustomization, carriedCustomization.hasContent {
          // Seed customization into whatever bucket currently holds the row (falls back to
          // `.unpinned` for a brand-new worktree). The bucket probe avoids manufacturing a
          // phantom double-bucket entry against a persisted `.pinned` Item.
          state.$sidebar.withLock { sidebar in
            sidebar.mergeCustomization(
              title: carriedCustomization.title,
              color: carriedCustomization.color,
              worktree: worktree.id,
              in: repositoryID
            )
          }
        }
        Self.syncSidebar(&state)
        // Synchronous so the detail body never observes a brief `.idle` window
        // between the real-worktree swap and the setup-script path.
        state.sidebarItems[id: worktree.id]?.lifecycle = .pending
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
        let title,
        let message,
        let pendingID,
        let previousSelection,
        _
      ):
        let previousSelectedWorktree = state.worktree(for: previousSelection)
        // A cancelled creation failing is the expected outcome, not an error
        // worth alerting.
        let wasCancelled = state.cancelledPendingWorktrees.removeValue(forKey: pendingID) != nil
        state.removePendingWorktree(pendingID)
        // A roster reload can have resolved this pending just before the
        // failure; the failed id must not retarget onto what git left behind.
        state.resolvedPendingWorktrees.removeValue(forKey: pendingID)
        state.restoreSelection(previousSelection, pendingID: pendingID)
        if !wasCancelled {
          state.alert = messageAlert(title: title, message: message)
        }
        let selectedWorktree = state.worktree(for: state.selectedWorktreeID)
        let selectionChanged = state.hasSelectionChanged(
          previousSelectionID: previousSelection,
          previousSelectedWorktree: previousSelectedWorktree,
          selectedWorktreeID: state.selectedWorktreeID,
          selectedWorktree: selectedWorktree,
        )
        return selectionChanged ? .send(.delegate(.selectedWorktreeChanged(selectedWorktree))) : .none

      case .worktreeCreationSettled(let id):
        guard state.sidebarItems[id: id]?.lifecycle == .pending else { return .none }
        return .send(.sidebarItems(.element(id: id, action: .lifecycleChanged(.idle))))

      case .reopenFailedCreation, .dismissFailedCreation:
        return .none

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
        let pin
      ):
        // Pull the parked branch name so every rejection arm can drain its (repo, branch) entry
        // through the same helper — keeps the dict from leaking when a creation is rejected via
        // any of the three guards below.
        let rejectedBranchName: String? = if case .explicit(let name) = nameSource { name } else { nil }
        guard let repository = state.repositories[id: repositoryID] else {
          state.alert = messageAlert(
            title: "Unable to create worktree",
            message: "Unable to resolve a repository for the new worktree."
          )
          if let rejectedBranchName {
            state.dropPendingCustomization(repositoryID: repositoryID, branchName: rejectedBranchName)
          }
          return .none
        }
        // Guard against folder-kind entries arriving here via deeplink / palette paths that bypass
        // `.createRandomWorktreeInRepository`.
        if !repository.isGitRepository {
          state.alert = messageAlert(
            title: "Unable to create worktree",
            message: "Worktrees are only supported for git repositories."
          )
          if let rejectedBranchName {
            state.dropPendingCustomization(repositoryID: repository.id, branchName: rejectedBranchName)
          }
          return .none
        }
        // Remote repos create worktrees over ssh via `git worktree add`, then
        // reload to re-list. This bypasses the local pending/stream flow below
        // (so `pin` has no pending row to ride on and is ignored), but honors
        // the same name + base-ref choices from the prompt.
        if repository.host != nil {
          // Remote creations have no pending row to carry a customization, so
          // drain the parked entry instead of leaking it.
          if let rejectedBranchName {
            state.dropPendingCustomization(repositoryID: repository.id, branchName: rejectedBranchName)
          }
          return remoteCreateWorktree(
            repository: repository,
            nameSource: nameSource,
            baseRefSource: baseRefSource,
            upstream: upstream,
            fetchOrigin: fetchOrigin,
            placement: placement
          )
        }
        if state.removingRepositoryIDs[repository.id] != nil {
          state.alert = messageAlert(
            title: "Unable to create worktree",
            message: "This repository is being removed."
          )
          // Creation is being rejected; drop just the in-flight (repo, branch) entry so other
          // concurrent customizations for this repo aren't wiped out.
          if let rejectedBranchName {
            state.dropPendingCustomization(repositoryID: repository.id, branchName: rejectedBranchName)
          }
          return .none
        }
        let previousSelection = state.selectedWorktreeID
        // Honor a deeplink-supplied pending id so a CLI completion ack can
        // correlate this exact creation through to its success / failure.
        let pendingID = providedPendingID ?? WorktreeID("\(WorktreeID.pendingPrefix)\(uuid().uuidString)")
        @Shared(.settingsFile) var settingsFile
        @Shared(.repositorySettings(repository.rootURL, host: repository.host)) var repositorySettings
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
        // Pull any customization the New Worktree prompt parked for this
        // (repo, branch) and attach it to the pending row so reconcile
        // can render the user-typed title / color while git creates the
        // worktree. Drop the dict entry to avoid leaks if the same name
        // is used in a later run.
        let pendingCustomization: PendingWorktree.Customization?
        if let initialWorktreeName {
          pendingCustomization = state.pendingCreationCustomizations[repository.id]?[initialWorktreeName]
          state.dropPendingCustomization(repositoryID: repository.id, branchName: initialWorktreeName)
        } else {
          pendingCustomization = nil
        }
        state.pendingWorktrees.append(
          PendingWorktree(
            id: pendingID,
            repositoryID: repository.id,
            progress: WorktreeCreationProgress(stage: .loadingLocalBranches, worktreeName: initialWorktreeName),
            customization: pendingCustomization,
            background: background,
            pinned: pin,
            reusesExistingBranch: reuseExistingBranch
          )
        )
        Self.syncSidebar(&state)
        if !background {
          state.setSingleWorktreeSelection(pendingID)
        }
        var existingNames = Set(repository.worktrees.map { $0.name.lowercased() })
        // A sibling creation's branch may not exist yet, but `wt` would hand its worktree back to us.
        for pending in state.pendingWorktrees + state.cancelledPendingWorktrees.values
        where pending.repositoryID == repository.id && pending.id != pendingID {
          guard let name = pending.progress.worktreeName else { continue }
          existingNames.insert(name.lowercased())
        }
        let createWorktreeStream = gitClient.createWorktreeStream
        let isValidBranchName = gitClient.isValidBranchName
        return .run { [existingNames] send in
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
              guard !trimmed.contains(where: \.isWhitespace) else {
                await send(
                  .createRandomWorktreeFailed(
                    title: "Branch name invalid",
                    message: "Branch names can't contain spaces.",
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
            func refuseReuse(_ refusal: ExistingBranchReuse.Refusal) async {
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
            if reuseExistingBranch {
              // `wt` checks out an existing branch only at an explicit path.
              let folder =
                worktreeDirectoryURL
                ?? worktreeBaseDirectory.standardizedFileURL.appending(path: name, directoryHint: .isDirectory)
              worktreeDirectoryURL = folder
              let refusal = ExistingBranchReuse.refusal(
                branch: name,
                availability: try await gitClient.branchAvailability(name, repository.rootURL),
                isNameInUse: existingNames.contains(name.lowercased()),
                folder: folder
              )
              if let refusal {
                await refuseReuse(refusal)
                return
              }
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
                if reuseExistingBranch, !didCheckOutBranch {
                  // The branch was checked out elsewhere since the check above; that worktree isn't ours.
                  await refuseReuse(
                    ExistingBranchReuse.checkedOutRefusal(
                      worktreePath: newWorktree.workingDirectory.path(percentEncoded: false)))
                  await send(.reloadRepositories(animated: true))
                  return
                }
                // Perform the supaignore-filtered copy now that `wt` created the
                // worktree. A copy (or earlier plan) failure is non-fatal (the
                // worktree exists), so it surfaces as an alert, never a failed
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
                // surfaces as an alert instead of failing the creation.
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
                // Coalesce copy + upstream advisories into one alert; a second
                // `presentAlert` would clobber the first (last-write-wins).
                switch (copyFailureMessage, upstreamFailureMessage) {
                case (nil, nil):
                  break
                case (let copyMessage?, nil):
                  await send(
                    .presentAlert(
                      title: "Worktree created, some files not copied", message: copyMessage))
                case (nil, let upstreamMessage?):
                  await send(
                    .presentAlert(
                      title: "Worktree created, upstream not updated", message: upstreamMessage))
                case (let copyMessage?, let upstreamMessage?):
                  await send(
                    .presentAlert(
                      title: "Worktree created with warnings",
                      message: "\(copyMessage)\n\n\(upstreamMessage)"))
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
            .presentAlert(
              title: "Cancelled worktree kept",
              message: "\(worktree.name) already has its own commits. Delete it in the sidebar if you don't need them."
            )
          )
          await send(.reloadRepositories(animated: false))
          return
        }
        _ = try await cleanupClient.removeWorktree(worktree, !keepsBranch)
      } catch {
        repositoriesLogger.error("Cancelled worktree \(worktree.name) survived cleanup: \(error.localizedDescription)")
        await send(
          .presentAlert(
            title: "Unable to clean up cancelled worktree",
            message: error.localizedDescription
          )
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
    state.cancelledPendingWorktrees[worktreeID] = pending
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
