import Observation
import SupacodeSettingsShared

/// Live, observable chrome a content contributes to its tab in the strip: its
/// mark, its agents, progress, title, and read-only input state. Owned by the
/// content so content-specific state never leaks into the layout reducer; the
/// strip reads it as an observable leaf, bounding invalidation to one tab.
@MainActor
protocol TabChrome: AnyObject {
  /// The most urgent agent of the tab.
  var agent: AgentStatus? { get }
  /// The tab's mark: its agents and programs, most urgent first. The strip reads
  /// it even while hidden, so it is written only when it changes.
  var status: ActivityStatus { get }
  /// The mark and since when.
  var activity: ActivityState { get }
  /// How the tab's program ended, when the tab stays to show it.
  var ending: TabEnding? { get }
  /// Progress of the tab's program; a hidden strip keeps the last one it showed.
  var presentedProgress: TerminalTabProgressDisplay? { get }
  /// Whether the terminal refuses input (a completed blocking script's parked
  /// shell).
  var isReadOnly: Bool { get }
  /// The title the content last reported, nil until it reports one. Agent TUIs
  /// rewrite it several times a second, which is why it lives here instead of
  /// in the layout reducer.
  var reportedTitle: String? { get }
  /// A bounded-rate presentation of the report; persistence uses the raw title.
  var presentedTitle: String? { get }
  /// Whether a strip is showing this tab, and as its selection. Chrome that
  /// throttles its presentation uses it to pause while hidden.
  func setPresentation(active: Bool, selected: Bool)
}

extension TabChrome {
  var agent: AgentStatus? { nil }
  var ending: TabEnding? { nil }
  var presentedProgress: TerminalTabProgressDisplay? { nil }
  // Content kinds that never report a title fall back to the layout's own.
  var reportedTitle: String? { nil }
  var presentedTitle: String? { reportedTitle }
  var status: ActivityStatus { activity.status }
  var activity: ActivityState { .idle }
  // Chrome with no presentation of its own has nothing to pause.
  func setPresentation(active: Bool, selected: Bool) {}

  /// The agent behind `status`, nil when the status comes from a program or the worktree.
  func agentName(showing status: ActivityStatus) -> String? {
    agent.flatMap { $0.state.status == status ? $0.agent.displayName : nil }
  }
}

/// Resolves what a tab shows, and what the layout should store for it, from the
/// layout's own title and the content's live report.
@MainActor
enum TabTitle {
  /// The title the record persists: the content's live report when it has one,
  /// else what the layout already holds. A locked (blocking-script) tab owns
  /// its title for its whole life, so a shell report never reaches it. The
  /// user's override is deliberately excluded — it persists in its own field,
  /// and folding it in here would make clearing it restore the override text.
  static func stored(for tab: TabItem, chrome: (any TabChrome)?) -> String {
    guard !tab.isLocked, let reported = chrome?.reportedTitle, !reported.isEmpty else {
      return tab.title
    }
    return reported
  }

  /// What the tab displays: a user override wins over the reported title.
  static func resolved(for tab: TabItem, chrome: (any TabChrome)?) -> String {
    if let customTitle = tab.customTitle { return customTitle }
    guard !tab.isLocked, let title = chrome?.presentedTitle, !title.isEmpty else {
      return tab.title
    }
    return title
  }

  static func resolved(for tab: TabItem, runtime: ContentRuntime) -> String {
    resolved(for: tab, chrome: runtime.content(for: tab.content.id)?.chrome)
  }
}

/// Terminal chrome, written by the content host and the agent-presence
/// fan-out. Survives hibernation because the owning `TerminalContent` does.
@MainActor
@Observable
final class TerminalTabChrome: TabChrome {
  var agent: AgentStatus? {
    didSet { updateStatus() }
  }
  private(set) var status = ActivityStatus.idle
  var ending: TabEnding? {
    didSet { updateStatus() }
  }
  @ObservationIgnored var isScriptRunning = false {
    didSet { updateStatus() }
  }
  @ObservationIgnored var progress: TerminalTabProgressDisplay? {
    didSet {
      updateStatus()
      if presentationActive { publishProgress() }
    }
  }
  private(set) var presentedProgress: TerminalTabProgressDisplay?
  var isReadOnly = false
  @ObservationIgnored var reportedTitle: String? {
    didSet {
      guard reportedTitle != oldValue, presentationActive else { return }
      publishTitleIfReady()
    }
  }
  private(set) var presentedTitle: String?
  @ObservationIgnored private let clock: any Clock<Duration>
  @ObservationIgnored private var titlePublicationTask: Task<Void, Never>?
  @ObservationIgnored private var presentationActive = true
  @ObservationIgnored private var titleSelected = false

  init(clock: any Clock<Duration> = ContinuousClock()) {
    self.clock = clock
  }

  isolated deinit {
    titlePublicationTask?.cancel()
  }

  /// Hidden strips retain reports without observing their live presentation
  /// fields. Revealing a strip catches up immediately and restarts activity.
  func setPresentation(active: Bool, selected: Bool) {
    let shouldFlush = active && (!presentationActive || (selected && !titleSelected))
    presentationActive = active
    titleSelected = selected
    if active { publishProgress() }
    if !active {
      titlePublicationTask?.cancel()
      titlePublicationTask = nil
    } else if shouldFlush, presentedTitle != reportedTitle {
      presentedTitle = reportedTitle
      publishTitleIfReady()
    }
  }

  private func publishTitleIfReady() {
    guard titlePublicationTask == nil else { return }
    presentedTitle = reportedTitle
    let clock = clock
    titlePublicationTask = Task { [weak self] in
      while !Task.isCancelled {
        do {
          try await clock.sleep(for: .milliseconds(250))
        } catch {
          return
        }
        guard let self, !Task.isCancelled else { return }
        guard self.presentedTitle != self.reportedTitle else {
          self.titlePublicationTask = nil
          return
        }
        self.presentedTitle = self.reportedTitle
      }
    }
  }

  private func publishProgress() {
    if presentedProgress != progress { presentedProgress = progress }
  }

  private func updateStatus() {
    let current = activity.status
    if status != current { status = current }
  }

  // A running program counts as work, but nothing reports when it began.
  // What an agent said last is out of date once its terminal ended.
  var activity: ActivityState {
    if let ending { return ActivityState(ending.status) }
    let agentState = agent?.state ?? .idle
    if isScriptRunning { return .mostUrgent([agentState, ActivityState(.working)]) }
    guard let progress else { return agentState }
    return .mostUrgent([agentState, ActivityState(progress.style == .error ? .failed : .working)])
  }
}
