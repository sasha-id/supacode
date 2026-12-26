import Observation

enum GhosttySearchDirection {
  case next
  case previous

  // Ghostty wraps at both ends itself.
  var bindingAction: String {
    switch self {
    case .next:
      return "navigate_search:next"
    case .previous:
      return "navigate_search:previous"
    }
  }
}

/// One surface's active search, owned by its bridge: it exists exactly while
/// the find bar shows. The needle flows only from here to Ghostty, and the
/// counts only from Ghostty to here.
@MainActor
@Observable
final class GhosttySurfaceSearch {
  private(set) var needle = ""
  /// Matches so far; 0 once Ghostty has searched and found none.
  var total: Int?
  /// The current match, counted from the newest (0) to the oldest.
  var selected: Int?
  /// One-shot: the find field takes the keyboard once and clears this, so a
  /// remount or a new count never pulls focus out of the terminal.
  var wantsFocus = true

  @ObservationIgnored private let clock: any Clock<Duration>
  @ObservationIgnored private let performBindingAction: (String) -> Void
  @ObservationIgnored private var pendingSearch: Task<Void, Never>?

  init(clock: any Clock<Duration>, performBindingAction: @escaping (String) -> Void) {
    self.clock = clock
    self.performBindingAction = performBindingAction
  }

  func search(for needle: String) {
    guard needle != self.needle else { return }
    self.needle = needle
    cancelPendingSearch()
    // Short needles match nearly everywhere, so they wait for more typing.
    let delay: Duration? = needle.isEmpty || needle.count >= 3 ? nil : .milliseconds(300)
    pendingSearch = Task { [weak self, clock] in
      if let delay {
        try? await clock.sleep(for: delay)
      }
      guard !Task.isCancelled else { return }
      self?.sendPendingSearch()
    }
  }

  func navigate(_ direction: GhosttySearchDirection) {
    sendPendingSearch()
    performBindingAction(direction.bindingAction)
  }

  /// Ghostty answers with its end action, which drops this search.
  func end() {
    performBindingAction("end_search")
  }

  func cancelPendingSearch() {
    pendingSearch?.cancel()
    pendingSearch = nil
  }

  private func sendPendingSearch() {
    guard pendingSearch != nil else { return }
    cancelPendingSearch()
    performBindingAction("search:\(needle)")
  }
}
