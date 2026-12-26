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
  /// Matches so far; nil until Ghostty reports on the needle it was sent.
  private(set) var total: Int?
  /// The current match, counted from the newest (0) to the oldest.
  var selected: Int?
  /// One-shot: the find field takes the keyboard once and clears this, so a
  /// remount or a new count never pulls focus out of the terminal.
  var wantsFocus = true

  @ObservationIgnored private let clock: any Clock<Duration>
  @ObservationIgnored private let performBindingAction: (String) -> Void
  /// The typed text Ghostty does not have yet.
  private(set) var pendingSearch: Task<Void, Never>?
  /// The needle Ghostty has, folded the way it compares: it ignores ASCII case,
  /// and reports nothing for a needle it already has.
  @ObservationIgnored private var sentNeedle: [UInt8] = []
  @ObservationIgnored private var heldNavigation: GhosttySearchDirection?
  @ObservationIgnored private var heldNavigationExpiry: Task<Void, Never>?

  init(clock: any Clock<Duration>, performBindingAction: @escaping (String) -> Void) {
    self.clock = clock
    self.performBindingAction = performBindingAction
  }

  func search(for needle: String) {
    guard needle != self.needle else { return }
    self.needle = needle
    cancelPending()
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

  /// Ghostty drops a step taken before it has found a match, so one waits for
  /// the first. Ghostty never says that a search found nothing for good, so the
  /// wait is short: output much later must not scroll the terminal.
  func navigate(_ direction: GhosttySearchDirection) {
    sendPendingSearch()
    cancelPending()
    guard (total ?? 0) == 0 else {
      performBindingAction(direction.bindingAction)
      return
    }
    heldNavigation = direction
    heldNavigationExpiry = Task { [weak self, clock] in
      try? await clock.sleep(for: .seconds(1))
      guard !Task.isCancelled else { return }
      self?.heldNavigation = nil
    }
  }

  func report(total: Int?) {
    self.total = total
    guard let total, total > 0, let direction = heldNavigation else { return }
    cancelPending()
    performBindingAction(direction.bindingAction)
  }

  /// Ghostty answers with its end action, which drops this search.
  func end() {
    performBindingAction("end_search")
  }

  func cancelPending() {
    pendingSearch?.cancel()
    pendingSearch = nil
    heldNavigationExpiry?.cancel()
    heldNavigationExpiry = nil
    heldNavigation = nil
  }

  private func sendPendingSearch() {
    guard pendingSearch != nil else { return }
    cancelPending()
    let folded = needle.utf8.map { (65...90).contains($0) ? $0 + 32 : $0 }
    if folded != sentNeedle {
      sentNeedle = folded
      // The previous needle's counts say nothing about this one.
      total = nil
      selected = nil
    }
    performBindingAction("search:\(needle)")
  }
}
