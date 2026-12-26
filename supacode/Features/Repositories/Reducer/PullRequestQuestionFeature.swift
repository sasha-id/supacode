import ComposableArchitecture
import SupacodeSettingsShared

/// The question before merging or closing a pull request. The parent acts on `confirmTapped`; nothing else merges or
/// closes.
@Reducer
struct PullRequestQuestionFeature {
  @ObservableState
  struct State: Equatable {
    enum Kind: Equatable {
      case merge, close
    }

    let kind: Kind
    let worktreeID: Worktree.ID
    /// As it was when the question opened.
    let pullRequest: ForgePullRequest
    let repositoryName: String
    let method: PullRequestMergeStrategy
    var capabilities: ForgeCapabilities = .github
  }

  enum Action: Equatable {
    case cancelTapped
    case confirmTapped
  }

  @Dependency(\.dismiss) private var dismiss

  var body: some Reducer<State, Action> {
    Reduce { _, action in
      switch action {
      case .cancelTapped:
        return .run { _ in await dismiss() }
      case .confirmTapped:
        return .none
      }
    }
  }
}

extension PullRequestQuestionFeature.State {
  var title: String {
    let name = "\(capabilities.vocabulary.noun.lowercased()) \(number)"
    switch kind {
    case .merge: return "Merge \(name)\(pullRequest.baseRefName.map { " into \($0)" } ?? "")?"
    case .close: return "Close \(name) without merging?"
    }
  }

  var text: String {
    switch kind {
    case .merge:
      return [unfinished, "This cannot be undone from Supacode."].compactMap(\.self).joined(separator: " ")
    case .close:
      return "“\(pullRequest.title)” in \(repositoryName). "
        + "Its branch and worktree stay, and it can be opened again in the browser."
    }
  }

  var confirmTitle: String {
    switch kind {
    case .merge: unfinished == nil ? "Merge \(number)" : "Merge Anyway"
    case .close: "Close \(number)"
    }
  }

  /// Merging before every check passed never answers to Return.
  var isUnfinished: Bool { unfinished != nil }

  var methodTitle: String {
    switch method {
    // Where rebasing cannot be chosen, plain merging uses the project's own method.
    case .merge: capabilities.mergeStrategies.contains(.rebase) ? "Merge commit" : "As set in the project"
    case .squash: "Squash and merge"
    case .rebase: "Rebase and merge"
    }
  }

  var checks: String? {
    let checks = breakdown
    let parts = [
      checks.failed > 0 ? "\(checks.failed) failed" : nil,
      checks.unfinished > 0 ? "\(checks.unfinished) still running" : nil,
      checks.passed > 0 ? "\(checks.passed) passed" : nil,
    ]
    let text = parts.compactMap(\.self).joined(separator: ", ")
    return text.isEmpty ? nil : text
  }

  var checksStatus: ActivityStatus? {
    breakdown.failed > 0 ? .failed : breakdown.unfinished > 0 ? .working : nil
  }

  private var number: String { "\(pullRequest.numberSigil)\(pullRequest.number)" }

  private var breakdown: PullRequestCheckBreakdown {
    PullRequestCheckBreakdown(checks: pullRequest.statusCheckRollup?.checks ?? [])
  }

  private var unfinished: String? {
    let checks = breakdown
    let parts = [
      checks.failed == 0 ? nil : checks.failed == 1 ? "One check failed." : "\(checks.failed) checks failed.",
      checks.unfinished == 0
        ? nil
        : checks.unfinished == 1 ? "One check has not finished." : "\(checks.unfinished) checks have not finished.",
    ]
    let text = parts.compactMap(\.self).joined(separator: " ")
    return text.isEmpty ? nil : text
  }
}
