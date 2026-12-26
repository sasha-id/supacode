import Foundation

/// A worktree that is made or deleted and so has no terminal to show yet, or no more.
struct WorktreeLoadingInfo: Equatable {
  enum Kind: Equatable {
    case creating
    case removing(isFolder: Bool)
  }

  let worktreeID: Worktree.ID
  let name: String
  let repositoryName: String?
  let kind: Kind
}

/// The steps of a creation the app can tell apart.
nonisolated enum WorktreeCreationStep: CaseIterable, Hashable, Sendable {
  case prepare, fetch, create, open

  init(_ stage: WorktreeCreationStage) {
    switch stage {
    case .loadingLocalBranches, .choosingWorktreeName, .checkingRepositoryMode, .resolvingBaseReference: self = .prepare
    case .fetchingOrigin: self = .fetch
    case .creatingWorktree: self = .create
    }
  }
}

/// When each step began. In memory only and without a part in equality: it is a clock, not a state.
struct WorktreeCreationStepStarts: Equatable {
  private(set) var dates: [WorktreeCreationStep: Date] = [:]

  mutating func record(_ step: WorktreeCreationStep, at now: Date) {
    if dates[step] == nil { dates[step] = now }
  }

  static func == (lhs: Self, rhs: Self) -> Bool { true }
}

/// What the page of a creation says about its steps.
struct WorktreeCreationSteps: Equatable {
  enum State: Equatable {
    case done, current, next
  }

  struct Item: Equatable, Identifiable {
    let step: WorktreeCreationStep
    let title: String
    let state: State
    /// `nil` when nobody saw it begin.
    var start: Date?
    /// `nil` while it lasts.
    var end: Date?

    var id: WorktreeCreationStep { step }
  }

  let items: [Item]
  let start: Date?
  /// When it failed.
  let end: Date?

  /// Without `pending` the worktree is there and waits for its terminal.
  init(_ pending: PendingWorktree?) {
    let progress = pending?.progress
    let dates = pending?.stepStarts.dates ?? [:]
    let current = progress.map { WorktreeCreationStep($0.stage) } ?? .open
    let end = pending?.failure?.since
    // Known only once it begins: most creations fetch nothing.
    let steps = WorktreeCreationStep.allCases.filter { $0 != .fetch || current == .fetch || dates[.fetch] != nil }
    let position = steps.firstIndex(of: current) ?? 0
    self.items = steps.enumerated().map { index, step in
      let isDone = index < position
      let next = steps.dropFirst(index + 1).first
      return Item(
        step: step,
        title: Self.title(of: step, progress: progress),
        state: isDone ? .done : index == position ? .current : .next,
        start: dates[step],
        end: isDone ? next.flatMap { dates[$0] } : index == position ? end : nil
      )
    }
    self.start = dates.values.min()
    self.end = end
  }

  /// "Step 2 of 3".
  var position: String {
    let index = items.firstIndex { $0.state == .current } ?? 0
    return "Step \(index + 1) of \(items.count)"
  }

  var currentTitle: String { items.first { $0.state == .current }?.title ?? "" }

  private static func title(of step: WorktreeCreationStep, progress: WorktreeCreationProgress?) -> String {
    switch step {
    case .prepare: return "Read the branches"
    case .fetch: return "Fetch from \(progress?.fetchRemoteName ?? "the remote")"
    case .create:
      let count = (progress?.ignoredFilesToCopyCount ?? 0) + (progress?.untrackedFilesToCopyCount ?? 0)
      guard count > 0 else { return "Create the worktree" }
      return "Create the worktree and copy \(count) file\(count == 1 ? "" : "s")"
    case .open: return "Open the terminal"
    }
  }

  /// "0:48".
  nonisolated static func clock(_ interval: TimeInterval) -> String {
    let seconds = max(0, Int(interval))
    let rest = seconds % 60
    return "\(seconds / 60):\(rest < 10 ? "0" : "")\(rest)"
  }

  /// "47s", "2m 5s".
  nonisolated static func duration(_ interval: TimeInterval) -> String {
    let seconds = max(0, Int(interval))
    return seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
  }
}
