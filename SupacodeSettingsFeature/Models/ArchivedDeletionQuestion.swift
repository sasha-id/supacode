import SupacodeSettingsShared

/// Asked before a shorter period deletes worktrees that were archived longer ago.
public struct ArchivedDeletionQuestion: Equatable, Identifiable {
  public let period: AutoDeletePeriod
  public var worktrees: [ArchivedWorktree]
  /// `nil` while they are being checked.
  public var losses: [ArchivedWorktree.ID: String]?
  public var deletesBranch: Bool
  public var isConfirming = false
  /// More would go than the question said when it was answered.
  public var hasChanged = false

  public nonisolated static let unchecked = "could not be checked"

  public var id: AutoDeletePeriod { period }
  public var canDelete: Bool { losses != nil && !isConfirming }

  public var title: String {
    worktrees.count == 1 ? "Delete 1 archived worktree now?" : "Delete \(worktrees.count) archived worktrees now?"
  }

  public var text: String {
    let isOne = worktrees.count == 1
    let days = period == .oneDay ? "1 day" : "\(period.rawValue) days"
    let files = "Uncommitted changes"
    let ignored = "ignored files such as .env"
    let losses =
      deletesBranch
      ? "\(files), \(ignored) and \(isOne ? "its local branch" : "their local branches") are lost."
      : "\(files) and \(ignored) are lost."
    return (hasChanged ? "Something changed since you were asked. " : "")
      + "\(isOne ? "It was" : "They were") archived more than \(days) ago. \(losses)"
  }

  public var deleteTitle: String { worktrees.count == 1 ? "Delete Worktree" : "Delete Worktrees" }

  /// Whether deleting now takes only what the question showed. What was accepted unchecked stays accepted.
  func covers(_ worktrees: [ArchivedWorktree], losses: [ArchivedWorktree.ID: String]) -> Bool {
    let shown = Set(self.worktrees.map(\.id))
    return worktrees.allSatisfy { worktree in
      let before = self.losses?[worktree.id] ?? Self.unchecked
      return shown.contains(worktree.id) && (before == Self.unchecked || before == losses[worktree.id])
    }
  }
}
