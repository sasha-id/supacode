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

      default:
        return .none
      }
    }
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
