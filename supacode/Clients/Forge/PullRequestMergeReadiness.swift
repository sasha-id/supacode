import Foundation
import SupacodeSettingsShared

nonisolated enum PullRequestMergeBlockingReason: Equatable, Hashable {
  case mergeConflicts
  case changesRequested
  case checksFailed(Int)
  /// Forge-reported block outside the shared vocabulary, carrying the forge's
  /// own prose (e.g. GitLab's "Not approved").
  case other(String)

  func text(base: String?) -> String {
    switch self {
    case .mergeConflicts: "Conflicts with \(base ?? "the base branch")"
    case .changesRequested: "A reviewer asked for changes"
    case .checksFailed(let count): count == 1 ? "1 check failed" : "\(count) checks failed"
    case .other(let reason): reason
    }
  }

  var mark: KitMark {
    switch self {
    case .mergeConflicts, .other: .icon(.warning)
    case .changesRequested: .icon(.eye)
    case .checksFailed: .status(.failed)
    }
  }
}

nonisolated struct PullRequestMergeReadiness: Equatable, Hashable {
  enum Assessment: Equatable, Hashable {
    case mergeable
    // The forge has not confirmed mergeability yet; "not yet", never a red block.
    case checking
    case blocked(PullRequestMergeBlockingReason)
  }

  /// Everything that is in the way, the heaviest first.
  let reasons: [PullRequestMergeBlockingReason]
  let assessment: Assessment

  init(pullRequest: ForgePullRequest) {
    let mergeable = pullRequest.mergeable?.uppercased()
    let checks = pullRequest.statusCheckRollup?.checks ?? []
    let failed = PullRequestCheckBreakdown(checks: checks).failed

    var reasons: [PullRequestMergeBlockingReason] = []
    if mergeable == "CONFLICTING" || pullRequest.mergeStateStatus?.uppercased() == "DIRTY" {
      reasons.append(.mergeConflicts)
    }
    if failed > 0 { reasons.append(.checksFailed(failed)) }
    if pullRequest.reviewDecision?.uppercased() == "CHANGES_REQUESTED" { reasons.append(.changesRequested) }
    if let forgeBlockedReason = pullRequest.forgeBlockedReason { reasons.append(.other(forgeBlockedReason)) }

    self.reasons = reasons
    self.assessment = reasons.first.map(Assessment.blocked) ?? (mergeable == "MERGEABLE" ? .mergeable : .checking)
  }

  var blockingReason: PullRequestMergeBlockingReason? { reasons.first }

  var isConflicting: Bool { reasons.contains(.mergeConflicts) }

  var label: String {
    switch assessment {
    case .mergeable: "Mergeable"
    case .checking: "Checking"
    case .blocked(let reason): reason.text(base: nil)
    }
  }
}

/// The first thing the pull request pane says: whether it can be merged, and what is in the way.
nonisolated struct PullRequestVerdict: Equatable {
  struct Line: Equatable {
    var mark: KitMark?
    var text: String
  }

  let title: String
  let lines: [Line]
  /// Merge is offered. Permissive while the forge still works out mergeability.
  let canMerge: Bool

  init(pullRequest: ForgePullRequest, now: Date) {
    let readiness = PullRequestMergeReadiness(pullRequest: pullRequest)
    let checks = Self.checksLine(PullRequestCheckBreakdown(checks: pullRequest.statusCheckRollup?.checks ?? []))
    let reasons = readiness.reasons.map { Line(mark: $0.mark, text: $0.text(base: pullRequest.baseRefName)) }
    var canMerge = false

    switch pullRequest.state {
    case .merged:
      title = "Merged" + (pullRequest.mergedAt.map { " " + Self.daysAgo($0, now: now) } ?? "")
      lines = [Line(text: "The worktree is still here.")]
    case .closed:
      title = "Closed without merging"
      lines = [Line(text: "The worktree is still here.")]
    case .unknown(let state):
      title = state.capitalized
      lines = []
    case .open where pullRequest.isDraft:
      title = "Still a draft"
      // GitLab reports the draft itself as what blocks it.
      let others = reasons.filter { $0.text != "Draft" }
      let hasFailedChecks = readiness.reasons.contains { if case .checksFailed = $0 { true } else { false } }
      lines = others + (hasFailedChecks ? [] : [checks].compactMap(\.self))
    case .open:
      if let queue = PullRequestMergeQueueStatus(pullRequest: pullRequest) {
        title = Self.queueTitle(queue)
        let isStuck = queue.state == .unmergeable || queue.state == .locked
        let timeLeft = isStuck ? nil : queue.estimatedTimeToMerge.flatMap(Self.timeLeft)
        lines = timeLeft.map { [Line(text: $0)] } ?? []
      } else if !reasons.isEmpty {
        title = "Cannot be merged yet"
        lines = reasons
      } else {
        canMerge = true
        // GitHub's own rules can hold back what nothing above explains. Merge stays offered: it may only queue.
        let isHeldBack = pullRequest.mergeStateStatus?.uppercased() == "BLOCKED"
        title =
          readiness.assessment == .checking
          ? "Checking whether it can be merged" : isHeldBack ? "Not ready to merge yet" : "Ready to merge"
        let needsReview = pullRequest.reviewDecision?.uppercased() == "REVIEW_REQUIRED"
        lines = [needsReview ? Line(mark: .icon(.eye), text: "Waiting for a review") : nil, checks].compactMap(\.self)
      }
    }
    self.canMerge = canMerge
  }

  private static func checksLine(_ checks: PullRequestCheckBreakdown) -> Line? {
    if checks.unfinished > 0 {
      return Line(mark: .status(.working), text: "\(count(checks.unfinished, "check")) running")
    }
    return checks.passed > 0 ? Line(mark: .icon(.check), text: "\(count(checks.passed, "check")) passed") : nil
  }

  private static func queueTitle(_ queue: PullRequestMergeQueueStatus) -> String {
    if queue.state == .unmergeable || queue.state == .locked { return queue.summary }
    let words = ["First", "Second", "Third", "Fourth", "Fifth", "Sixth", "Seventh", "Eighth", "Ninth", "Tenth"]
    let index = queue.position - 1
    return words.indices.contains(index) ? "\(words[index]) in the queue" : "Number \(queue.position) in the queue"
  }

  private static func timeLeft(_ seconds: Int) -> String? {
    guard seconds > 0 else { return nil }
    let minutes = (seconds + 30) / 60
    if minutes == 0 { return "Less than a minute left" }
    return "About \(minutes < 60 ? count(minutes, "minute") : count((minutes + 30) / 60, "hour")) left"
  }

  private static func daysAgo(_ date: Date, now: Date) -> String {
    let days = Int(now.timeIntervalSince(date)) / 86_400
    return days < 1 ? PullRequestLookup.ago(date, now: now) : "\(count(days, "day")) ago"
  }

  private static func count(_ number: Int, _ noun: String) -> String {
    "\(number) \(noun)\(number == 1 ? "" : "s")"
  }
}

/// What the pane says when there is no pull request to show.
nonisolated struct PullRequestEmptyPage: Equatable {
  enum Action: Equatable {
    case checkAgain, tryAgain, signIn, settings, repositorySettings
  }

  let title: String
  var text: String?
  var isWarning = false
  var actions: [Action] = []

  /// A look in the background changes nothing here, so the page stays calm; only the first one says "Checking".
  init(
    noun: String = "pull request", isRemote: Bool = false, isDisabled: Bool = false, isChecking: Bool = false,
    lookup: PullRequestLookup?, now: Date
  ) {
    let none = "No \(noun)"
    if isRemote {
      self.init(title: none, text: "Pull requests aren't available for remote repositories.")
      return
    }
    if isDisabled {
      self.init(title: none, text: "Git hosting is turned off.", actions: [.settings])
      return
    }
    guard let lookup else {
      self =
        isChecking
        ? Self(title: "Checking for a \(noun)")
        : Self(title: none, text: "Not checked yet.", actions: [.checkAgain])
      return
    }
    let problem: String
    var actions: [Action] = [.tryAgain]
    switch lookup.outcome {
    case .loaded:
      self.init(title: none, text: "This branch has none yet.", actions: [.checkAgain])
      return
    case .noHost:
      self.init(title: none, text: "This repository has no code host the app knows.", actions: [.checkAgain])
      return
    case .turnedOff:
      self.init(title: none, text: "Git hosting is turned off for this repository.", actions: [.repositorySettings])
      return
    case .noTool:
      problem = "The command line tool of the code host was not found."
      actions = [.settings, .tryAgain]
    case .signedOut:
      problem = "You are signed out of the code host."
      actions = [.signIn, .tryAgain]
    case .failed(let message):
      problem = message
    }
    let last = lookup.succeededAt.map { " Last checked \(PullRequestLookup.ago($0, now: now))." } ?? ""
    self.init(title: "Could not load the \(noun)", text: problem + last, isWarning: true, actions: actions)
  }

  private init(title: String, text: String? = nil, isWarning: Bool = false, actions: [Action] = []) {
    self.title = title
    self.text = text
    self.isWarning = isWarning
    self.actions = actions
  }
}

nonisolated extension PullRequestLookup {
  /// "just now", "4m ago", "2h ago", "3d ago".
  static func ago(_ date: Date, now: Date) -> String {
    let minutes = Int(now.timeIntervalSince(date)) / 60
    switch minutes {
    case ..<1: return "just now"
    case ..<60: return "\(minutes)m ago"
    case ..<1440: return "\(minutes / 60)h ago"
    default: return "\(minutes / 1440)d ago"
    }
  }
}
