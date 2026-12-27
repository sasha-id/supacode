import ComposableArchitecture
import Foundation
import OrderedCollections
import SupacodeSettingsShared

extension RepositoriesFeature {
  /// A shorter period for archived worktrees: asks about those it deletes at once, then hands the period to settings.
  /// The deleting itself is `autoDeleteExpiredArchivedWorktrees`, with the orders approved here.
  var archiveExpiryReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .shorterArchivePeriodRequested(let period, let hasChanged):
        var question = DeletionQuestionFeature.State(targets: state.expiredArchives(after: period, now: now), in: state)
        guard !question.items.isEmpty else { return accept(period, state: &state) }
        question.archivePeriod = period
        question.hasChanged = hasChanged
        for index in question.items.indices {
          question.items[index].repositoryName = state.repositoryName(for: question.items[index].target.repositoryID)
        }
        state.expiryQuestion = question
        return .send(.expiryQuestion(.presented(.checkLosses)))

      case .expiryQuestion(.presented(.delegate(.delete))):
        guard let question = state.expiryQuestion, let period = question.archivePeriod else { return .none }
        state.expiryQuestion = nil
        let current = DeletionQuestionFeature.State(targets: state.expiredArchives(after: period, now: now), in: state)
        guard current.items.map(\.target) == question.items.map(\.target), !current.doesMore(than: question) else {
          return .send(.shorterArchivePeriodRequested(period, hasChanged: true))
        }
        for item in question.items {
          state.approvedExpiries[item.id] = DeletionOrder(
            worktree: item.worktree, deletesBranch: item.target.deletesBranch, confirmed: item.details)
        }
        return accept(period, state: &state)

      case .automaticDeletionKept(let order, let repositoryID, let detail):
        let isMerged = order.mergedBranch != nil
        let id = order.worktree.id
        guard state.worktree(for: id) != nil, isMerged || state.isWorktreeArchived(id) else { return .none }
        // Or every check would say it again.
        if !isMerged { state.restartArchivePeriod(of: id, in: repositoryID, at: now) }
        state.show(
          .failure(
            "\(DeeplinkQuestion.oneLine(order.worktree.name)) \(isMerged ? "was merged" : "stays archived")",
            id: .init("delete", id), detail: detail,
            action: .delete(.init(worktreeID: id, repositoryID: repositoryID))))
        return .none

      default:
        return .none
      }
    }
  }

  /// For a deletion nobody is asked about. It looks first, because the delete script must not run where the worktree
  /// stays.
  func deleteAutomatically(_ order: DeletionOrder, in repositoryID: Repository.ID) -> Effect<Action> {
    @Shared(.settingsFile) var settingsFile
    var order = order
    order.deletesBranch = settingsFile.global.deleteBranchOnDeleteWorktree
    let client = gitClient(for: order.worktree)
    return .run { [order] send in
      var order = order
      do {
        var verdict = try await client.deletionVerdict(order)
        if order.mergedBranch == nil, case .unsavedWork(let work?) = verdict, work.unpushedCommits.count > 0 {
          do {
            order.mergedCommit = try await mergedCommit(of: order.worktree)
          } catch {
            // Offline, nothing is known about a merge: the next check asks again.
            if case .failed = PullRequestLookup.Outcome(error) { return }
          }
          if order.mergedCommit != nil { verdict = try await client.deletionVerdict(order) }
        }
        switch verdict {
        case .unsavedWork(let work):
          await send(.automaticDeletionKept(order, repositoryID, detail: DeletionDetails.whyKept(work)))
        case .proceed(let checked, _, _) where checked.isMissing:
          // Its disk may only be unplugged.
          await send(.automaticDeletionKept(order, repositoryID, detail: "Not deleted, its folder is missing"))
        case .proceed, .moreLosses:
          await send(.deleteSidebarItemConfirmed(order.worktree.id, repositoryID, order: order))
        case .otherBranch: break
        }
      } catch {
        await send(.automaticDeletionKept(order, repositoryID, detail: error.localizedDescription))
      }
    }
  }

  /// Asked for here, because archived rows are left out when pull requests are loaded.
  private func mergedCommit(of worktree: Worktree) async throws -> String? {
    let root = worktree.repositoryRootURL
    guard worktree.host == nil, let forgeID = await forgeRegistry.resolveForgeID(root, nil),
      let forge = forgeRegistry.client(forgeID), let project = await forge.resolveProject(root)
    else { return nil }
    let pullRequest = try await forge.fetchSummaries(project, [worktree.name])[worktree.name]
    return pullRequest?.state == .merged ? pullRequest?.headCommitID : nil
  }

  private func accept(_ period: AutoDeletePeriod, state: inout State) -> Effect<Action> {
    // What the question could not name, such as in a repository that is not loaded, gets the whole new period.
    for archived in state.sidebar.archivedWorktrees
    where archived.archivedAt <= period.cutoff(at: now) && state.approvedExpiries[archived.worktreeID] == nil {
      state.restartArchivePeriod(of: archived.worktreeID, in: archived.repositoryID, at: now)
    }
    return .send(.delegate(.archivePeriodAccepted(period)))
  }
}

extension RepositoriesFeature.State {
  fileprivate func expiredArchives(
    after period: AutoDeletePeriod, now: Date
  ) -> [RepositoriesFeature.DeleteWorktreeTarget] {
    sidebar.archivedWorktrees.compactMap { archived in
      guard archived.archivedAt <= period.cutoff(at: now),
        repositories[id: archived.repositoryID]?.isGitRepository == true,
        let target = checkedForDeletion(
          .init(worktreeID: archived.worktreeID, repositoryID: archived.repositoryID)),
        let worktree = target.worktree, !isMainWorktree(worktree)
      else { return nil }
      return target
    }
  }

  /// The automatic delete leaves an archived worktree alone for one more period.
  mutating func restartArchivePeriod(of worktreeID: Worktree.ID, in repositoryID: Repository.ID, at now: Date) {
    approvedExpiries[worktreeID] = nil
    _ = $sidebar.withLock { sidebar in
      sidebar.sections[repositoryID]?.buckets[.archived]?.items[worktreeID]?.archivedAt = now
    }
  }
}

extension DeletionDetails {
  /// "Not deleted, 3 uncommitted changes, 1 commit only here".
  static func whyKept(_ work: Self?) -> String {
    guard let work else { return "Not deleted, it could not be checked for unsaved work" }
    var parts = ["Not deleted"]
    if work.changedFiles.count > 0 { parts.append(work.changedFiles.count.counted("uncommitted change")) }
    if work.unpushedCommits.count > 0 { parts.append("\(work.unpushedCommits.count.counted("commit")) only here") }
    if work.hasUncheckedSubmodules { parts.append("unpushed commits in a submodule") }
    return parts.joined(separator: ", ")
  }
}
