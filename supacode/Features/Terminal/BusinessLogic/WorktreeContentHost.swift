import AppKit
import Dependencies
import Foundation
import GhosttyKit
import IdentifiedCollections
import Sharing
import SupacodeSettingsShared

/// Per-worktree cross-feature host on the layout engine: notifications, agent
/// presence, task status, focus and occlusion, window-tint reads, blocking
/// scripts, and dormant-session plumbing. Topology lives in `LayoutFeature`;
/// the host reads it through the injected closure and requests mutations
/// through layout actions, never directly.
@MainActor
@Observable
final class WorktreeContentHost {
  let worktree: Worktree

  // MARK: - Wiring.

  @ObservationIgnored var isSelected: () -> Bool = { false }
  /// The worktree's current pane topology; nil before hydration.
  @ObservationIgnored var layout: () -> PaneLayout? = { nil }
  /// Panes rendering in their own windows; their surfaces' activity keys off
  /// those windows, not the main one.
  @ObservationIgnored var windowedPaneIDs: () -> Set<PaneID> = { [] }
  @ObservationIgnored var paneWindow: (PaneID) -> NSWindow? = { _ in nil }
  /// Routes a topology mutation into the worktree's `LayoutFeature`.
  @ObservationIgnored var sendLayoutAction: (LayoutFeature.Action) -> Void = { _ in }
  @ObservationIgnored var onNotificationReceived: ((UUID, String, String, Bool) -> Void)?
  /// A content reported a new title, which lives on its chrome; queues a save.
  @ObservationIgnored var onReportedTitleChanged: (() -> Void)?
  /// A live terminal changed directory. The path lives on the surface, so this
  /// exists only to queue a save, which reads it back at snapshot time.
  @ObservationIgnored var onWorkingDirectoryChanged: (() -> Void)?
  @ObservationIgnored var onNotificationIndicatorChanged: (() -> Void)?
  @ObservationIgnored var onFocusChanged: ((UUID) -> Void)?
  @ObservationIgnored var onFocusedSurfaceColorChanged: (() -> Void)?
  /// The user started looking at this surface: its tab, worktree or window came
  /// to the front, with or without the keyboard focus.
  @ObservationIgnored var onSurfaceViewed: ((UUID) -> Void)?
  @ObservationIgnored var onTaskStatusChanged: ((WorktreeTaskStatus) -> Void)?
  @ObservationIgnored var onBlockingScriptCompleted: ((BlockingScriptKind, Int?, TabID?) -> Void)?
  @ObservationIgnored var onRunningScriptsChanged: (() -> Void)?
  @ObservationIgnored var onCommandPaletteToggle: (() -> Void)?
  @ObservationIgnored var onRemoteImagePasteStatus: ((RemoteImagePaste.Status) -> Void)?
  @ObservationIgnored var onSetupScriptConsumed: (() -> Void)?
  @ObservationIgnored var onSurfacesClosed: ((Set<UUID>) -> Void)?
  @ObservationIgnored var onSurfacesHibernated: ((Set<UUID>) -> Void)?
  @ObservationIgnored var onDormancyChanged: (() -> Void)?
  @ObservationIgnored var onAgentHookEvent: ((AgentHookEvent) -> Void)?
  @ObservationIgnored var onProgramStatus: ((UUID, ProgramStatusReport) -> Void)?

  var socketPath: String?
  var notificationsEnabled = true

  // MARK: - Private state.

  @ObservationIgnored private let runtime: ContentRuntime
  @ObservationIgnored private let clock: any Clock<Duration>
  @ObservationIgnored private(set) var notifications: [WorktreeTerminalNotification] = []
  /// Per-content unseen counters; the per-instance counter is the observed
  /// leaf signal, the dictionary itself must not fan out invalidation.
  @ObservationIgnored private(set) var surfaceStates: [UUID: WorktreeSurfaceState] = [:]
  @ObservationIgnored private var lastCustomNotificationAt: [UUID: any InstantProtocol<Duration>] = [:]
  @ObservationIgnored private var pendingAgentOSCNotifications: [UUID: Task<Void, Never>] = [:]
  /// What the agent on each surface last reported about itself, until it ended.
  @ObservationIgnored private var programStatuses: [UUID: ProgramStatusReport] = [:]
  @ObservationIgnored private var lastEmittedFocusSurfaceId: UUID?
  @ObservationIgnored private var viewedSurfaceID: UUID?
  /// A focus request that arrived before its surface was live (launch restore of
  /// a hibernated tab). Resolved by `applySurfaceActivity` once the focused
  /// surface is live and its window is key; it targets whatever pane is focused
  /// then, so it follows the user, and is cleared on worktree deselection.
  @ObservationIgnored private(set) var pendingFocusClaim = false
  /// Text a focus request carried while its surface was still being
  /// provisioned, bound to the content it was aimed at, so a deferred wake
  /// never eats input. The claim that resolves delivers it only when it lands
  /// on that same content and drops it otherwise.
  @ObservationIgnored private var pendingFocusText: (surfaceID: UUID, inputs: [(text: String, submit: Bool)])?
  @ObservationIgnored private(set) var isWorktreeSelected = false
  private var lastWindowIsKey: Bool?
  private var lastWindowIsVisible: Bool?
  @ObservationIgnored private var lastReportedTaskStatus: WorktreeTaskStatus?
  @ObservationIgnored private var lastTabProgressDisplays: [TabID: TerminalTabProgressDisplay?] = [:]
  /// Contents the user explicitly closed; consumed when the close completes so
  /// an unexpected zmx exit is never misread as explicit.
  @ObservationIgnored private(set) var pendingExplicitSurfaceCloseIDs: Set<UUID> = []
  /// Programmatic destroys (deeplink / CLI) that skip the alert.
  @ObservationIgnored private var bypassCloseConfirmationSurfaceIDs: Set<UUID> = []
  @ObservationIgnored private let dormantSessionWatchers = ZmxSessionWatcherRegistry()
  @ObservationIgnored private var pendingRunningScriptsProjectionEmit = false
  /// Layout-diff bookkeeping for `reconcileContentLifecycle`: the content set
  /// and its dormant subset as of the last sweep.
  @ObservationIgnored private var lastSweptContentIDs: Set<UUID> = []
  @ObservationIgnored private var lastDormantContentIDs: Set<UUID> = []
  @ObservationIgnored var hibernationAgentsBySurface: (() -> [UUID: [TerminalLayoutSnapshot.SurfaceAgentRecord]])?

  /// Tabs running (or having run) a blocking script; every mutation schedules
  /// a coalesced running-scripts emit so mid-operation states never reach TCA.
  private var blockingScripts: [TabID: BlockingScriptKind] = [:] {
    didSet { scheduleRunningScriptsProjectionEmit() }
  }
  @ObservationIgnored private var scriptStarts: [UUID: Date] = [:]
  @ObservationIgnored private var blockingScriptLaunchDirectories: [TabID: URL] = [:]
  @ObservationIgnored private var blockingScriptStarts: [TabID: any InstantProtocol<Duration>] = [:]
  @ObservationIgnored private var lastBlockingScriptTabByKind: [BlockingScriptKind: TabID] = [:]
  /// Blocking tabs whose script already finished; their parked shell must not
  /// count as busy nor confirm on close.
  @ObservationIgnored private(set) var completedBlockingScriptTabs: Set<TabID> = [] {
    didSet {
      for tabID in oldValue.symmetricDifference(completedBlockingScriptTabs) {
        terminalChrome(for: tabID)?.isReadOnly = completedBlockingScriptTabs.contains(tabID)
      }
    }
  }
  @ObservationIgnored private var pendingSetupScript: Bool

  private static let logger = SupaLogger("WorktreeContentHost")

  init(
    worktree: Worktree,
    runtime: ContentRuntime,
    clock: any Clock<Duration>,
    runSetupScript: Bool
  ) {
    self.worktree = worktree
    self.runtime = runtime
    self.clock = clock
    self.pendingSetupScript = runSetupScript
    dormantSessionWatchers.onOSCSequence = { [weak self] surfaceID, sequence in
      self?.handleDormantOSCSequence(surfaceID: surfaceID, sequence: sequence)
    }
  }

  // Standardized to match `loadFailuresByID` keys (built from
  // `standardizedFileURL.path`) so prune protection lines up.
  var repositoryID: Repository.ID {
    switch worktree.location.repositoryLocation {
    case .local(let url):
      RepositoryID(url.standardizedFileURL.path(percentEncoded: false))
    case .remote:
      worktree.location.repositoryLocation.id
    }
  }

  /// Tracked blocking tabs whose kind matches.
  func blockingScriptTabs(matching predicate: (BlockingScriptKind) -> Bool) -> [TabID] {
    blockingScripts.filter { predicate($0.value) }.map(\.key)
  }

  // MARK: - Topology reads.

  /// The focused pane's selected tab, the worktree's "current" tab.
  var focusedTab: TabItem? {
    guard let layout = layout(), let focused = layout.focusedPaneID else { return nil }
    return layout.panes[id: focused]?.selectedTab
  }

  /// The focused pane's selected tab's content id, the worktree's focused
  /// surface.
  var focusedContentID: UUID? {
    focusedTab?.content.id.rawValue
  }

  func tab(withID tabID: TabID) -> TabItem? {
    layout()?.pane(containingTab: tabID)?.tabs[id: tabID]
  }

  func tabID(containing surfaceID: UUID) -> TabID? {
    layout()?.tab(containingContent: ContentID(rawValue: surfaceID))?.tab.id
  }

  /// Every content id in the layout, live or hibernated.
  var allSurfaceIDs: [UUID] {
    layout()?.allContentIDs.map(\.rawValue) ?? []
  }

  /// A content is known while its tab exists, live or hibernated.
  func isKnownSurface(_ surfaceID: UUID) -> Bool {
    layout()?.tab(containingContent: ContentID(rawValue: surfaceID)) != nil
  }

  func hasSurfaceAnywhere(_ surfaceID: UUID) -> Bool {
    isKnownSurface(surfaceID)
  }

  /// The live surface view behind a content, nil when hibernated or unknown.
  func liveSurface(_ surfaceID: UUID) -> GhosttySurfaceView? {
    runtime.renderer(for: ContentID(rawValue: surfaceID)) as? GhosttySurfaceView
  }

  /// A content is hibernated when its tab exists but no live renderer does.
  /// Renderer existence, not the terminal cast: a non-terminal renderer is
  /// still live.
  func isDormantSurface(_ surfaceID: UUID) -> Bool {
    isKnownSurface(surfaceID) && runtime.renderer(for: ContentID(rawValue: surfaceID)) == nil
  }

  var allTabsDormant: Bool {
    guard let layout = layout(), !layout.panes.isEmpty else { return false }
    return layout.panes.allSatisfy { pane in
      pane.tabs.allSatisfy { liveSurface($0.content.id.rawValue) == nil }
    }
  }

  /// Whether a content's tab is a rendering pane's selected tab. Zoom-aware:
  /// while a pane is zoomed, every other pane is hidden.
  private func isVisibleSurface(_ surfaceID: UUID) -> Bool {
    guard let layout = layout() else { return false }
    let visiblePanes = Set(layout.tree.visibleLeaves())
    return layout.panes.contains { pane in
      visiblePanes.contains(pane.id) && pane.selectedTab?.content.id.rawValue == surfaceID
    }
  }

  private func isFocusedSurface(_ surfaceID: UUID) -> Bool {
    focusedContentID == surfaceID
  }

  /// Whether the content is the selected tab of a pane open in its own window.
  private func isInWindowedPane(_ surfaceID: UUID) -> Bool {
    guard let pane = layout()?.panes.first(where: { $0.selectedTab?.content.id.rawValue == surfaceID })
    else { return false }
    return windowedPaneIDs().contains(pane.id)
  }

  /// All five must hold for an arriving notification to be born read. A
  /// windowed pane's surface keys off its own window, not the main one.
  func isViewedSurface(_ surfaceID: UUID) -> Bool {
    guard isFocusedSurface(surfaceID) else { return false }
    if isInWindowedPane(surfaceID) {
      guard let window = liveSurface(surfaceID)?.window else { return false }
      return window.isKeyWindow && window.occlusionState.contains(.visible)
    }
    return isSelected()
      && isVisibleSurface(surfaceID)
      && lastWindowIsKey == true
      && lastWindowIsVisible == true
  }

  /// Mints the per-content unseen counter exactly once, so a woken content
  /// re-adopts its preserved counter.
  func registerSurfaceState(for surfaceID: UUID) {
    guard surfaceStates[surfaceID] == nil else { return }
    surfaceStates[surfaceID] = WorktreeSurfaceState()
  }

  // MARK: - Notifications: derived accessors.

  var hasUnseenNotification: Bool {
    surfaceStates.values.contains { $0.unseenNotificationCount > 0 }
  }

  var totalUnseenNotificationCount: Int {
    surfaceStates.values.reduce(0) { $0 + $1.unseenNotificationCount }
  }

  func hasUnseenNotification(forSurfaceID surfaceID: UUID) -> Bool {
    (surfaceStates[surfaceID]?.unseenNotificationCount ?? 0) > 0
  }

  func unseenNotificationCount(forTabID tabID: TabID) -> Int {
    guard let contentID = tab(withID: tabID)?.content.id.rawValue else { return 0 }
    return surfaceStates[contentID]?.unseenNotificationCount ?? 0
  }

  func latestUnreadNotification() -> WorktreeTerminalNotification? {
    unreadNotifications().first
  }

  func unreadNotifications() -> [WorktreeTerminalNotification] {
    notifications.filter { !$0.isRead }.sorted { $0.createdAt > $1.createdAt }
  }

  // MARK: - Notifications: commit point.

  /// The single commit point: mutate log and counter first, then emit. The
  /// received callback fires even when notifications are disabled.
  /// What an agent says stops here when the user wants only its status.
  func appendNotification(title: String, body: String, surfaceID: UUID, isFromAgent: Bool = false) {
    @Shared(.settingsFile) var settingsFile: SettingsFile
    guard settingsFile.global.richAgentNotificationsEnabled || !(isFromAgent || hasAgent(surfaceID)) else { return }
    let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !(trimmedTitle.isEmpty && trimmedBody.isEmpty) else { return }
    let isViewed = isViewedSurface(surfaceID)
    if notificationsEnabled {
      @Dependency(\.date.now) var now
      notifications.insert(
        WorktreeTerminalNotification(
          surfaceID: surfaceID,
          title: trimmedTitle,
          body: trimmedBody,
          createdAt: now,
          isRead: isViewed
        ),
        at: 0
      )
      if !isViewed {
        incrementUnseenCount(surfaceID)
      }
      trimNotificationsToLimit()
      emitNotificationStateChanged()
    }
    onNotificationReceived?(surfaceID, trimmedTitle, trimmedBody, isViewed)
  }

  private func hasAgent(_ surfaceID: UUID) -> Bool {
    programStatuses[surfaceID]?.agent != nil || hibernationAgentsBySurface?()[surfaceID] != nil
  }

  /// Custom (hook / OSC 3008 notify) source; supersedes any held OSC 9.
  func appendHookNotification(title: String, body: String, surfaceID: UUID) {
    guard isKnownSurface(surfaceID) else {
      Self.logger.debug("Dropped hook notification for unknown surface \(surfaceID) in worktree \(worktree.id)")
      return
    }
    lastCustomNotificationAt[surfaceID] = clock.now
    if let held = pendingAgentOSCNotifications.removeValue(forKey: surfaceID) {
      held.cancel()
      Self.logger.debug("Custom notification superseded a held OSC 9 for surface \(surfaceID)")
    }
    appendNotification(title: title, body: body, surfaceID: surfaceID, isFromAgent: true)
  }

  /// The agent's own OSC 9: dropped inside the post-custom suppression window,
  /// otherwise held briefly so a richer custom notify can supersede it.
  func handleAgentOSCNotification(title: String, body: String, surfaceID: UUID) {
    guard !repeatsProgramStatus(body, surfaceID: surfaceID) else { return }
    if let lastCustom = lastCustomNotificationAt[surfaceID],
      AgentSignal.elapsed(from: lastCustom, to: clock.now)
        <= .seconds(AgentSignal.oscSuppressionAfterCustom)
    {
      Self.logger.debug("Dropped OSC 9 within the custom-notification window for surface \(surfaceID)")
      return
    }
    pendingAgentOSCNotifications[surfaceID]?.cancel()
    pendingAgentOSCNotifications[surfaceID] = Task { [weak self, clock] in
      do {
        try await clock.sleep(for: .seconds(AgentSignal.oscHoldWindow))
      } catch is CancellationError {
        return
      } catch {
        Self.logger.error("OSC 9 hold sleep failed: \(error)")
        return
      }
      guard !Task.isCancelled, let self else { return }
      self.pendingAgentOSCNotifications.removeValue(forKey: surfaceID)
      guard self.isKnownSurface(surfaceID) else { return }
      self.appendNotification(title: title, body: body, surfaceID: surfaceID)
    }
  }

  // MARK: - Notifications: read and dismiss.

  func markAllNotificationsRead() {
    for index in notifications.indices {
      notifications[index].isRead = true
    }
    clearAllUnseenCounters()
    emitNotificationStateChanged()
  }

  func clearNotificationIndicator() {
    markAllNotificationsRead()
  }

  func setNotificationsEnabled(_ enabled: Bool) {
    notificationsEnabled = enabled
    if !enabled {
      markAllNotificationsRead()
    }
  }

  func markNotificationsRead(forSurfaceID surfaceID: UUID) {
    for index in notifications.indices where notifications[index].surfaceID == surfaceID {
      notifications[index].isRead = true
    }
    setUnseenCount(surfaceID, to: 0)
    emitNotificationStateChanged()
  }

  func markNotificationRead(id notificationID: WorktreeTerminalNotification.ID) {
    guard let index = notifications.firstIndex(where: { $0.id == notificationID }),
      !notifications[index].isRead
    else { return }
    notifications[index].isRead = true
    decrementUnseenCount(notifications[index].surfaceID)
    emitNotificationStateChanged()
  }

  func dismissNotification(_ notificationID: WorktreeTerminalNotification.ID) {
    guard let index = notifications.firstIndex(where: { $0.id == notificationID }) else { return }
    let removed = notifications.remove(at: index)
    if !removed.isRead {
      decrementUnseenCount(removed.surfaceID)
    }
    emitNotificationStateChanged()
  }

  func dismissReadNotifications(ofSurfaces surfaceIDs: Set<UUID>) {
    notifications.removeAll { $0.isRead && surfaceIDs.contains($0.surfaceID) }
    emitNotificationStateChanged()
  }

  /// Bounds memory and the list's cost in a long-lived worktree.
  static let notificationLimit = 200

  /// Evicts read entries before unread regardless of age, oldest first within
  /// each class. Never touches unseen counters.
  private func trimNotificationsToLimit() {
    let limit = Self.notificationLimit
    guard notifications.count > limit else { return }
    var excess = notifications.count - limit
    var kept: [WorktreeTerminalNotification] = []
    // The log is newest-first; walk oldest-first so age order decides ties.
    for entry in notifications.reversed() {
      if excess > 0, entry.isRead {
        excess -= 1
      } else {
        kept.append(entry)
      }
    }
    if excess > 0 {
      // Still over the limit means every survivor is unread; drop the oldest.
      kept.removeFirst(min(excess, kept.count))
    }
    notifications = kept.reversed()
  }

  private func incrementUnseenCount(_ surfaceID: UUID) {
    surfaceStates[surfaceID]?.unseenNotificationCount += 1
  }

  private func decrementUnseenCount(_ surfaceID: UUID) {
    guard let state = surfaceStates[surfaceID] else { return }
    state.unseenNotificationCount = max(0, state.unseenNotificationCount - 1)
  }

  private func setUnseenCount(_ surfaceID: UUID, to value: Int) {
    guard let state = surfaceStates[surfaceID], state.unseenNotificationCount != value else { return }
    state.unseenNotificationCount = value
  }

  private func clearAllUnseenCounters() {
    for state in surfaceStates.values {
      state.unseenNotificationCount = 0
    }
  }

  /// Deliberately ungated: the projection carries per-item read state, and
  /// gating broke dismiss and mark-read of already-read items.
  private func emitNotificationStateChanged() {
    onNotificationIndicatorChanged?()
  }

  // MARK: - Agent presence + context signals.

  func handleContextSignal(surfaceID: UUID, id: String, metadata: String) {
    if id == SSHReconnectLoop.connectionLostSignal {
      if worktree.host != nil, let tabID = tabID(containing: surfaceID) { handleConnectionLost(tabID: tabID) }
    } else if AgentPresenceOSC.isNotifyMetadata(metadata) {
      handleNotifySignal(surfaceID: surfaceID, id: id, metadata: metadata)
    } else {
      handlePresenceSignal(surfaceID: surfaceID, id: id, metadata: metadata)
    }
  }

  private func handlePresenceSignal(surfaceID: UUID, id: String, metadata: String) {
    switch AgentSignal.presenceEvent(
      id: id,
      metadata: metadata,
      surfaceID: surfaceID,
      surfaceExists: isKnownSurface(surfaceID),
      carriesLocalPID: worktree.host == nil
    ) {
    case .success(let event):
      onAgentHookEvent?(event)
    case .failure(.unknownSurface):
      Self.logger.debug("Dropped presence signal for unknown surface \(surfaceID)")
    case .failure(.parseFailed):
      Self.logger.warning("Dropped malformed presence signal (\(metadata.utf8.count) metadata bytes)")
    }
  }

  private func handleNotifySignal(surfaceID: UUID, id: String, metadata: String) {
    switch AgentSignal.notification(
      id: id,
      metadata: metadata,
      surfaceExists: isKnownSurface(surfaceID)
    ) {
    case .success(let resolved):
      if resolved.body.isEmpty, resolved.wireBodyByteCount > 0 {
        Self.logger.warning("Notify body decoded empty from \(resolved.wireBodyByteCount) wire bytes")
      }
      guard !repeatsProgramStatus(resolved.body, surfaceID: surfaceID) else { return }
      appendHookNotification(title: resolved.title, body: resolved.body, surfaceID: surfaceID)
    case .failure(.parseFailed):
      Self.logger.warning("Dropped malformed notify signal (\(metadata.utf8.count) metadata bytes)")
    case .failure(.unknownSurface), .failure(.empty):
      Self.logger.debug("Dropped notify signal for surface \(surfaceID)")
    }
  }

  // MARK: - Program status (OSC 7501).

  func handleProgramStatus(surfaceID: UUID, report: ProgramStatusReport) {
    guard isKnownSurface(surfaceID) else { return }
    let previous = programStatuses[surfaceID]
    let current = report.state == .clear ? nil : report
    guard current != previous else { return }
    programStatuses[surfaceID] = current
    onProgramStatus?(surfaceID, report)
    // A text still held is about the need that just ended.
    if previous?.state == .blocked || previous?.state == .error {
      pendingAgentOSCNotifications.removeValue(forKey: surfaceID)?.cancel()
    }
    notify(report, surfaceID: surfaceID)
  }

  /// Only what needs the user is told. A reported question is shown at once; without
  /// one, any text the agent sends by itself says more and takes its place.
  private func notify(_ report: ProgramStatusReport, surfaceID: UUID) {
    guard let agent = report.agent, let body = AgentSignal.notificationBody(for: report) else { return }
    if report.state == .blocked, report.message != nil {
      appendHookNotification(title: agent.displayName, body: body, surfaceID: surfaceID)
    } else if pendingAgentOSCNotifications[surfaceID] == nil {
      handleAgentOSCNotification(title: agent.displayName, body: body, surfaceID: surfaceID)
    }
  }

  /// Claude tells its state a second time as text: a general line seconds after
  /// its question, and a reminder a minute after it finished.
  private func repeatsProgramStatus(_ body: String, surfaceID: UUID) -> Bool {
    guard let report = programStatuses[surfaceID] else { return false }
    return switch report.state {
    case .blocked:
      report.message != nil
        && (body == report.message || body.hasPrefix("Claude needs your ") || body.hasPrefix("Claude Code needs your "))
    case .done: body.hasSuffix("is waiting for your input")
    case .idle, .working, .error, .clear: false
    }
  }

  // MARK: - Task status + progress.

  var taskStatus: WorktreeTaskStatus {
    guard let layout = layout() else { return .idle }
    let busy = layout.panes.contains { pane in
      pane.tabs.contains { isTabActivityBusy($0) }
    }
    return busy ? .running : .idle
  }

  private func isTabActivityBusy(_ tab: TabItem) -> Bool {
    guard liveSurface(tab.content.id.rawValue) != nil else { return false }
    guard !completedBlockingScriptTabs.contains(tab.id) else { return false }
    if blockingScripts[tab.id] != nil { return true }
    return hasRunningProgress(in: tab)
  }

  private func hasRunningProgress(in tab: TabItem) -> Bool {
    guard let surface = liveSurface(tab.content.id.rawValue) else { return false }
    return Self.isRunningProgressState(surface.bridge.state.progressState)
  }

  private static func isRunningProgressState(_ state: ghostty_action_progress_report_state_e?) -> Bool {
    switch state {
    case GHOSTTY_PROGRESS_STATE_SET, GHOSTTY_PROGRESS_STATE_INDETERMINATE,
      GHOSTTY_PROGRESS_STATE_PAUSE, GHOSTTY_PROGRESS_STATE_ERROR:
      true
    default:
      false
    }
  }

  /// Progress or busy state moved for a tab's content.
  func updateRunningState(for tabID: TabID) {
    guard tab(withID: tabID) != nil else { return }
    emitTabProgressDisplay(for: tabID)
    emitTaskStatusIfChanged()
  }

  private func computeTabProgressDisplay(for tabID: TabID) -> TerminalTabProgressDisplay? {
    guard let tab = tab(withID: tabID), let surface = liveSurface(tab.content.id.rawValue) else { return nil }
    return TerminalTabProgressDisplay.make(
      progressState: surface.bridge.state.progressState,
      progressValue: surface.bridge.state.progressValue
    )
  }

  func emitTabProgressDisplay(for tabID: TabID) {
    let display = computeTabProgressDisplay(for: tabID)
    guard lastTabProgressDisplays[tabID] != display else { return }
    lastTabProgressDisplays[tabID] = display
    terminalChrome(for: tabID)?.progress = display
  }

  /// The tab's content-owned strip chrome, nil for non-terminal contents.
  private func terminalChrome(for tabID: TabID) -> TerminalTabChrome? {
    guard let contentID = tab(withID: tabID)?.content.id else { return nil }
    return terminalChrome(for: contentID)
  }

  private func terminalChrome(for contentID: ContentID) -> TerminalTabChrome? {
    runtime.content(for: contentID)?.chrome as? TerminalTabChrome
  }

  /// A live or dormant terminal reported a title. Agent TUIs rewrite it several
  /// times a second, so it lands on the content's observable chrome — only the
  /// one tab label re-renders — and never as a layout action. The lock is
  /// resolved at display and snapshot time, so a script tab's title survives
  /// its shell's reports.
  func updateReportedTitle(for contentID: ContentID, title: String) {
    guard let chrome = terminalChrome(for: contentID), chrome.reportedTitle != title else { return }
    chrome.reportedTitle = title
    onReportedTitleChanged?()
  }

  func emitTaskStatusIfChanged() {
    let status = taskStatus
    guard status != lastReportedTaskStatus else { return }
    lastReportedTaskStatus = status
    onTaskStatusChanged?(status)
  }

  // MARK: - Sidebar projection.

  func currentProjection() -> WorktreeRowProjection {
    WorktreeRowProjection(
      surfaceIDs: allSurfaceIDs,
      isProgressBusy: taskStatus == .running,
      hasUnseenNotifications: hasUnseenNotification,
      notifications: IdentifiedArray(uniqueElements: notifications),
      unseenSurfaces: unseenSurfacesProjection(),
      runningScripts: runningScriptsProjection(),
      allTabsDormant: allTabsDormant
    )
  }

  private func unseenSurfacesProjection() -> [WorktreeUnseenSurface] {
    surfaceStates
      .compactMap { id, state in
        state.unseenNotificationCount > 0
          ? WorktreeUnseenSurface(id: id, count: state.unseenNotificationCount)
          : nil
      }
      .sorted { $0.id.uuidString < $1.id.uuidString }
  }

  private func runningScriptsProjection() -> IdentifiedArrayOf<SidebarItemFeature.State.RunningScript> {
    let scripts = blockingScripts.values
      .compactMap { kind -> ScriptDefinition? in
        guard case .script(let definition) = kind else { return nil }
        return definition
      }
      .sorted { $0.id.uuidString < $1.id.uuidString }
      .map {
        SidebarItemFeature.State.RunningScript(
          id: $0.id, tint: $0.resolvedTintColor, name: $0.displayName, startedAt: scriptStarts[$0.id])
      }
    return IdentifiedArray(uniqueElements: scripts)
  }

  /// Coalesces every blocking-script mutation into one next-tick emit so
  /// mid-operation states never reach TCA.
  private func scheduleRunningScriptsProjectionEmit() {
    guard !pendingRunningScriptsProjectionEmit else { return }
    pendingRunningScriptsProjectionEmit = true
    Task { @MainActor [weak self] in
      guard let self else { return }
      self.pendingRunningScriptsProjectionEmit = false
      self.onRunningScriptsChanged?()
    }
  }

  // MARK: - Focus + occlusion.

  func syncFocus(windowIsKey: Bool, windowIsVisible: Bool) {
    if lastWindowIsKey != windowIsKey || lastWindowIsVisible != windowIsVisible {
      Self.logger.debug("Window activity: key=\(windowIsKey) visible=\(windowIsVisible)")
    }
    lastWindowIsKey = windowIsKey
    lastWindowIsVisible = windowIsVisible
    applySurfaceActivity()
  }

  /// Re-derives per-content occlusion and focus from the main-window
  /// observer, or from a windowed pane's own window. Unknown visibility FAILS
  /// OPEN: occluding a visible surface freezes it, rendering a briefly
  /// occluded one only costs frames.
  func applySurfaceActivity() {
    guard let layout = layout() else { return }
    let selected = isWorktreeSelected
    let visiblePanes = Set(layout.tree.visibleLeaves())
    let windowedPanes = windowedPaneIDs()
    var focusTarget: GhosttySurfaceView?
    for pane in layout.panes {
      let floatingWindow = paneWindow(pane.id)
      for tab in pane.tabs {
        let surface = liveSurface(tab.content.id.rawValue)
        let isSelectedTab = pane.selectedTabID == tab.id
        let stripIsVisible: Bool
        let isKeyed: Bool
        if windowedPanes.contains(pane.id) {
          // A windowed pane floats over any worktree; its own window drives
          // visibility, including titles of detached inactive tabs. An unknown
          // pane window fails open until its first occlusion notification.
          let windowShowsContent = floatingWindow.map {
            $0.isVisible && $0.occlusionState.contains(.visible)
          }
          stripIsVisible = windowShowsContent != false
          isKeyed = surface?.window?.isKeyWindow == true
        } else {
          stripIsVisible =
            selected && visiblePanes.contains(pane.id)
            && lastWindowIsVisible != false
          isKeyed = lastWindowIsKey == true
        }
        runtime.content(for: tab.content.id)?.chrome?
          .setPresentation(active: stripIsVisible, selected: isSelectedTab)
        guard let surface else { continue }
        let isVisible = stripIsVisible && isSelectedTab
        let isFocused = isVisible && isKeyed && focusedContentID == tab.content.id.rawValue
        surface.setOcclusion(isVisible)
        surface.focusDidChange(isFocused)
        if isFocused {
          focusTarget = surface
        }
      }
    }
    // Re-assert AppKit focus only when a terminal already held it.
    if let focusTarget, let window = focusTarget.window, window.firstResponder is GhosttySurfaceView {
      window.makeFirstResponder(focusTarget)
    }
    // Land a latched launch/restore focus now that the surface may be live and
    // keyed; a cheap no-op unless a claim is pending.
    resolvePendingFocus()
    emitSurfaceViewedIfNeeded()
  }

  private func emitSurfaceViewedIfNeeded() {
    let viewed = focusedContentID.flatMap { id in
      (isWorktreeSelected || isInWindowedPane(id)) && isViewedSurface(id) ? id : nil
    }
    guard viewed != viewedSurfaceID else { return }
    viewedSurfaceID = viewed
    if let viewed { onSurfaceViewed?(viewed) }
  }

  func reassertSurfaceActivity() {
    applySurfaceActivity()
  }

  func setAllSurfacesOccluded() {
    guard let layout = layout() else { return }
    let windowedPanes = windowedPaneIDs()
    for pane in layout.panes {
      // A windowed pane keeps rendering across worktree switches.
      guard !windowedPanes.contains(pane.id) else { continue }
      for tab in pane.tabs {
        guard let surface = liveSurface(tab.content.id.rawValue) else { continue }
        surface.setOcclusion(false)
        surface.focusDidChange(false)
      }
    }
  }

  func setWorktreeSelected(_ selected: Bool) {
    guard isWorktreeSelected != selected else { return }
    isWorktreeSelected = selected
    // Leaving the worktree cancels an unresolved focus claim; re-selecting
    // re-arms it through `focusSelectedTab`.
    if !selected {
      pendingFocusClaim = false
      pendingFocusText = nil
    }
    reassertSurfaceActivity()
  }

  /// A content took focus: clear its unread, refresh the tab title, and emit.
  func recordActiveSurface(_ surfaceID: UUID) {
    markNotificationsRead(forSurfaceID: surfaceID)
    // The tab lookup gates on membership: a mid-close focus flap must not
    // retitle a tab the content no longer belongs to.
    if tabID(containing: surfaceID) != nil,
      let title = liveSurface(surfaceID)?.bridge.state.title, !title.isEmpty
    {
      updateReportedTitle(for: ContentID(rawValue: surfaceID), title: title)
    }
    emitFocusChangedIfNeeded(surfaceID)
  }

  private func emitFocusChangedIfNeeded(_ surfaceID: UUID) {
    guard lastEmittedFocusSurfaceId != surfaceID else { return }
    lastEmittedFocusSurfaceId = surfaceID
    onFocusChanged?(surfaceID)
  }

  /// Clears the focus dedupe so returning to this worktree re-emits.
  func forgetLastEmittedFocus() {
    lastEmittedFocusSurfaceId = nil
  }

  func focusSelectedTab() {
    guard let contentID = focusedContentID, let surface = liveSurface(contentID),
      surface.window?.isKeyWindow == true
    else {
      // Surface not live or window not yet key (launch restore of a hibernated
      // tab): latch the intent. `applySurfaceActivity` claims it when the
      // window-key or layout event that satisfies it fires; nothing polls.
      pendingFocusClaim = true
      return
    }
    claimFocus(surface, contentID: contentID)
  }

  /// Makes the focused surface first responder and reconciles every surface's
  /// focus flag, so only the focused pane shows a cursor.
  private func claimFocus(_ surface: GhosttySurfaceView, contentID: UUID) {
    pendingFocusClaim = false
    // A click into this surface's own find bar focuses its pane too; the field
    // keeps the keyboard then.
    if surface.window?.firstResponder !== surface, !FindTextField.isEditing(for: surface) {
      surface.requestFocus()
    }
    if let pending = pendingFocusText {
      if pending.surfaceID == contentID {
        deliverPendingInput(to: surface)
      } else {
        pendingFocusText = nil
        // The claim landed on a terminal the text was not aimed at — the user
        // moved on while the wake provisioned. Typing it here would run it in
        // the wrong shell, so it dies with the claim.
        Self.logger.warning(
          "focusAndInsertText: dropped \(pending.inputs.count) latched inputs; focus resolved on another surface"
        )
      }
    }
    // The host is created after the window-activity observer fires, so it can
    // miss the initial key event and leave `lastWindowIsKey` nil; sync from the
    // surface's real window so `applySurfaceActivity` marks this pane focused
    // and clears its siblings, instead of clearing all of them.
    guard let window = surface.window else {
      reassertSurfaceActivity()
      return
    }
    syncFocus(windowIsKey: window.isKeyWindow, windowIsVisible: window.isVisible)
  }

  /// Claims first responder for the latched focus once the focused surface is
  /// live and its window is key. Driven by `applySurfaceActivity`, which runs on
  /// window-key changes and layout changes, so a launch-restore claim armed
  /// before either is met lands as soon as both are. A no-op until then.
  @discardableResult
  private func resolvePendingFocus() -> Bool {
    guard pendingFocusClaim, isWorktreeSelected,
      let contentID = focusedContentID,
      let surface = liveSurface(contentID),
      surface.window?.isKeyWindow == true
    else { return false }
    claimFocus(surface, contentID: contentID)
    return true
  }

  func focusAndInsertText(_ text: String, submit: Bool = false) {
    guard let contentID = focusedContentID else {
      Self.logger.warning("focusAndInsertText: no focused content")
      return
    }
    guard let surface = liveSurface(contentID) else {
      // A wake provisions off the reducer turn, so the target surface may not
      // exist yet; latch the text against that content instead of dropping it.
      // Same target appends up to the next Return, so type-ahead during a wake
      // arrives whole.
      Self.logger.info("focusAndInsertText: no live surface yet; latching \(text.count) characters")
      var inputs = pendingFocusText?.surfaceID == contentID ? pendingFocusText?.inputs ?? [] : []
      if let last = inputs.last, !last.submit {
        inputs[inputs.count - 1] = (last.text + text, submit)
      } else {
        inputs.append((text, submit))
      }
      pendingFocusText = (surfaceID: contentID, inputs: inputs)
      focusSelectedTab()
      return
    }
    Self.logger.info("focusAndInsertText: inserting \(text.count) characters")
    surface.requestFocus()
    // The surface can be live before the claim that delivers latched input
    // resolves; send that input first, so this one never overtakes it.
    if pendingFocusText?.surfaceID == contentID {
      deliverPendingInput(to: surface)
    }
    deliver(text, submit: submit, to: surface)
  }

  /// `tab send`: types into the tab's terminal and presses Return. Only
  /// `focusing` selects the tab. A hibernated tab is woken but not typed into:
  /// nothing tells when its session is restored, and text sent before that
  /// loses bracketed paste, so each line of it would be submitted on its own.
  func sendInput(_ input: String, toTab tabID: TabID, focusing: Bool) -> TerminalClient.InputDelivery {
    guard let surfaceID = tab(withID: tabID)?.content.id.rawValue else { return .noTerminal }
    let wasDormant = isDormantSurface(surfaceID)
    sendLayoutAction(.wakeTab(id: tabID))
    let surface = liveSurface(surfaceID)
    if focusing {
      sendLayoutAction(.selectTab(id: tabID))
      if let surface {
        surface.requestFocus()
      } else {
        focusSelectedTab()
      }
    }
    guard !wasDormant else { return .waking }
    guard let surface else { return .noTerminal }
    guard surface.bridge.state.readOnly != GHOSTTY_READONLY_ON else { return .readOnly }
    guard surface.hasRunningProgram else { return .programEnded }
    // Input still held from this tab's wake goes first.
    if pendingFocusText?.surfaceID == surfaceID {
      deliverPendingInput(to: surface)
    }
    surface.submitText(input)
    return .delivered
  }

  private func deliverPendingInput(to surface: GhosttySurfaceView) {
    let inputs = pendingFocusText?.inputs ?? []
    pendingFocusText = nil
    for input in inputs {
      deliver(input.text, submit: input.submit, to: surface)
    }
  }

  private func deliver(_ text: String, submit: Bool, to surface: GhosttySurfaceView) {
    if submit {
      surface.submitText(text)
    } else {
      surface.sendText(text)
    }
  }

  /// Whether a content may claim AppKit first responder when its view is
  /// re-attached. A deselected worktree keeps its tree mounted, so a remount
  /// inside one (hibernation wake, split rebuild) would otherwise pull first
  /// responder off the worktree on screen — the reclaim in
  /// `GhosttySurfaceView.viewDidMoveToWindow` takes it from a sibling terminal.
  /// A windowed pane is exempt: it reclaims inside its own window.
  func shouldClaimFocus(_ surfaceID: UUID) -> Bool {
    guard focusedContentID == surfaceID else { return false }
    return isSelected() || isInWindowedPane(surfaceID)
  }

  /// Cross-tab focus by content id (deeplinks, unread jumps): wake and select
  /// the owning tab, then hand the surface AppKit focus.
  @discardableResult
  func focusSurface(id surfaceID: UUID) -> Bool {
    guard let tabID = tabID(containing: surfaceID) else {
      Self.logger.warning("focusSurface: surface \(surfaceID) has no owning tab.")
      return false
    }
    sendLayoutAction(.wakeTab(id: tabID))
    sendLayoutAction(.selectTab(id: tabID))
    guard let surface = liveSurface(surfaceID) else {
      // The wake is still provisioning; latch the claim so it lands when the
      // surface appears instead of reporting a failure the user can see.
      focusSelectedTab()
      return true
    }
    surface.requestFocus()
    return true
  }

  // MARK: - Window tint.

  /// The focused content's bridge state, driving the window tint.
  func focusedSurfaceState() -> GhosttySurfaceState? {
    guard let contentID = focusedContentID else { return nil }
    return liveSurface(contentID)?.bridge.state
  }

  /// Only the focused content drives the window tint.
  func handleSurfaceColorChanged(_ surfaceID: UUID) {
    guard focusedContentID == surfaceID else { return }
    onFocusedSurfaceColorChanged?()
  }

  // MARK: - Binding actions + search.

  @discardableResult
  func performBindingActionOnFocusedSurface(_ action: String) -> Bool {
    guard let contentID = focusedContentID, let surface = liveSurface(contentID) else { return false }
    performBindingAction(action, on: surface)
    return true
  }

  @discardableResult
  func performBindingAction(_ action: String, onSurfaceID surfaceID: UUID) -> Bool {
    guard let surface = liveSurface(surfaceID) else { return false }
    performBindingAction(action, on: surface)
    return true
  }

  private func performBindingAction(_ action: String, on surface: GhosttySurfaceView) {
    // Tag explicit closes so an unexpected zmx exit is never misread.
    if action == "close_surface" {
      pendingExplicitSurfaceCloseIDs.insert(surface.id)
    }
    surface.performBindingAction(action)
  }

  @discardableResult
  func navigateSearchOnFocusedSurface(_ direction: GhosttySearchDirection) -> Bool {
    guard let contentID = focusedContentID, let surface = liveSurface(contentID) else { return false }
    surface.bridge.state.search?.navigate(direction)
    return true
  }

  @discardableResult
  func setImagePasteAgents(_ agents: Set<SkillAgent>, onSurfaceID surfaceID: UUID) -> Bool {
    guard let surface = liveSurface(surfaceID) else { return false }
    surface.imagePasteAgents = agents
    return true
  }

  // MARK: - Setup script.

  func needsSetupScript() -> Bool {
    pendingSetupScript
  }

  /// Re-arm only when the layout is empty, idempotent when already pending.
  func enableSetupScriptIfNeeded() {
    guard !pendingSetupScript, layout()?.panes.isEmpty != false else { return }
    pendingSetupScript = true
  }

  /// Consumes the pending setup flag; the caller runs the script.
  func consumeSetupScript() -> Bool {
    guard pendingSetupScript else { return false }
    pendingSetupScript = false
    onSetupScriptConsumed?()
    return true
  }

  func markSetupScriptSkipped() {
    pendingSetupScript = false
  }

  // MARK: - Terminal menu.

  /// What the right-click menu of a terminal can do where it is now.
  func menuPlace(of contentID: ContentID) -> TerminalMenuPlace {
    guard let layout = layout(), let (pane, tab) = layout.tab(containingContent: contentID) else {
      return TerminalMenuPlace()
    }
    let isWindowed = windowedPaneIDs().contains(pane.id)
    return TerminalMenuPlace(
      isZoomed: layout.tree.zoomed == .leaf(view: pane.id),
      canSplit: !isWindowed,
      canZoom: !isWindowed && layout.tree.isSplit,
      canRename: !tab.isLocked
    )
  }

  // MARK: - Blocking scripts.

  func isBlockingScriptRunning(kind: BlockingScriptKind) -> Bool {
    blockingScripts.values.contains(kind)
  }

  var hasInflightBlockingScripts: Bool {
    !blockingScripts.isEmpty
  }

  func runningScriptDefinitionIDs() -> Set<UUID> {
    Set(
      blockingScripts.values.compactMap { kind -> UUID? in
        guard case .script(let definition) = kind else { return nil }
        return definition.id
      }
    )
  }

  func isScriptRunning(definitionID: UUID) -> Bool {
    runningScriptDefinitionIDs().contains(definitionID)
  }

  func isBlockingScript(_ tabID: TabID) -> Bool {
    blockingScripts[tabID] != nil || completedBlockingScriptTabs.contains(tabID)
  }

  func isBlockingScriptCompleted(_ tabID: TabID) -> Bool {
    completedBlockingScriptTabs.contains(tabID)
  }

  func blockingScriptKind(for tabID: TabID) -> BlockingScriptKind? {
    blockingScripts[tabID]
  }

  func trackedBlockingScriptTab(for kind: BlockingScriptKind) -> TabID? {
    blockingScripts.first { $0.value == kind }?.key
  }

  func lingeringBlockingScriptTab(for kind: BlockingScriptKind) -> TabID? {
    lastBlockingScriptTabByKind[kind]
  }

  /// Whether the content belongs to a completed blocking tab, whose parked
  /// runner keeps reporting a close-confirmation no live work justifies.
  func isFrozenBlockingScriptSurface(_ surfaceID: UUID) -> Bool {
    guard let tabID = tabID(containing: surfaceID) else { return false }
    return completedBlockingScriptTabs.contains(tabID)
  }

  /// Records a launched blocking tab; the tracking must exist BEFORE the
  /// surface builds so the environment markers resolve.
  func trackBlockingScript(
    kind: BlockingScriptKind,
    tabID: TabID,
    launchDirectory: URL?
  ) {
    if let id = kind.scriptDefinitionID { scriptStarts[id] = .now }
    blockingScripts[tabID] = kind
    lastBlockingScriptTabByKind[kind] = tabID
    if let launchDirectory {
      blockingScriptLaunchDirectories[tabID] = launchDirectory
    }
    completedBlockingScriptTabs.remove(tabID)
    emitTaskStatusIfChanged()
  }

  /// The launched script's tab exists: it shows as working until the script ends.
  func blockingScriptDidLaunch(in tabID: TabID) {
    guard blockingScripts[tabID] != nil else { return }
    blockingScriptStarts[tabID] = clock.now
    terminalChrome(for: tabID)?.isScriptRunning = true
  }

  /// The person's script a finished tab ran, nil for the archive and delete scripts.
  func finishedScript(in tabID: TabID) -> ScriptDefinition? {
    guard completedBlockingScriptTabs.contains(tabID),
      case .script(let ran) = lastBlockingScriptTabByKind.first(where: { $0.value == tabID })?.key
    else { return nil }
    return ran
  }

  /// The finished script as its settings file has it today, nil when it is gone. Reads the disk.
  func scriptToRunAgain(in tabID: TabID) -> ScriptDefinition? {
    guard let ran = finishedScript(in: tabID) else { return nil }
    let settings = RepositorySettingsKey(rootURL: worktree.repositoryRootURL, host: worktree.host).currentSettings()
    @Shared(.settingsFile) var settingsFile: SettingsFile
    let scripts: [ScriptDefinition] = .merged(repo: settings.scripts, global: settingsFile.global.globalScripts)
    return scripts.first { $0.id == ran.id }
  }

  func blockingScriptEnvironment(for tabID: TabID) -> [String: String] {
    guard let kind = blockingScripts[tabID] else { return [:] }
    let scope: ScriptScope? =
      if case .script(let definition) = kind {
        scriptScope(forDefinitionID: definition.id)
      } else {
        nil
      }
    return kind.surfaceEnvironmentVariables(scope: scope)
  }

  private func scriptScope(forDefinitionID id: UUID) -> ScriptScope? {
    @Shared(.repositorySettings(worktree.repositoryRootURL, host: worktree.host)) var settings
    if settings.scripts.contains(where: { $0.id == id }) { return .repo }
    @Shared(.settingsFile) var settingsFile: SettingsFile
    if settingsFile.global.globalScripts.contains(where: { $0.id == id }) { return .global }
    return nil
  }

  /// The command finished; the shell stays alive for output inspection.
  func handleBlockingScriptCommandFinished(tabID: TabID, exitCode: Int?) {
    guard let kind = blockingScripts.removeValue(forKey: tabID) else { return }
    Self.logger.info("Blocking script \(kind.tabTitle) finished with exit \(exitCode.map(String.init) ?? "nil")")
    var exitCode = exitCode
    // The person stopped their own script; that is no failure.
    if case .script = kind, exitCode == BlockingScriptRunner.interruptedExitCode { exitCode = nil }
    if let exitCode, let start = blockingScriptStarts[tabID] {
      terminalChrome(for: tabID)?.ending = .script(
        exitCode: exitCode, duration: AgentSignal.elapsed(from: start, to: clock.now))
    }
    completeBlockingScript(kind, tabID: tabID, exitCode: exitCode, reportedTabID: tabID)
  }

  /// The tab's program ended. Keeps the tab when that was right after its start; any other end closes it.
  func handleChildExited(tabID: TabID, exitCode: UInt32, runtimeMilliseconds: UInt64) {
    handleBlockingScriptChildExited(tabID: tabID, exitCode: exitCode)
    guard runtimeMilliseconds <= GhosttySurfaceBridge.abnormalRuntimeMilliseconds,
      let chrome = terminalChrome(for: tabID), chrome.ending == nil
    else { return }
    chrome.ending = .endedRightAway(exitCode: Int(exitCode))
    forgetAgents(on: tabID)
  }

  /// Nothing runs in the tab any more, though it stays.
  private func forgetAgents(on tabID: TabID) {
    guard let surfaceID = tab(withID: tabID)?.content.id.rawValue else { return }
    programStatuses.removeValue(forKey: surfaceID)
    pendingAgentOSCNotifications.removeValue(forKey: surfaceID)?.cancel()
    onSurfacesClosed?([surfaceID])
  }

  /// The SSH connection is gone and nothing tries to bring it back. Its session waits without a program, so typing
  /// must not reach it.
  func handleConnectionLost(tabID: TabID) {
    @Dependency(\.date.now) var now
    guard let contentID = tab(withID: tabID)?.content.id, let chrome = terminalChrome(for: contentID) else { return }
    chrome.ending = .connectionLost(since: now)
    liveSurface(contentID.rawValue)?.enableReadOnly()
  }

  func ending(of contentID: ContentID) -> TabEnding? {
    terminalChrome(for: contentID)?.ending
  }

  /// The shell itself exited before the command finished (cancellation), or
  /// the remote connection dropped, where exit codes are unreliable.
  func handleBlockingScriptChildExited(tabID: TabID, exitCode: UInt32) {
    guard let kind = blockingScripts.removeValue(forKey: tabID) else { return }
    if worktree.host != nil {
      Self.logger.warning("Remote blocking script \(kind.tabTitle) shell exited (\(exitCode)); forcing failure.")
      handleConnectionLost(tabID: tabID)
      completeBlockingScript(kind, tabID: tabID, exitCode: 1, reportedTabID: tabID)
    } else {
      Self.logger.info("Blocking script \(kind.tabTitle) cancelled by shell exit.")
      completeBlockingScript(kind, tabID: tabID, exitCode: nil, reportedTabID: nil)
    }
  }

  /// A tracked blocking tab is closing; treat as cancellation.
  func handleBlockingScriptTabClosed(tabID: TabID) {
    cleanupBlockingScriptLaunchDirectory(for: tabID)
    completedBlockingScriptTabs.remove(tabID)
    blockingScriptStarts.removeValue(forKey: tabID)
    for (kind, tracked) in lastBlockingScriptTabByKind where tracked == tabID {
      lastBlockingScriptTabByKind.removeValue(forKey: kind)
    }
    guard let kind = blockingScripts.removeValue(forKey: tabID) else { return }
    emitTaskStatusIfChanged()
    onBlockingScriptCompleted?(kind, nil, nil)
  }

  /// Clears tracking without firing the completion callback, for supersede
  /// paths that close the previous tab before launching anew.
  func untrackBlockingScript(tabID: TabID) {
    blockingScripts.removeValue(forKey: tabID)
    completedBlockingScriptTabs.remove(tabID)
    blockingScriptStarts.removeValue(forKey: tabID)
    for (kind, tracked) in lastBlockingScriptTabByKind where tracked == tabID {
      lastBlockingScriptTabByKind.removeValue(forKey: kind)
    }
    cleanupBlockingScriptLaunchDirectory(for: tabID)
  }

  private func completeBlockingScript(
    _ kind: BlockingScriptKind,
    tabID: TabID,
    exitCode: Int?,
    reportedTabID: TabID?
  ) {
    completedBlockingScriptTabs.insert(tabID)
    blockingScriptStarts.removeValue(forKey: tabID)
    terminalChrome(for: tabID)?.isScriptRunning = false
    // Freeze the parked runner BEFORE the async completion callback.
    if let contentID = tab(withID: tabID)?.content.id.rawValue {
      liveSurface(contentID)?.enableReadOnly()
    }
    forgetAgents(on: tabID)
    emitTaskStatusIfChanged()
    Task { @MainActor [weak self] in
      guard let self else {
        SupaLogger("WorktreeContentHost").debug("Blocking script completion dropped: host gone.")
        return
      }
      guard self.trackedBlockingScriptTab(for: kind) == nil else {
        Self.logger.info("Blocking script \(kind.tabTitle) completion superseded by a newer run.")
        return
      }
      self.onBlockingScriptCompleted?(kind, exitCode, reportedTabID)
    }
  }

  func reportBlockingScriptLaunchFailure(_ kind: BlockingScriptKind, _ message: String) {
    Self.logger.warning("Blocking script \(kind.tabTitle) failed to launch: \(message)")
    onBlockingScriptCompleted?(kind, 1, nil)
  }

  private func cleanupBlockingScriptLaunchDirectory(for tabID: TabID) {
    guard let directory = blockingScriptLaunchDirectories.removeValue(forKey: tabID) else { return }
    do {
      try FileManager.default.removeItem(at: directory)
    } catch {
      Self.logger.warning("Failed to remove blocking-script launch directory: \(error)")
    }
  }

  func cleanupAllBlockingScriptLaunchDirectories() {
    for tabID in Array(blockingScriptLaunchDirectories.keys) {
      cleanupBlockingScriptLaunchDirectory(for: tabID)
    }
  }

  // MARK: - Close bookkeeping.

  /// Marks a programmatic destroy that skips the close-confirmation alert.
  func bypassCloseConfirmation(for surfaceID: UUID) {
    bypassCloseConfirmationSurfaceIDs.insert(surfaceID)
  }

  func consumeBypassCloseConfirmation(for surfaceID: UUID) -> Bool {
    bypassCloseConfirmationSurfaceIDs.remove(surfaceID) != nil
  }

  func consumeExplicitClose(for surfaceID: UUID) -> Bool {
    pendingExplicitSurfaceCloseIDs.remove(surfaceID) != nil
  }

  func cancelExplicitClose(for surfaceID: UUID) {
    pendingExplicitSurfaceCloseIDs.remove(surfaceID)
  }

  /// A live content is going away: cancel its OSC bookkeeping, notify presence
  /// teardown, and keep the notification inspector from dead-ending.
  /// Reconciles per-content side effects after any layout change: closed
  /// contents release their bookkeeping (never-woken ones included, so their
  /// close still emits), closed blocking-script tabs release their tracking,
  /// and dormancy transitions fire the hibernate / wake handlers.
  func reconcileContentLifecycle() {
    guard let layout = layout() else { return }
    let current = Set(layout.allContentIDs.map(\.rawValue))
    let removed = lastSweptContentIDs.subtracting(current)
    lastSweptContentIDs = current
    for surfaceID in removed {
      cleanupSurfaceState(for: surfaceID)
    }
    // A closed script tab must release its tracking, or the script can never
    // rerun and quit keeps confirming forever.
    for tabID in blockingScripts.keys where tab(withID: tabID) == nil {
      handleBlockingScriptTabClosed(tabID: tabID)
    }
    let dormant = Set(current.filter { isDormantSurface($0) })
    let hibernated = dormant.subtracting(lastDormantContentIDs)
    let woken = lastDormantContentIDs.subtracting(dormant).intersection(current)
    lastDormantContentIDs = dormant
    if !hibernated.isEmpty {
      handleSurfacesHibernated(hibernated)
    }
    for surfaceID in woken {
      handleSurfaceWoken(surfaceID)
    }
    reconcileDormantWatchers()
  }

  func cleanupSurfaceState(for surfaceID: UUID) {
    let hadUnseen = hasUnseenNotification(forSurfaceID: surfaceID)
    discardSurfaceBookkeeping(for: surfaceID)
    surfaceStates.removeValue(forKey: surfaceID)
    // The layout already dropped the tab; prune its cached progress display.
    lastTabProgressDisplays = lastTabProgressDisplays.filter { tab(withID: $0.key) != nil }
    // Watchers must stop BEFORE the session dies, or a watcher poll races the
    // kill and logs a spurious dead-session error.
    reconcileDormantWatchers()
    onSurfacesClosed?([surfaceID])
    guard hadUnseen else { return }
    for index in notifications.indices where notifications[index].surfaceID == surfaceID {
      notifications[index].isRead = true
    }
    onNotificationIndicatorChanged?()
  }

  /// Cancels held OSC state so a reused UUID never inherits stale dedupe.
  private func discardSurfaceBookkeeping(for surfaceID: UUID) {
    pendingAgentOSCNotifications.removeValue(forKey: surfaceID)?.cancel()
    lastCustomNotificationAt.removeValue(forKey: surfaceID)
    programStatuses.removeValue(forKey: surfaceID)
    pendingExplicitSurfaceCloseIDs.remove(surfaceID)
    bypassCloseConfirmationSurfaceIDs.remove(surfaceID)
    if pendingFocusText?.surfaceID == surfaceID {
      pendingFocusText = nil
    }
  }

  /// A content hibernated: keep its counter and dedupe state, cancel nothing
  /// but the held OSC (the dormant watcher re-ingests).
  func handleSurfacesHibernated(_ surfaceIDs: Set<UUID>) {
    onSurfacesHibernated?(surfaceIDs)
    reconcileDormantWatchers()
    for tabID in Array(lastTabProgressDisplays.keys) {
      emitTabProgressDisplay(for: tabID)
    }
    emitTaskStatusIfChanged()
    onDormancyChanged?()
  }

  /// A content woke: the live surface's own pipeline takes over.
  func handleSurfaceWoken(_ surfaceID: UUID) {
    registerSurfaceState(for: surfaceID)
    // The connection was lost while the tab slept.
    if ending(of: ContentID(rawValue: surfaceID)) != nil { liveSurface(surfaceID)?.enableReadOnly() }
    reconcileDormantWatchers()
    onDormancyChanged?()
  }

  // MARK: - Dormant sessions.

  /// Keeps the dormant OSC watchers in lock-step with hibernated contents.
  /// Stopping a watcher closes its socket, so call this BEFORE killing a
  /// session on explicit close.
  /// Test seam for the `watched == dormant zmx contents` invariant.
  var watchedDormantSurfaceIDsForTesting: Set<UUID> {
    dormantSessionWatchers.watchedSurfaceIDs
  }

  func reconcileDormantWatchers() {
    let dormant = Set(
      (layout()?.allContentIDs ?? [])
        .map(\.rawValue)
        .filter { isDormantSurface($0) && contentUsesZmx($0) }
    )
    dormantSessionWatchers.reconcile(dormantSurfaceIDs: dormant)
  }

  /// Only zmx-backed sessions have a socket to watch or a replay to protect.
  private func contentUsesZmx(_ surfaceID: UUID) -> Bool {
    guard let tab = layout()?.tab(containingContent: ContentID(rawValue: surfaceID))?.tab else { return false }
    guard case .terminal(let state) = tab.content.state else { return false }
    return state.launch?.bypassZmx != true
  }

  func handleDormantOSCSequence(surfaceID: UUID, sequence: ZmxOSCSequence) {
    guard isKnownSurface(surfaceID) else { return }
    switch sequence.code {
    case 9:
      guard let payload = sequence.payloadString else {
        Self.logger.debug("Dropped non-UTF8 dormant OSC 9 for surface \(surfaceID)")
        return
      }
      guard !AgentSignal.isConEmuOSC9Payload(payload) else {
        Self.logger.debug("Dropped ConEmu-shaped dormant OSC 9 for surface \(surfaceID)")
        return
      }
      handleAgentOSCNotification(title: "", body: payload, surfaceID: surfaceID)
    case 3008:
      guard let payload = sequence.payloadString,
        let fields = AgentSignal.contextSignalFields(payload: payload)
      else { return }
      handleContextSignal(surfaceID: surfaceID, id: fields.id, metadata: fields.metadata)
    case 7501:
      guard let payload = sequence.payloadString, let report = ProgramStatusReport.parse(payload) else { return }
      handleProgramStatus(surfaceID: surfaceID, report: report)
    case 133:
      // `D` ends a command, and with it a program that crashed. Ghostty does the same for a live surface.
      guard sequence.payload.first == UInt8(ascii: "D") else { return }
      handleProgramStatus(surfaceID: surfaceID, report: .clear)
    case 0, 2:
      guard let payload = sequence.payloadString else { return }
      updateDormantTabTitle(surfaceID: surfaceID, title: payload)
    default:
      break
    }
  }

  /// OSC 0/2 from a dormant session updates the tab row title, only while the
  /// content is still dormant; a live surface's pipeline is authoritative.
  private func updateDormantTabTitle(surfaceID: UUID, title: String) {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, isDormantSurface(surfaceID) else { return }
    updateReportedTitle(for: ContentID(rawValue: surfaceID), title: trimmed)
  }

  /// Full teardown on prune or quit: watchers stop, bookkeeping clears.
  func tearDown() {
    dormantSessionWatchers.reconcile(dormantSurfaceIDs: [])
    for task in pendingAgentOSCNotifications.values {
      task.cancel()
    }
    pendingAgentOSCNotifications.removeAll()
    cleanupAllBlockingScriptLaunchDirectories()
  }
}
