import Foundation

/// What an agent, a tab or a worktree is doing. Declared most urgent first; the
/// last four describe the worktree itself and never come from an agent.
public nonisolated enum ActivityStatus: String, CaseIterable, Sendable {
  case waiting
  case failed
  case working
  /// Done, and the user has not looked at the tab yet.
  case finished
  case idle
  case creating
  case archiving
  case deleting
  case missing

  public var title: String {
    switch self {
    case .waiting: "Needs you"
    case .failed: "Failed"
    case .working: "Working"
    case .finished: "Finished"
    case .idle: "Idle"
    case .creating: "Creating"
    case .archiving: "Archiving"
    case .deleting: "Deleting"
    case .missing: "Folder missing"
    }
  }

  /// Counts towards the bell and the Dock number. Finished work never does.
  public var needsAttention: Bool { self == .waiting || self == .failed }

  /// Belongs to the Working group and count: an agent, a script, or the
  /// worktree being made or removed.
  public var isBusy: Bool {
    switch self {
    case .working, .creating, .archiving, .deleting: true
    case .waiting, .failed, .finished, .idle, .missing: false
    }
  }

  /// Position in `allCases`: lower is more urgent.
  public var urgency: Int {
    switch self {
    case .waiting: 0
    case .failed: 1
    case .working: 2
    case .finished: 3
    case .idle: 4
    case .creating: 5
    case .archiving: 6
    case .deleting: 7
    case .missing: 8
    }
  }
}

/// A status and the moment it began. In memory only; `since` is nil when the app
/// never saw the state begin (a restored agent, a missing folder).
public nonisolated struct ActivityState: Hashable, Sendable {
  public var status: ActivityStatus
  public var since: Date?

  public init(_ status: ActivityStatus, since: Date? = nil) {
    self.status = status
    self.since = since
  }

  public static let idle = Self(.idle)

  /// Reduces agents to a tab and tabs to a worktree: the most urgent status
  /// wins, with the longest-running start among those that share it.
  public static func mostUrgent(_ states: some Sequence<Self>) -> Self {
    states.min { $0.isMoreUrgent(than: $1) } ?? .idle
  }

  /// Urgency first, then the longest wait. An unknown start sorts last.
  public func isMoreUrgent(than other: Self) -> Bool {
    if status != other.status { return status.urgency < other.status.urgency }
    return (since ?? .distantFuture) < (other.since ?? .distantFuture)
  }
}

/// The sidebar's filter chips.
public nonisolated enum StatusFilter: CaseIterable, Hashable, Sendable {
  case all
  case waiting
  case failed
  case working
  case finished

  public func includes(_ status: ActivityStatus) -> Bool {
    switch self {
    case .all: true
    case .waiting: status == .waiting
    case .failed: status == .failed
    case .working: status.isBusy
    case .finished: status == .finished
    }
  }
}

/// Worktrees per filter chip: for the whole sidebar, one repository or one name group.
public nonisolated struct StatusCounts: Equatable, Sendable {
  public private(set) var total = 0
  public private(set) var waiting = 0
  public private(set) var failed = 0
  public private(set) var working = 0
  public private(set) var finished = 0

  public init(_ statuses: some Sequence<ActivityStatus> = []) {
    for status in statuses { add(status) }
  }

  public mutating func add(_ status: ActivityStatus) {
    total += 1
    switch status {
    case .waiting: waiting += 1
    case .failed: failed += 1
    case .working, .creating, .archiving, .deleting: working += 1
    case .finished: finished += 1
    case .idle, .missing: break
    }
  }

  public subscript(filter: StatusFilter) -> Int {
    switch filter {
    case .all: total
    case .waiting: waiting
    case .failed: failed
    case .working: working
    case .finished: finished
    }
  }
}
