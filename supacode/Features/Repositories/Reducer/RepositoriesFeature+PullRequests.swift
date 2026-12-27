import ComposableArchitecture
import Foundation
import SupacodeSettingsShared
import SwiftUI

private nonisolated let githubIntegrationRecoveryInterval: Duration = .seconds(15)

extension RepositoriesFeature {
  /// GitHub availability + pull-request + worktree-info-loaded handlers, split from `body` so each
  /// `Reduce` closure stays under the type-checker's complexity limit.
  var githubIntegrationReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .refreshGithubIntegrationAvailability:
        guard state.githubIntegrationAvailability != .checking,
          state.githubIntegrationAvailability != .disabled
        else {
          return .none
        }
        state.githubIntegrationAvailability = .checking
        let githubIntegration = githubIntegration
        return .run { send in
          let isAvailable = await githubIntegration.isAvailable()
          await send(.githubIntegrationAvailabilityUpdated(isAvailable))
        }
        .cancellable(id: CancelID.githubIntegrationAvailability, cancelInFlight: true)

      case .githubIntegrationAvailabilityUpdated(let isAvailable):
        guard state.githubIntegrationAvailability != .disabled else {
          return .none
        }
        state.githubIntegrationAvailability = isAvailable ? .available : .unavailable
        guard isAvailable else {
          PullRequestLookup.record(.noTool, for: state.sidebarItems.ids)
          for (repositoryID, queued) in state.queuedPullRequestRefreshByRepositoryID {
            state.pendingPullRequestRefreshByRepositoryID.queuePullRequestRefresh(
              repositoryID: repositoryID,
              repositoryRootURL: queued.repositoryRootURL,
              worktreeIDs: queued.worktreeIDs,
              trigger: queued.trigger,
            )
          }
          state.queuedPullRequestRefreshByRepositoryID.removeAll()
          state.inFlightPullRequestRefreshRepositoryIDs.removeAll()
          state.inFlightPullRequestBranchSnapshotsByRepositoryID.removeAll()
          let openFetchCancels = Self.cancelPullRequestOpenFetches(&state)
          let clock = clock
          return .merge(
            openFetchCancels + [
              .run { send in
                while !Task.isCancelled {
                  try await clock.sleep(for: githubIntegrationRecoveryInterval)
                  await send(.refreshGithubIntegrationAvailability)
                }
              }
              .cancellable(id: CancelID.githubIntegrationRecovery, cancelInFlight: true)
            ]
          )
        }
        let pendingRefreshes = state.pendingPullRequestRefreshByRepositoryID.values.sorted {
          $0.repositoryRootURL.path(percentEncoded: false)
            < $1.repositoryRootURL.path(percentEncoded: false)
        }
        state.pendingPullRequestRefreshByRepositoryID.removeAll()
        return .merge(
          .cancel(id: CancelID.githubIntegrationRecovery),
          .merge(
            pendingRefreshes.map { pending in
              .send(
                .worktreeInfoEvent(
                  .repositoryPullRequestRefresh(
                    repositoryRootURL: pending.repositoryRootURL,
                    worktreeIDs: pending.worktreeIDs,
                    trigger: pending.trigger
                  )
                )
              )
            }
          )
        )

      case .forgeIntegrationDisabled(let forgeID):
        // Clear the disabled forge's rows so stale proposal chips can't
        // outlive the integration; other forges keep refreshing.
        var teardownRepositoryIDs: Set<Repository.ID> = []
        for (repositoryID, resolved) in state.resolvedForgeByRepositoryID where resolved == forgeID {
          teardownRepositoryIDs.insert(repositoryID)
        }
        // A first sweep that has not recorded its forge yet could land after
        // the teardown and paint chips for the disabled integration; cancel
        // unresolved in-flight sweeps too (the next tick re-sweeps them).
        for repositoryID in state.inFlightPullRequestRefreshRepositoryIDs
        where state.resolvedForgeByRepositoryID[repositoryID] == nil {
          teardownRepositoryIDs.insert(repositoryID)
        }
        guard !teardownRepositoryIDs.isEmpty else { return .none }
        var teardownEffects: [Effect<Action>] = []
        for repositoryID in teardownRepositoryIDs.sorted(by: { $0.rawValue < $1.rawValue }) {
          state.resolvedForgeByRepositoryID.removeValue(forKey: repositoryID)
          // Cancel in-flight sweeps and drop their bookkeeping, or a late
          // completion repopulates rows with nothing left to correct them.
          teardownEffects.append(.cancel(id: CancelID.pullRequestRefresh(repositoryID)))
          state.inFlightPullRequestRefreshRepositoryIDs.remove(repositoryID)
          state.inFlightPullRequestBranchSnapshotsByRepositoryID.removeValue(forKey: repositoryID)
          state.queuedPullRequestRefreshByRepositoryID.removeValue(forKey: repositoryID)
          state.pendingPullRequestRefreshByRepositoryID.removeValue(forKey: repositoryID)
        }
        // A late open-fetch result would re-cache a chip or open a URL for the
        // torn-down forge; cancel the fetches scoped to its repositories.
        for worktreeID in Array(state.inFlightPullRequestOpenFetchWorktreeIDs)
        where state.repositoryID(containing: worktreeID).map(teardownRepositoryIDs.contains) == true {
          teardownEffects.append(.cancel(id: CancelID.pullRequestOpenFetch(worktreeID)))
          state.inFlightPullRequestOpenFetchWorktreeIDs.remove(worktreeID)
        }
        for row in state.sidebarItems
        where teardownRepositoryIDs.contains(row.repositoryID) && row.pullRequest != nil {
          teardownEffects.append(
            state.updateWorktreePullRequestEffect(worktreeID: row.id, pullRequest: nil)
          )
        }
        return .merge(teardownEffects)

      case .repositoryForgeResolved(let repositoryID, let forgeID):
        // A sweep that resolved just before its forge was disabled must not
        // re-record the dead forge.
        @Shared(.settingsFile) var settingsFile
        guard settingsFile.global.forgeIntegrationEnabled(forID: forgeID.rawValue) else { return .none }
        guard state.resolvedForgeByRepositoryID[repositoryID] != forgeID else { return .none }
        state.resolvedForgeByRepositoryID[repositoryID] = forgeID
        return .none

      case .worktreePullRequestDetailLoaded(let worktreeID, let pullRequestNumber, let detail):
        // The detail fetch outlives worktree deletion; a missing row is a no-op.
        guard state.sidebarItems[id: worktreeID] != nil else { return .none }
        return .send(
          .sidebarItems(
            .element(
              id: worktreeID,
              action: .pullRequestDetailApplied(pullRequestNumber: pullRequestNumber, detail)
            )
          )
        )

      case .repositoryPullRequestRefreshCompleted(let repositoryID):
        state.inFlightPullRequestRefreshRepositoryIDs.remove(repositoryID)
        state.inFlightPullRequestBranchSnapshotsByRepositoryID.removeValue(forKey: repositoryID)
        PullRequestLookup.keep(Set(state.sidebarItems.ids))
        guard state.githubIntegrationAvailability == .available,
          let pending = state.queuedPullRequestRefreshByRepositoryID.removeValue(
            forKey: repositoryID
          )
        else {
          return .none
        }
        return .send(
          .worktreeInfoEvent(
            .repositoryPullRequestRefresh(
              repositoryRootURL: pending.repositoryRootURL,
              worktreeIDs: pending.worktreeIDs,
              trigger: pending.trigger
            )
          )
        )

      case .worktreeBranchNameLoaded(let worktreeID, let name):
        state.updateWorktreeName(worktreeID, name: name)
        Self.syncSidebar(&state)
        guard let repositoryID = state.repositoryID(containing: worktreeID),
          let repository = state.repositories[id: repositoryID]
        else {
          return .none
        }
        return .send(
          .worktreeInfoEvent(
            .repositoryPullRequestRefresh(
              repositoryRootURL: repository.rootURL,
              worktreeIDs: repository.worktrees.map(\.id),
              trigger: .automatic
            )
          )
        )

      case .worktreeLineChangesLoaded(let worktreeID, let added, let removed):
        return state.updateWorktreeLineChangesEffect(
          worktreeID: worktreeID,
          added: added,
          removed: removed,
        )

      case .repositoryPullRequestsLoaded(let repositoryID, let pullRequestsByWorktreeID):
        guard let repository = state.repositories[id: repositoryID] else {
          return .none
        }
        // Read fresh, not the cached `@Shared(.repositorySettings)` a live terminal pins stale:
        // an out-of-band `supacode.json` edit must not drive an automated archive or delete
        // under an old policy. Falls back to the global action.
        let repositorySettings = RepositorySettingsKey(
          rootURL: repository.rootURL,
          host: repository.host
        ).currentSettings()
        if repositorySettings.forgeID == ForgeResolver.noneSettingsID {
          PullRequestLookup.record(.turnedOff, for: pullRequestsByWorktreeID.keys)
        }
        let resolvedMergedAction = repositorySettings.mergedWorktreeAction ?? state.mergedWorktreeAction
        // Live proposals with no recorded forge are a sweep that raced a
        // teardown; reject them (all-nil clears always pass).
        if state.resolvedForgeByRepositoryID[repositoryID] == nil,
          pullRequestsByWorktreeID.values.contains(where: { $0 != nil })
        {
          return .none
        }
        let branchSnapshot = state.inFlightPullRequestBranchSnapshotsByRepositoryID[repositoryID] ?? [:]
        var archiveWorktreeIDs: [Worktree.ID] = []
        var deletions: [DeletionOrder] = []
        var rowEffects: [Effect<Action>] = []
        // Queried-but-missing worktrees must still clear their row's pull request.
        let dispatchIDs = Set(branchSnapshot.keys).union(pullRequestsByWorktreeID.keys)
        for worktreeID in dispatchIDs.sorted(by: { $0.rawValue < $1.rawValue }) {
          guard let worktree = repository.worktrees[id: worktreeID] else {
            continue
          }
          let pullRequest = pullRequestsByWorktreeID[worktreeID] ?? nil
          // New settings drop the snapshot of a running look. Its pull request still names its branch.
          let askedBranch = branchSnapshot[worktreeID] ?? pullRequest?.headRefName
          let previousPullRequest = state.sidebarItems[id: worktreeID]?.pullRequest
          let previousMerged = previousPullRequest?.state == .merged
          let nextMerged = pullRequest?.state == .merged
          rowEffects.append(
            state.updateWorktreePullRequestEffect(
              worktreeID: worktreeID,
              pullRequest: pullRequest,
              branchAtQueryTime: askedBranch,
            )
          )
          // The answer is about a branch that is not checked out any more.
          guard askedBranch ?? worktree.name == worktree.name else { continue }
          let mergedLifecycle = state.sidebarItems[id: worktreeID]?.lifecycle ?? .idle
          // Don't let a stale merge on a reused branch name auto-close a freshly recreated worktree (#794).
          if resolvedMergedAction != .ignore,
            !previousMerged,
            nextMerged,
            let mergedAt = pullRequest?.mergedAt,
            let createdAt = worktree.createdAt,
            mergedAt > createdAt,
            !state.isMainWorktree(worktree),
            !state.isWorktreeArchived(worktreeID),
            mergedLifecycle != .deleting,
            mergedLifecycle != .deletingScript
          {
            if let message = keptAfterMerge(worktree, repositoryID, resolvedMergedAction, state: state) {
              rowEffects.append(.send(.showMessage(message)))
              continue
            }
            switch resolvedMergedAction {
            case .archive:
              archiveWorktreeIDs.append(worktreeID)
            case .delete:
              deletions.append(
                DeletionOrder(
                  worktree: worktree, mergedBranch: worktree.name,
                  mergedCommit: pullRequest?.headCommitID, isAutomatic: true))
            case .ignore:
              break
            }
          }
        }
        let detailEffect = pullRequestDetailEffect(
          state: state,
          repository: repository,
          dispatchIDs: dispatchIDs,
          pullRequestsByWorktreeID: pullRequestsByWorktreeID
        )
        let deleteEffects = deletions.map { deleteAutomatically($0, in: repositoryID) }
        let effects: [Effect<Action>] =
          rowEffects
          + [detailEffect]
          + archiveWorktreeIDs.map { .send(.archiveWorktreeConfirmed($0, repositoryID)) }
          + deleteEffects
        guard !effects.isEmpty else {
          return .none
        }
        return .merge(effects)

      case .openSelectedWorktreePullRequest:
        // A folder isn't a git repository, so it has no branch or pull request to look up.
        guard let worktreeID = state.selectedWorktreeID,
          state.sidebarItems[id: worktreeID]?.isFolder != true,
          let worktree = state.worktree(for: worktreeID),
          let repositoryID = state.repositoryID(containing: worktreeID),
          let repository = state.repositories[id: repositoryID]
        else {
          return .none
        }
        if let pullRequest = state.sidebarItems[id: worktreeID]?.pullRequest,
          let url = URL(string: pullRequest.url)
        {
          return openURLEffect(url)
        }
        // A remote repo has no local checkout for `gh` to query (gh-over-ssh is out of scope).
        let messageID = Self.pullRequestCheckID(worktreeID)
        guard repository.host == nil else {
          return .send(
            .showMessage(.failure("Pull requests aren't available for remote repositories.", id: messageID)))
        }
        // Gate on availability, not the settings toggle, so a fetch can't hang on an unusable integration.
        guard state.githubIntegrationAvailability == .available else {
          return .send(.showMessage(.failure("Git forge integration is unavailable.", id: messageID)))
        }
        guard state.inFlightPullRequestOpenFetchWorktreeIDs.insert(worktreeID).inserted else {
          return .none
        }
        let repositoryRootURL = repository.rootURL
        let repositoryHost = repository.host
        let branch = worktree.name
        let forgeRegistry = forgeRegistry
        return .merge(
          .send(.showMessage(.progress("Checking for pull request…", id: messageID))),
          .run { send in
            guard
              let forgeID = await forgeRegistry.resolveForgeID(repositoryRootURL, repositoryHost),
              let forge = forgeRegistry.client(forgeID),
              let project = await forge.resolveProject(repositoryRootURL)
            else {
              repositoriesLogger.error(
                "Open-PR fetch: no forge remote for \(repositoryRootURL.path(percentEncoded: false))."
              )
              await send(.pullRequestOpenFetchFailed(worktreeID: worktreeID, hasRemote: false))
              return
            }
            do {
              let prsByBranch = try await forge.fetchSummaries(project, [branch])
              await send(
                .pullRequestOpenFetchLoaded(
                  worktreeID: worktreeID,
                  branch: branch,
                  pullRequest: prsByBranch[branch]
                )
              )
            } catch {
              repositoriesLogger.error(
                "Open-PR fetch failed for branch \(branch): \(error.localizedDescription)."
              )
              await send(.pullRequestOpenFetchFailed(worktreeID: worktreeID, hasRemote: true))
            }
          }
          .cancellable(id: CancelID.pullRequestOpenFetch(worktreeID), cancelInFlight: false)
        )

      case .pullRequestOpenFetchLoaded(let worktreeID, let branch, let pullRequest):
        state.inFlightPullRequestOpenFetchWorktreeIDs.remove(worktreeID)
        // Discard a result that outlived its request (integration torn down, or the worktree renamed/removed).
        guard state.githubIntegrationAvailability == .available,
          state.worktree(for: worktreeID)?.name == branch
        else {
          return .send(.dismissMessage(Self.pullRequestCheckID(worktreeID).running))
        }
        let messageID = Self.pullRequestCheckID(worktreeID)
        guard let pullRequest, let url = URL(string: pullRequest.url) else {
          return .send(.showMessage(.failure("No pull request found for this worktree.", id: messageID)))
        }
        state.messages.remove(id: messageID)
        return .merge(
          state.updateWorktreePullRequestEffect(
            worktreeID: worktreeID,
            pullRequest: pullRequest,
            branchAtQueryTime: branch
          ),
          .send(.dismissMessage(messageID.running)),
          openURLEffect(url)
        )

      case .pullRequestOpenFetchFailed(let worktreeID, let hasRemote):
        state.inFlightPullRequestOpenFetchWorktreeIDs.remove(worktreeID)
        let message =
          hasRemote
          ? "Couldn't check for pull requests."
          : "No supported git forge found for this repository."
        return .send(.showMessage(.failure(message, id: Self.pullRequestCheckID(worktreeID))))

      case .pullRequestQuestion(.presented(.confirmTapped)):
        guard let question = state.pullRequestQuestion else { return .none }
        state.pullRequestQuestion = nil
        let asked = question.pullRequest
        guard let repository = state.repositories[id: question.repositoryID],
          let worktree = repository.worktrees[id: question.worktreeID],
          let row = state.sidebarItems[id: worktree.id],
          row.repositoryID == question.repositoryID, row.branchName == question.branch,
          let current = row.pullRequest, question.stillHolds(for: current)
        else {
          return .send(.showMessage(.failure("\(asked.numberSigil)\(asked.number) has changed. Nothing was done.")))
        }
        return mergeOrCloseEffect(question, worktree: worktree, worktreeIDs: repository.worktrees.map(\.id))

      case .pullRequestAction(let worktreeID, let action):
        guard let worktree = state.worktree(for: worktreeID),
          let repositoryID = state.repositoryID(containing: worktreeID),
          let repository = state.repositories[id: repositoryID],
          let row = state.sidebarItems[id: worktreeID],
          let pullRequest = row.pullRequest
        else {
          return .send(
            .showMessage(
              .failure(
                "Pull request not available",
                detail: "Supacode could not find a pull request for this worktree."
              ))
          )
        }
        let repoRoot = worktree.repositoryRootURL
        let worktreeRoot = worktree.workingDirectory
        let branchName = pullRequest.headRefName ?? worktree.name
        let failingLinks = (pullRequest.statusCheckRollup?.checks ?? []).filter { $0.checkState == .failure }
          .compactMap(\.detailsUrl)
        let failingCheckDetailsURL = failingLinks.first
        let project = try? pullRequest.project
        let failedRunID = failingLinks.lazy.compactMap { ForgeDispatch.runID(ofCheckAt: $0, project: project) }.first
        switch action {
        case .openOnGithub:
          guard let url = URL(string: pullRequest.url) else {
            return .send(
              .showMessage(
                .failure(
                  "Invalid pull request URL",
                  detail: "Supacode could not open the pull request URL."
                ))
            )
          }
          return .run { @MainActor _ in
            NSWorkspace.shared.open(url)
          }

        case .copyFailingJobURL:
          guard let failingCheckDetailsURL, !failingCheckDetailsURL.isEmpty else {
            return .send(
              .showMessage(
                .failure(
                  "Failing check not found",
                  detail: "Supacode could not find a failing check URL."
                ))
            )
          }
          return .run { send in
            await MainActor.run {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(failingCheckDetailsURL, forType: .string)
            }
            await send(.showMessage(.success("Failing job URL copied")))
          }

        case .openFailingCheckDetails:
          guard let failingCheckDetailsURL, let url = URL(string: failingCheckDetailsURL) else {
            return .send(
              .showMessage(
                .failure(
                  "Failing check not found",
                  detail: "Supacode could not find a failing check with details."
                ))
            )
          }
          return .run { @MainActor _ in
            NSWorkspace.shared.open(url)
          }

        case .markReadyForReview:
          let forgeRegistry = forgeRegistry
          let messageID = SidebarMessage.ID("ready", worktreeID)
          return .run { send in
            guard
              let (forge, _) = await ForgeDispatch.resolve(
                registry: forgeRegistry,
                worktree: worktree,
                send: send,
                id: messageID,
                unavailableAction: "mark a pull request as ready"
              )
            else { return }
            await send(.showMessage(.progress("Marking PR ready…", id: messageID)))
            do {
              try await forge.markPullRequestReady(worktreeRoot, pullRequest.project, pullRequest.number)
              await send(.showMessage(.success("Pull request marked ready", id: messageID)))
              await send(.delayedPullRequestRefresh(worktreeID))
            } catch {
              await send(
                ForgeDispatch.failure("Failed to mark pull request ready", error.localizedDescription, id: messageID))
            }
          }

        case .merge, .close:
          state.pullRequestQuestion = pullRequestQuestion(
            action == .merge ? .merge : .close,
            row: row,
            pullRequest: pullRequest,
            repository: repository,
            state: state
          )
          // What it brings is compared when the person confirms.
          return .send(
            .worktreeInfoEvent(
              .repositoryPullRequestRefresh(
                repositoryRootURL: repoRoot, worktreeIDs: [worktreeID], trigger: .manual)))

        case .copyCiFailureLogs:
          let forgeRegistry = forgeRegistry
          let messageID = SidebarMessage.ID("copy logs", worktreeID)
          return .run { send in
            guard
              let (forge, _) = await ForgeDispatch.resolve(
                registry: forgeRegistry,
                worktree: worktree,
                send: send,
                id: messageID,
                unavailableAction: "copy CI failure logs"
              )
            else { return }
            do {
              guard
                let runID = try await ForgeDispatch.resolveFailingRun(
                  forge: forge,
                  worktreeRoot: worktreeRoot,
                  target: (branchName, failedRunID),
                  copy: ForgeDispatch.FailingRunCopy(
                    id: messageID,
                    inProgressToast: "Fetching CI logs…",
                    noFailingRunMessage: "Supacode could not find a failing workflow run to copy logs from."
                  ),
                  send: send
                )
              else { return }
              let failedLogs = try await forge.failedRunLogs(worktreeRoot, runID)
              let logs =
                if failedLogs.isEmpty {
                  try await forge.runLogs(worktreeRoot, runID)
                } else {
                  failedLogs
                }
              guard !logs.isEmpty else {
                await send(
                  ForgeDispatch.failure(
                    "No CI logs available", "The workflow run failed but produced no logs.", id: messageID))
                return
              }
              await MainActor.run {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(logs, forType: .string)
              }
              await send(.showMessage(.success("CI failure logs copied", id: messageID)))
            } catch {
              await send(
                ForgeDispatch.failure("Failed to copy CI failure logs", error.localizedDescription, id: messageID))
            }
          }

        case .rerunFailedJobs:
          let forgeRegistry = forgeRegistry
          let messageID = SidebarMessage.ID("rerun", worktreeID)
          return .run { send in
            guard
              let (forge, _) = await ForgeDispatch.resolve(
                registry: forgeRegistry,
                worktree: worktree,
                send: send,
                id: messageID,
                unavailableAction: "re-run failed jobs"
              )
            else { return }
            do {
              guard
                let runID = try await ForgeDispatch.resolveFailingRun(
                  forge: forge,
                  worktreeRoot: worktreeRoot,
                  target: (branchName, failedRunID),
                  copy: ForgeDispatch.FailingRunCopy(
                    id: messageID,
                    inProgressToast: "Re-running failed jobs…",
                    noFailingRunMessage: "Supacode could not find a failing workflow run to re-run."
                  ),
                  send: send
                )
              else { return }
              try await forge.rerunFailedJobs(worktreeRoot, runID)
              await send(.showMessage(.success("Failed jobs re-run started", id: messageID)))
              await send(.delayedPullRequestRefresh(worktreeID))
            } catch {
              await send(
                ForgeDispatch.failure("Failed to re-run failed jobs", error.localizedDescription, id: messageID))
            }
          }
        }

      case .setGithubIntegrationEnabled(let isEnabled):
        if isEnabled {
          state.githubIntegrationAvailability = .unknown
          state.pendingPullRequestRefreshByRepositoryID.removeAll()
          state.queuedPullRequestRefreshByRepositoryID.removeAll()
          state.inFlightPullRequestRefreshRepositoryIDs.removeAll()
          state.inFlightPullRequestBranchSnapshotsByRepositoryID.removeAll()
          let githubIntegration = githubIntegration
          return .merge(
            .cancel(id: CancelID.githubIntegrationRecovery),
            // The cached probe must drop before the availability re-check reads
            // it, or a just-enabled forge stays unavailable for a full TTL.
            .concatenate(
              .run { _ in await githubIntegration.invalidate() },
              .send(.refreshGithubIntegrationAvailability)
            )
          )
        }
        state.githubIntegrationAvailability = .disabled
        state.pendingPullRequestRefreshByRepositoryID.removeAll()
        state.queuedPullRequestRefreshByRepositoryID.removeAll()
        state.inFlightPullRequestRefreshRepositoryIDs.removeAll()
        state.inFlightPullRequestBranchSnapshotsByRepositoryID.removeAll()
        let openFetchCancels = Self.cancelPullRequestOpenFetches(&state)
        let worktreeIDs = state.sidebarItems.compactMap { $0.pullRequest != nil ? $0.id : nil }
        var clearEffects: [Effect<Action>] = []
        for worktreeID in worktreeIDs {
          clearEffects.append(
            state.updateWorktreePullRequestEffect(
              worktreeID: worktreeID,
              pullRequest: nil,
            )
          )
        }
        return .merge(
          clearEffects + openFetchCancels + [
            .cancel(id: CancelID.githubIntegrationAvailability),
            .cancel(id: CancelID.githubIntegrationRecovery),
          ]
        )

      case .setMergedWorktreeAction(let action):
        state.mergedWorktreeAction = action
        return .none

      case .setAutoDeleteArchivedWorktreesAfterDays(let days):
        state.autoDeleteArchivedWorktreesAfterDays = days
        guard days != nil else { return .none }
        return .send(.autoDeleteExpiredArchivedWorktrees)

      case .autoDeleteExpiredArchivedWorktrees:
        guard let period = state.autoDeleteArchivedWorktreesAfterDays else { return .none }
        let cutoff = period.cutoff(at: now)
        var targets: [(Worktree, Repository.ID)] = []
        // Folder-synthetic archived entries can't be produced by
        // any current user path (context-menu / shortcut / deeplink
        // all reject folder archives). If one leaks into persisted
        // state: a bug in a future archive path, a migration
        // regression, or hand-edited sidebar.json, so we both flag
        // the invariant breach AND purge the stray entry from
        // `sidebar.archivedWorktrees`, so the next reload doesn't
        // re-fire `reportIssue` forever.
        var strayFolderArchives: [(Worktree.ID, Repository.ID)] = []
        for archived in state.sidebar.archivedWorktrees
        where state.repositories[id: archived.repositoryID]?.kind == .folder {
          strayFolderArchives.append((archived.worktreeID, archived.repositoryID))
        }
        if !strayFolderArchives.isEmpty {
          for (worktreeID, _) in strayFolderArchives {
            reportIssue(
              """
              Auto-delete encountered folder-synthetic archived worktree \(worktreeID): \
              folders are not archivable. Purging the stray entry.
              """
            )
          }
          state.$sidebar.withLock { sidebar in
            for (worktreeID, repositoryID) in strayFolderArchives {
              sidebar.remove(worktree: worktreeID, in: repositoryID, from: .archived)
            }
          }
        }
        for archived in state.sidebar.archivedWorktrees {
          let worktreeID = archived.worktreeID
          guard archived.archivedAt <= cutoff else { continue }
          if state.repositories[id: archived.repositoryID]?.kind == .folder {
            // Already purged above, defensive skip.
            continue
          }
          let autoDeleteLifecycle = state.sidebarItems[id: worktreeID]?.lifecycle ?? .idle
          guard autoDeleteLifecycle == .idle else { continue }
          guard let repository = state.repositories.first(where: { $0.worktrees[id: worktreeID] != nil }),
            let worktree = repository.worktrees[id: worktreeID]
          else {
            repositoriesLogger.debug(
              "Auto-delete skipping expired worktree \(worktreeID): not found in loaded repositories."
            )
            continue
          }
          guard !state.isMainWorktree(worktree) else {
            repositoriesLogger.debug(
              "Auto-delete skipping expired worktree \(worktreeID): main worktree cannot be deleted."
            )
            continue
          }
          targets.append((worktree, repository.id))
        }
        guard !targets.isEmpty else { return .none }
        repositoriesLogger.info("Auto-deleting \(targets.count) expired archived worktree(s).")
        return .merge(
          targets.map { worktree, repositoryID in
            // Approved for this one deletion: when its script fails, the next check looks again.
            if let approved = state.approvedExpiries.removeValue(forKey: worktree.id) {
              return .send(.deleteSidebarItemConfirmed(worktree.id, repositoryID, order: approved))
            }
            return deleteAutomatically(DeletionOrder(worktree: worktree, isAutomatic: true), in: repositoryID)
          }
        )

      case .setMoveNotifiedWorktreeToTop(let isEnabled):
        state.moveNotifiedWorktreeToTop = isEnabled
        return .none

      case .setStatusFilter(let filter):
        state.statusFilter = filter
        state.sidebarPane = .worktrees
        return .none

      case .setInstalledOpenActions(let installed):
        guard state.installedOpenActions != installed else { return .none }
        state.installedOpenActions = installed
        return .none

      case .openActionSettingsChanged:
        // The post-reduce hook arms the resolution effect from the invalidation bits.
        return .none

      case .resolveOpenActions:
        state.seedUnresolvedOpenActions()
        return Self.resolveOpenActionsEffect(state: state)

      case .openActionsResolved(let resolved):
        // A repository can leave the roster while the pass is in flight, and the
        // post-reduce prune has already run by the time this lands. Merging its entry
        // back would resurrect a key nothing prunes again.
        let updates = resolved.filter {
          state.repositories[id: $0.key] != nil && state.openActionByRepositoryID[$0.key] != $0.value
        }
        guard !updates.isEmpty else { return .none }
        state.openActionByRepositoryID.merge(updates) { _, resolved in resolved }
        return .none

      default:
        return .none
      }
    }
  }

  /// The works whose messages speak of the pull request and leave the worktree unsaid.
  static let pullRequestWorks: Set<String> = [
    "merge", "close", "ready", "copy logs", "rerun", "check pull request",
  ]

  private static func pullRequestCheckID(_ worktreeID: Worktree.ID) -> SidebarMessage.ID {
    .init("check pull request", worktreeID)
  }

  /// Cancels in-flight open-fetches so a late result can't re-cache or open after teardown.
  private static func cancelPullRequestOpenFetches(_ state: inout State) -> [Effect<Action>] {
    for id in state.inFlightPullRequestOpenFetchWorktreeIDs {
      state.messages.remove(id: pullRequestCheckID(id).running)
    }
    let cancels = state.inFlightPullRequestOpenFetchWorktreeIDs.map {
      Effect<Action>.cancel(id: CancelID.pullRequestOpenFetch($0))
    }
    state.inFlightPullRequestOpenFetchWorktreeIDs.removeAll()
    return cancels
  }

  private func openURLEffect(_ url: URL) -> Effect<Action> {
    let urlOpener = urlOpener
    return .run { _ in urlOpener.open(url) }
  }

  /// Automation asks nobody. So a merged worktree stays where an agent or a script would be stopped, and this says it.
  private func keptAfterMerge(
    _ worktree: Worktree, _ repositoryID: Repository.ID, _ action: MergedWorktreeAction, state: State
  ) -> SidebarMessage? {
    let target = ArchiveWorktreeTarget(worktreeID: worktree.id, repositoryID: repositoryID)
    guard let work = ArchiveQuestionFeature.State(targets: [target], in: state).busy.first?.summary else { return nil }
    return SidebarMessage(
      id: .init(action == .delete ? "delete" : "archive", worktree.id), kind: .failure,
      title: "\(DeeplinkQuestion.oneLine(worktree.name)) was merged",
      detail: "Not \(action == .delete ? "deleted" : "archived"), \(work)",
      action: action == .delete
        ? .delete(.init(worktreeID: worktree.id, repositoryID: repositoryID))
        : .archive(target, mergedBranch: worktree.name))
  }

  /// Detail tier: enrich only the selected worktree's open proposal, riding
  /// the summary refresh that already carries the selection cooldown. `.none`
  /// when the selection, state, or forge does not qualify.
  private func pullRequestDetailEffect(
    state: State,
    repository: Repository,
    dispatchIDs: Set<Worktree.ID>,
    pullRequestsByWorktreeID: [Worktree.ID: ForgePullRequest?]
  ) -> Effect<Action> {
    guard
      let selectedWorktreeID = state.selectedWorktreeID,
      dispatchIDs.contains(selectedWorktreeID),
      let selectedPullRequest = pullRequestsByWorktreeID[selectedWorktreeID] ?? nil,
      selectedPullRequest.state == .open
    else { return .none }
    let forgeRegistry = forgeRegistry
    let repositoryRootURL = repository.rootURL
    let repositoryHost = repository.host
    let number = selectedPullRequest.number
    return .run { send in
      guard
        let forgeID = await forgeRegistry.resolveForgeID(repositoryRootURL, repositoryHost),
        let capabilities = forgeRegistry.capabilities(forgeID),
        capabilities.providesDetailTier,
        let forge = forgeRegistry.client(forgeID),
        let project = await forge.resolveProject(repositoryRootURL)
      else { return }
      do {
        guard let detail = try await forge.fetchDetail(project, number) else { return }
        await send(
          .worktreePullRequestDetailLoaded(
            selectedWorktreeID,
            pullRequestNumber: number,
            detail
          )
        )
      } catch {
        // Enrichment-only, so the UI degrades silently; the log is the one
        // forensic trail for a systematically failing detail fetch.
        repositoriesLogger.error("Detail fetch failed for \(project.path)!\(number): \(error)")
      }
    }
    .cancellable(id: CancelID.pullRequestDetail, cancelInFlight: true)
  }

  func refreshRepositoryPullRequests(
    repositoryID: Repository.ID,
    repositoryRootURL: URL,
    repositoryHost: RemoteHost?,
    worktrees: [Worktree],
    branches: [String]
  ) -> Effect<Action> {
    let forgeRegistry = forgeRegistry
    return .run { send in
      guard
        let forgeID = await forgeRegistry.resolveForgeID(repositoryRootURL, repositoryHost),
        let forge = forgeRegistry.client(forgeID)
      else {
        repositoriesLogger.debug("No forge resolved for \(repositoryID); skipping refresh")
        PullRequestLookup.record(.noHost, for: worktrees.map(\.id))
        await send(.repositoryPullRequestRefreshCompleted(repositoryID))
        return
      }
      await send(.repositoryForgeResolved(repositoryID, forgeID))
      guard let project = await forge.resolveProject(repositoryRootURL) else {
        repositoriesLogger.debug("No project resolved for \(repositoryID); skipping refresh")
        PullRequestLookup.record(.noHost, for: worktrees.map(\.id))
        await send(.repositoryPullRequestRefreshCompleted(repositoryID))
        return
      }
      do {
        let prsByBranch = try await forge.fetchSummaries(project, branches)
        var pullRequestsByWorktreeID: [Worktree.ID: ForgePullRequest?] = [:]
        for worktree in worktrees {
          pullRequestsByWorktreeID[worktree.id] = prsByBranch[worktree.name]
        }
        await send(
          .repositoryPullRequestsLoaded(
            repositoryID: repositoryID,
            pullRequestsByWorktreeID: pullRequestsByWorktreeID
          )
        )
        PullRequestLookup.record(.loaded, for: worktrees.map(\.id))
      } catch {
        // Rows stay unchanged by design; the log is the only forensic trail.
        repositoriesLogger.error("Pull request refresh failed for \(repositoryID): \(error)")
        // A cancelled look says nothing about the code host.
        if !Task.isCancelled {
          PullRequestLookup.record(PullRequestLookup.Outcome(error), for: worktrees.map(\.id))
        }
        await send(.repositoryPullRequestRefreshCompleted(repositoryID))
        return
      }
      await send(.repositoryPullRequestRefreshCompleted(repositoryID))
    }
    .cancellable(id: CancelID.pullRequestRefresh(repositoryID), cancelInFlight: true)
  }

  private func pullRequestQuestion(
    _ kind: PullRequestQuestionFeature.State.Kind,
    row: SidebarItemFeature.State,
    pullRequest: ForgePullRequest,
    repository: Repository,
    state: State
  ) -> PullRequestQuestionFeature.State {
    let capabilities = state.forgeCapabilities(for: repository.id)
    var method = PullRequestMergeStrategy.merge
    if kind == .merge {
      @Shared(.settingsFile) var settingsFile
      let settings = RepositorySettingsKey(rootURL: repository.rootURL, host: repository.host).currentSettings()
      let preferred = settings.pullRequestMergeStrategy ?? settingsFile.global.pullRequestMergeStrategy
      // A strategy the forge cannot express per merge (GitLab's method is a
      // project setting) falls back to the project default.
      if capabilities.mergeStrategies.contains(preferred) { method = preferred }
    }
    return PullRequestQuestionFeature.State(
      kind: kind,
      worktreeID: row.id,
      repositoryID: repository.id,
      branch: row.branchName,
      pullRequest: pullRequest,
      method: method,
      capabilities: capabilities
    )
  }

  /// The only way to merge or close: `question` is what the person confirmed.
  private func mergeOrCloseEffect(
    _ question: PullRequestQuestionFeature.State, worktree: Worktree, worktreeIDs: [Worktree.ID]
  ) -> Effect<Action> {
    let forgeRegistry = forgeRegistry
    let pullRequest = question.pullRequest
    let isMerge = question.kind == .merge
    let repoRoot = worktree.repositoryRootURL
    let messageID = SidebarMessage.ID(isMerge ? "merge" : "close", worktree.id)
    return .run { send in
      guard
        let (forge, _) = await ForgeDispatch.resolve(
          registry: forgeRegistry,
          worktree: worktree,
          send: send,
          id: messageID,
          unavailableAction: isMerge ? "merge a pull request" : "close a pull request"
        )
      else { return }
      await send(.showMessage(.progress(isMerge ? "Merging pull request…" : "Closing pull request…", id: messageID)))
      do {
        let root = worktree.workingDirectory
        if isMerge {
          guard let headCommitID = pullRequest.headCommitID else { throw ForgeClientError.unknownHeadCommit }
          try await forge.mergePullRequest(
            root, pullRequest.project, pullRequest.number, question.method, headCommitID)
        } else {
          try await forge.closePullRequest(root, pullRequest.project, pullRequest.number)
        }
        await send(.showMessage(.success(isMerge ? "Pull request merged" : "Pull request closed", id: messageID)))
        // Consequence of an explicit action, so it refreshes even when
        // background refresh is off.
        await send(
          .worktreeInfoEvent(
            .repositoryPullRequestRefresh(repositoryRootURL: repoRoot, worktreeIDs: worktreeIDs, trigger: .manual)))
        await send(.delayedPullRequestRefresh(worktree.id))
      } catch {
        await send(
          ForgeDispatch.failure(
            "\(pullRequest.numberSigil)\(pullRequest.number) was not \(isMerge ? "merged" : "closed")",
            error.localizedDescription, id: messageID))
      }
    }
  }
}

extension Dictionary where Key == Repository.ID, Value == RepositoriesFeature.PendingPullRequestRefresh {
  mutating func queuePullRequestRefresh(
    repositoryID: Repository.ID,
    repositoryRootURL: URL,
    worktreeIDs: [Worktree.ID],
    trigger: WorktreeInfoWatcherClient.RefreshTrigger,
  ) {
    if var pending = self[repositoryID] {
      var seenWorktreeIDs = Set(pending.worktreeIDs)
      for worktreeID in worktreeIDs where seenWorktreeIDs.insert(worktreeID).inserted {
        pending.worktreeIDs.append(worktreeID)
      }
      // A manual request anywhere in the merge wins, so the coalesced replay is
      // never suppressed by the background-refresh gate.
      if trigger == .manual {
        pending.trigger = .manual
      }
      self[repositoryID] = pending
    } else {
      self[repositoryID] = RepositoriesFeature.PendingPullRequestRefresh(
        repositoryRootURL: repositoryRootURL,
        worktreeIDs: worktreeIDs,
        trigger: trigger,
      )
    }
  }
}
