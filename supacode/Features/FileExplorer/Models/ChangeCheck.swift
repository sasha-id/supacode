import Foundation

/// What is known of the changes in one worktree. The date is that of git's last answer.
nonisolated enum ChangeCheck: Equatable, Sendable {
  /// For the first time, again after a pause or a failure, or for longer than usual.
  case checking(previous: Date?)
  case done(Date)
  case failed(lastGood: Date?)

  var answeredAt: Date? {
    switch self {
    case .checking(let date), .failed(let date): date
    case .done(let date): date
    }
  }
}
