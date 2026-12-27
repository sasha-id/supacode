import Foundation
import SupacodeSettingsShared

struct PendingWorktree: Identifiable, Equatable {
  let id: Worktree.ID
  let repositoryID: Repository.ID
  var progress: WorktreeCreationProgress
  var stepStarts = WorktreeCreationStepStarts()
  /// Transient pin intent. Pending ids are throwaway, so the pin never enters
  /// the persisted buckets; on success it lands on the real worktree id.
  var pinned: Bool
  /// Carried across the pending → real swap so a backgrounded creation skips both
  /// the selection and the terminal focus once the worktree materializes.
  var background: Bool
  /// The branch existed before this creation, so cancelling must leave it alone.
  let reusesExistingBranch: Bool
  /// Why the creation failed; the row then stays until it is edited or dismissed.
  var failure: RowFailure?
  /// What was typed, to open the prompt again with it. `nil` when no prompt was used.
  var draft: WorktreeCreationPromptFeature.State?
  /// The link's question that was answered. Only the setup script it showed may run.
  let linkQuestion: DeeplinkQuestion?
  let startedAt: Date?

  init(
    id: Worktree.ID,
    repositoryID: Repository.ID,
    progress: WorktreeCreationProgress,
    background: Bool = false,
    pinned: Bool = false,
    reusesExistingBranch: Bool = false,
    draft: WorktreeCreationPromptFeature.State? = nil,
    linkQuestion: DeeplinkQuestion? = nil,
    startedAt: Date? = nil
  ) {
    self.id = id
    self.repositoryID = repositoryID
    self.progress = progress
    self.background = background
    self.pinned = pinned
    self.reusesExistingBranch = reusesExistingBranch
    self.draft = draft
    self.linkQuestion = linkQuestion
    self.startedAt = startedAt
  }
}
