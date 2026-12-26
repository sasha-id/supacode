import AppKit
import Foundation
import GhosttyKit
import SupacodeSettingsShared

private let terminalStateLogger = SupaLogger("Terminal")

enum GhosttyOpenURLKind: Equatable {
  case unknown
  case text
  case html

  init(_ value: ghostty_action_open_url_kind_e) {
    switch value {
    case GHOSTTY_ACTION_OPEN_URL_KIND_TEXT:
      self = .text
    case GHOSTTY_ACTION_OPEN_URL_KIND_HTML:
      self = .html
    default:
      self = .unknown
    }
  }
}

struct GhosttyOpenURLRequest: Equatable {
  let kind: GhosttyOpenURLKind
  let url: URL
}

func ghosttyOpenURLRequest(
  urlString: String?,
  kind: ghostty_action_open_url_kind_e
) -> GhosttyOpenURLRequest? {
  guard let urlString = urlString?.trimmingCharacters(in: .whitespacesAndNewlines),
    !urlString.isEmpty
  else { return nil }
  let url: URL
  if let candidate = URL(string: urlString), candidate.scheme != nil {
    url = candidate
  } else {
    let expanded = NSString(string: urlString).expandingTildeInPath
    url = URL(filePath: expanded).standardizedFileURL
  }
  return GhosttyOpenURLRequest(kind: GhosttyOpenURLKind(kind), url: url)
}

@MainActor
final class GhosttySurfaceBridge {
  let state = GhosttySurfaceState()
  var surface: ghostty_surface_t?
  weak var surfaceView: GhosttySurfaceView?
  var onTitleChange: ((String) -> Void)?
  var onWorkingDirectoryChange: (() -> Void)?
  var onPromptTitle: (() -> Void)?
  var onSplitAction: ((GhosttySplitAction) -> Bool)?
  var onCloseRequest: ((Bool) -> Void)?
  var onNewTab: (() -> Bool)?
  var onCloseTab: ((ghostty_action_close_tab_mode_e) -> Bool)?
  var onGotoTab: ((ghostty_action_goto_tab_e) -> Bool)?
  var onMoveTab: ((ghostty_action_move_tab_s) -> Bool)?
  var onCommandPaletteToggle: (() -> Bool)?
  var onProgressReport: ((ghostty_action_progress_report_state_e) -> Void)?
  // Fired on OSC 11 background changes only; used to re-tint window chrome
  // when the focused surface's background changes.
  var onColorChanged: (() -> Void)?
  // Used by blocking script completion detection in the content host.
  // Both callbacks are set on every surface but guarded by the
  // blockingScripts dict in the handlers.
  var onCommandFinished: ((Int?) -> Void)?
  var onChildExited: ((UInt32) -> Void)?
  // The agent's own OSC 9 desktop notification. Deduped against our richer custom
  // notification one layer up.
  var onDesktopNotification: ((String, String) -> Void)?
  // OSC 3008 context signal: (action 0=start/1=end, context id, raw key=value
  // metadata). Forwarded raw; the per-surface capability token carried in the
  // metadata is verified one layer up where the surface's nonce lives.
  var onContextSignal: ((UInt8, String, String) -> Void)?
  var onProgramStatus: ((ProgramStatusReport) -> Void)?

  var onRemoteImagePasteStatus: ((RemoteImagePaste.Status) -> Void)?

  // Coalesce OSC-9 progress: a flush task applies the latest value at the
  // throttle cadence while it moves.
  private let clock: any Clock<Duration>
  private let progressThrottleInterval: Duration
  private var pendingProgress: ProgressUpdate?
  private var appliedProgress: ProgressUpdate?
  private var progressFlushTask: Task<Void, Never>?

  // Same for scrollbar reports, which a printing program sends on every frame.
  private static let scrollbarThrottleInterval: Duration = .milliseconds(50)
  private var latestScrollbar: ScrollbarReport?
  private(set) var appliedScrollbar: ScrollbarReport?
  private var scrollbarFlushTask: Task<Void, Never>?

  /// Test seam: mirrors the leading-edge gate in `scheduleProgressFlush`.
  var isProgressFlushIdleForTesting: Bool { progressFlushTask == nil }

  init(
    clock: any Clock<Duration> = ContinuousClock(),
    progressThrottleInterval: Duration = .milliseconds(50)
  ) {
    self.clock = clock
    self.progressThrottleInterval = progressThrottleInterval
  }

  deinit {
    progressFlushTask?.cancel()
    scrollbarFlushTask?.cancel()
  }

  struct ScrollbarReport: Equatable {
    let total: UInt64
    let offset: UInt64
    let length: UInt64
  }

  private struct ProgressUpdate: Equatable {
    let state: ghostty_action_progress_report_state_e
    let value: Int?
  }

  func handleAction(target: ghostty_target_s, action: ghostty_action_s) -> Bool {
    if let handled = handleAppAction(action) { return handled }
    if let handled = handleSplitAction(action) { return handled }
    if handleTitleAndPath(action) { return false }
    if handleContextSignal(action) { return false }
    if handleProgramStatus(action) { return false }
    if handleCommandStatus(action) {
      // Core prints "Process exited. Press any key to close the terminal."
      // into the grid whenever the embedder reports no native child-exited
      // UI, and that text sits on screen for the whole probe-then-close
      // window. Our exit flow is that UI — the close request collapses the
      // tab — so claim the routine notice. Abnormal exits (runtime at or
      // below core's 250ms `abnormal-command-exit-runtime` default) keep
      // core's in-terminal diagnostics: that surface stays open, and a
      // blank pane would hide the only explanation of what failed.
      if action.tag == GHOSTTY_ACTION_SHOW_CHILD_EXITED {
        return action.action.child_exited.timetime_ms > 250
      }
      return false
    }
    if handleMouseAndLink(action) {
      return action.tag == GHOSTTY_ACTION_OPEN_URL
    }
    if handleSearchAndScroll(action) { return false }
    if handleSizeAndKey(action) { return false }
    if handleConfigAndShell(action) { return false }
    return false
  }

  func sendText(_ text: String) {
    guard let surface else { return }
    text.withCString { ptr in
      ghostty_surface_text(surface, ptr, UInt(text.lengthOfBytes(using: .utf8)))
    }
  }

  func sendCommand(_ command: String) {
    let finalCommand = command.hasSuffix("\n") ? command : "\(command)\n"
    sendText(finalCommand)
  }

  func closeSurface(processAlive: Bool) {
    onCloseRequest?(processAlive)
  }

  private func handleAppAction(_ action: ghostty_action_s) -> Bool? {
    switch action.tag {
    case GHOSTTY_ACTION_NEW_TAB:
      return onNewTab?() ?? false
    case GHOSTTY_ACTION_CLOSE_TAB:
      return onCloseTab?(action.action.close_tab_mode) ?? false
    case GHOSTTY_ACTION_GOTO_TAB:
      return onGotoTab?(action.action.goto_tab) ?? false
    case GHOSTTY_ACTION_MOVE_TAB:
      return onMoveTab?(action.action.move_tab) ?? false
    case GHOSTTY_ACTION_TOGGLE_COMMAND_PALETTE:
      return onCommandPaletteToggle?() ?? false
    case GHOSTTY_ACTION_TOGGLE_BACKGROUND_OPACITY:
      return surfaceView?.toggleBackgroundOpacity() ?? false
    case GHOSTTY_ACTION_GOTO_WINDOW,
      GHOSTTY_ACTION_TOGGLE_QUICK_TERMINAL,
      GHOSTTY_ACTION_CLOSE_ALL_WINDOWS:
      return false
    case GHOSTTY_ACTION_UNDO:
      NSApp.sendAction(#selector(UndoManager.undo), to: nil, from: nil)
      return true
    case GHOSTTY_ACTION_REDO:
      NSApp.sendAction(#selector(UndoManager.redo), to: nil, from: nil)
      return true
    default:
      return nil
    }
  }

  private func handleSplitAction(_ action: ghostty_action_s) -> Bool? {
    switch action.tag {
    case GHOSTTY_ACTION_NEW_SPLIT:
      let direction = splitDirection(from: action.action.new_split)
      guard let direction else { return false }
      return onSplitAction?(.newSplit(direction: direction)) ?? false

    case GHOSTTY_ACTION_GOTO_SPLIT:
      let direction = focusDirection(from: action.action.goto_split)
      guard let direction else { return false }
      return onSplitAction?(.gotoSplit(direction: direction)) ?? false

    case GHOSTTY_ACTION_RESIZE_SPLIT:
      let resize = action.action.resize_split
      let direction = resizeDirection(from: resize.direction)
      guard let direction else { return false }
      return onSplitAction?(.resizeSplit(direction: direction, amount: resize.amount)) ?? false

    case GHOSTTY_ACTION_EQUALIZE_SPLITS:
      return onSplitAction?(.equalizeSplits) ?? false

    case GHOSTTY_ACTION_TOGGLE_SPLIT_ZOOM:
      return onSplitAction?(.toggleSplitZoom) ?? false

    default:
      return nil
    }
  }

  private func splitDirection(from value: ghostty_action_split_direction_e) -> GhosttySplitAction
    .NewDirection?
  {
    switch value {
    case GHOSTTY_SPLIT_DIRECTION_LEFT:
      return .left
    case GHOSTTY_SPLIT_DIRECTION_RIGHT:
      return .right
    case GHOSTTY_SPLIT_DIRECTION_UP:
      return .top
    case GHOSTTY_SPLIT_DIRECTION_DOWN:
      return .down
    default:
      return nil
    }
  }

  private func focusDirection(from value: ghostty_action_goto_split_e) -> GhosttySplitAction
    .FocusDirection?
  {
    switch value {
    case GHOSTTY_GOTO_SPLIT_PREVIOUS:
      return .previous
    case GHOSTTY_GOTO_SPLIT_NEXT:
      return .next
    case GHOSTTY_GOTO_SPLIT_LEFT:
      return .left
    case GHOSTTY_GOTO_SPLIT_RIGHT:
      return .right
    case GHOSTTY_GOTO_SPLIT_UP:
      return .top
    case GHOSTTY_GOTO_SPLIT_DOWN:
      return .down
    default:
      return nil
    }
  }

  private func resizeDirection(from value: ghostty_action_resize_split_direction_e)
    -> GhosttySplitAction.ResizeDirection?
  {
    switch value {
    case GHOSTTY_RESIZE_SPLIT_LEFT:
      return .left
    case GHOSTTY_RESIZE_SPLIT_RIGHT:
      return .right
    case GHOSTTY_RESIZE_SPLIT_UP:
      return .top
    case GHOSTTY_RESIZE_SPLIT_DOWN:
      return .down
    default:
      return nil
    }
  }

  private func handleTitleAndPath(_ action: ghostty_action_s) -> Bool {
    switch action.tag {
    case GHOSTTY_ACTION_SET_TITLE:
      // TUIs re-emit the same title constantly; skip the no-op write + a11y post.
      if let title = string(from: action.action.set_title.title), title != state.title {
        state.title = title
        onTitleChange?(title)
        if let surfaceView {
          NSAccessibility.post(element: surfaceView, notification: .titleChanged)
        }
      }
      return true

    case GHOSTTY_ACTION_PROMPT_TITLE:
      state.promptTitle = action.action.prompt_title
      onPromptTitle?()
      return true

    case GHOSTTY_ACTION_PWD:
      // Shells re-emit OSC 7 per prompt; skip the no-op write + a11y posts.
      let pwd = string(from: action.action.pwd.pwd)
      guard pwd != state.pwd else { return true }
      state.pwd = pwd
      onWorkingDirectoryChange?()
      if let surfaceView {
        NSAccessibility.post(element: surfaceView, notification: .valueChanged)
        // VoiceOver does not reliably re-read the label on `.valueChanged` alone.
        // If the surface view's label falls back to PWD, post `.titleChanged` to trigger re-announcement.
        let title = state.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if title.isEmpty {
          NSAccessibility.post(element: surfaceView, notification: .titleChanged)
        }
      }
      return true

    case GHOSTTY_ACTION_DESKTOP_NOTIFICATION:
      let note = action.action.desktop_notification
      let title = string(from: note.title) ?? ""
      let body = string(from: note.body) ?? ""
      guard !(title.isEmpty && body.isEmpty) else { return true }
      onDesktopNotification?(title, body)
      return true

    default:
      return false
    }
  }

  private func handleContextSignal(_ action: ghostty_action_s) -> Bool {
    guard action.tag == GHOSTTY_ACTION_CONTEXT_SIGNAL else { return false }
    let signal = action.action.context_signal
    guard let id = string(from: signal.id), let metadata = string(from: signal.metadata) else {
      terminalStateLogger.warning("OSC 3008 context signal arrived with null id or metadata")
      return true
    }
    onContextSignal?(signal.action, id, metadata)
    return true
  }

  private func handleProgramStatus(_ action: ghostty_action_s) -> Bool {
    guard action.tag == GHOSTTY_ACTION_PROGRAM_STATUS else { return false }
    if let report = ProgramStatusReport(action.action.program_status) { onProgramStatus?(report) }
    return true
  }

  private func handleCommandStatus(_ action: ghostty_action_s) -> Bool {
    switch action.tag {
    case GHOSTTY_ACTION_PROGRESS_REPORT:
      let report = action.action.progress_report
      ingestProgressReport(
        state: report.state,
        value: report.progress == -1 ? nil : Int(report.progress)
      )
      return true

    case GHOSTTY_ACTION_COMMAND_FINISHED:
      let info = action.action.command_finished
      let exitCode = info.exit_code == -1 ? nil : Int(info.exit_code)
      state.commandExitCode = exitCode
      state.commandDuration = info.duration
      // A command that ended without a REMOVE leaves its bar behind; the
      // finish is the signal that the work it described is over.
      flushProgressRemoval()
      onCommandFinished?(exitCode)
      return true

    case GHOSTTY_ACTION_SHOW_CHILD_EXITED:
      let info = action.action.child_exited
      state.childExitCode = info.exit_code
      state.childExitTimeMs = info.timetime_ms
      flushProgressRemoval()
      onChildExited?(info.exit_code)
      return true

    case GHOSTTY_ACTION_READONLY:
      state.readOnly = action.action.readonly
      return true

    case GHOSTTY_ACTION_RING_BELL:
      state.bellCount += 1
      return true

    default:
      return false
    }
  }

  /// Coalescing entry point for OSC-9 progress. A bar is held until the emitter
  /// takes it down with REMOVE, or the command or child it belongs to ends —
  /// never on a timeout, because emitters are free to report once and hold
  /// (Claude Code reports edge-triggered, one report per turn).
  func ingestProgressReport(state: ghostty_action_progress_report_state_e, value: Int?) {
    guard state != GHOSTTY_PROGRESS_STATE_REMOVE else {
      flushProgressRemoval()
      return
    }
    let update = ProgressUpdate(state: state, value: value)
    guard update != appliedProgress else { return }
    pendingProgress = update
    scheduleProgressFlush()
  }

  /// Leading-edge then trailing throttle: paint a new value immediately when no
  /// flush is in flight, then batch any further changes into one flush per
  /// throttle interval. Idles to nothing once the value stops moving.
  private func scheduleProgressFlush() {
    guard progressFlushTask == nil else { return }
    applyPendingProgress()
    progressFlushTask = Task { @MainActor [weak self] in
      guard let self else { return }
      try? await self.clock.sleep(for: self.progressThrottleInterval)
      // Check cancellation before clearing the handle: a cancelled task (REMOVE
      // raced a reschedule) must not clobber the live task's handle.
      guard !Task.isCancelled else { return }
      self.progressFlushTask = nil
      guard self.pendingProgress != nil else { return }
      self.scheduleProgressFlush()
    }
  }

  private func applyPendingProgress() {
    guard let pending = pendingProgress else { return }
    pendingProgress = nil
    guard pending != appliedProgress else { return }
    appliedProgress = pending
    state.progressState = pending.state
    state.progressValue = pending.value
    onProgressReport?(pending.state)
  }

  private func flushProgressRemoval() {
    // Nothing to take down: a command finishing on a surface that never
    // reported progress must not wake the downstream running-state recompute.
    guard pendingProgress != nil || appliedProgress != nil else { return }
    // REMOVE wins over any unapplied trailing value: applying it first would
    // emit a spurious determinate paint that coalesces away before render,
    // since the bar is clearing anyway.
    progressFlushTask?.cancel()
    progressFlushTask = nil
    pendingProgress = nil
    appliedProgress = nil
    state.progressState = nil
    state.progressValue = nil
    onProgressReport?(GHOSTTY_PROGRESS_STATE_REMOVE)
  }

  /// Output grows the total; a report that moves only the offset is someone scrolling, and is
  /// applied at once.
  func ingestScrollbarReport(_ report: ScrollbarReport) {
    guard report != latestScrollbar else { return }
    let isScroll = latestScrollbar?.total == report.total && latestScrollbar?.length == report.length
    latestScrollbar = report
    if isScroll || scrollbarFlushTask == nil { applyLatestScrollbar() }
  }

  /// Leading edge, then at most one trailing update per throttle interval.
  private func applyLatestScrollbar() {
    guard let report = latestScrollbar, report != appliedScrollbar else { return }
    appliedScrollbar = report
    surfaceView?.updateScrollbar(total: report.total, offset: report.offset, length: report.length)
    guard scrollbarFlushTask == nil else { return }
    scrollbarFlushTask = Task { @MainActor [weak self, clock] in
      try? await clock.sleep(for: Self.scrollbarThrottleInterval)
      guard !Task.isCancelled, let self else { return }
      self.scrollbarFlushTask = nil
      self.applyLatestScrollbar()
    }
  }

  private func handleMouseAndLink(_ action: ghostty_action_s) -> Bool {
    switch action.tag {
    case GHOSTTY_ACTION_MOUSE_SHAPE:
      state.mouseShape = action.action.mouse_shape
      surfaceView?.setMouseShape(action.action.mouse_shape)
      return true

    case GHOSTTY_ACTION_MOUSE_VISIBILITY:
      state.mouseVisibility = action.action.mouse_visibility
      surfaceView?.setMouseVisibility(action.action.mouse_visibility == GHOSTTY_MOUSE_VISIBLE)
      return true

    case GHOSTTY_ACTION_MOUSE_OVER_LINK:
      let link = action.action.mouse_over_link
      state.mouseOverLink = string(from: link.url, length: link.len)
      return true

    case GHOSTTY_ACTION_RENDERER_HEALTH:
      state.rendererHealth = action.action.renderer_health
      return true

    case GHOSTTY_ACTION_OPEN_URL:
      let openUrl = action.action.open_url
      state.openUrlKind = openUrl.kind
      let rawUrl = string(from: openUrl.url, length: openUrl.len)
      state.openUrl = rawUrl
      if let request = ghosttyOpenURLRequest(urlString: rawUrl, kind: openUrl.kind) {
        SupaLogger("GhosttySurfaceBridge").debug("OPEN_URL raw=\(rawUrl ?? "nil") resolved=\(request.url)")
        NSWorkspace.shared.open(request.url)
      }
      return true

    case GHOSTTY_ACTION_COLOR_CHANGE:
      let change = action.action.color_change
      // Only OSC 11 (background) drives the window tint; storing other kinds
      // here would clobber the active background and reset the tint to theme.
      guard change.kind == GHOSTTY_ACTION_COLOR_KIND_BACKGROUND else { return true }
      state.colorChangeKind = change.kind
      state.colorChangeR = change.r
      state.colorChangeG = change.g
      state.colorChangeB = change.b
      onColorChanged?()
      return true

    default:
      return false
    }
  }

  private func handleSearchAndScroll(_ action: ghostty_action_s) -> Bool {
    switch action.tag {
    case GHOSTTY_ACTION_SCROLLBAR:
      let scroll = action.action.scrollbar
      ingestScrollbarReport(ScrollbarReport(total: scroll.total, offset: scroll.offset, length: scroll.len))
      return true

    case GHOSTTY_ACTION_START_SEARCH:
      let search =
        state.search
        ?? GhosttySurfaceSearch(clock: clock) { [weak self] in self?.surfaceView?.performBindingAction($0) }
      if let needle = string(from: action.action.start_search.needle), !needle.isEmpty {
        search.search(for: needle)
      }
      search.wantsFocus = true
      state.search = search
      return true

    case GHOSTTY_ACTION_END_SEARCH:
      state.search?.cancelPending()
      state.search = nil
      return true

    case GHOSTTY_ACTION_SEARCH_TOTAL:
      let total = action.action.search_total.total
      state.search?.report(total: total < 0 ? nil : Int(total))
      return true

    case GHOSTTY_ACTION_SEARCH_SELECTED:
      let selected = action.action.search_selected.selected
      state.search?.selected = selected < 0 ? nil : Int(selected)
      return true

    default:
      return false
    }
  }

  private func handleSizeAndKey(_ action: ghostty_action_s) -> Bool {
    switch action.tag {
    case GHOSTTY_ACTION_SIZE_LIMIT:
      let sizeLimit = action.action.size_limit
      state.sizeLimitMinWidth = sizeLimit.min_width
      state.sizeLimitMinHeight = sizeLimit.min_height
      state.sizeLimitMaxWidth = sizeLimit.max_width
      state.sizeLimitMaxHeight = sizeLimit.max_height
      return true

    case GHOSTTY_ACTION_INITIAL_SIZE:
      let initial = action.action.initial_size
      state.initialSizeWidth = initial.width
      state.initialSizeHeight = initial.height
      return true

    case GHOSTTY_ACTION_CELL_SIZE:
      let cell = action.action.cell_size
      surfaceView?.updateCellSize(width: cell.width, height: cell.height)
      return true

    case GHOSTTY_ACTION_RESET_WINDOW_SIZE:
      state.resetWindowSizeCount += 1
      return true

    case GHOSTTY_ACTION_KEY_SEQUENCE:
      let seq = action.action.key_sequence
      state.keySequenceActive = seq.active
      state.keySequenceTrigger = seq.trigger
      return true

    case GHOSTTY_ACTION_KEY_TABLE:
      let table = action.action.key_table
      state.keyTableTag = table.tag
      switch table.tag {
      case GHOSTTY_KEY_TABLE_ACTIVATE:
        state.keyTableName = string(
          from: table.value.activate.name, length: table.value.activate.len)
        state.keyTableDepth += 1
      case GHOSTTY_KEY_TABLE_DEACTIVATE:
        state.keyTableName = nil
        if state.keyTableDepth > 0 {
          state.keyTableDepth -= 1
        }
      case GHOSTTY_KEY_TABLE_DEACTIVATE_ALL:
        state.keyTableName = nil
        state.keyTableDepth = 0
      default:
        state.keyTableName = nil
      }
      return true

    default:
      return false
    }
  }

  private func handleConfigAndShell(_ action: ghostty_action_s) -> Bool {
    switch action.tag {
    case GHOSTTY_ACTION_SECURE_INPUT:
      state.secureInput = action.action.secure_input
      switch action.action.secure_input {
      case GHOSTTY_SECURE_INPUT_ON:
        surfaceView?.passwordInput = true
      case GHOSTTY_SECURE_INPUT_OFF:
        surfaceView?.passwordInput = false
      case GHOSTTY_SECURE_INPUT_TOGGLE:
        surfaceView?.passwordInput.toggle()
      default:
        break
      }
      return true

    case GHOSTTY_ACTION_FLOAT_WINDOW:
      state.floatWindow = action.action.float_window
      return true

    case GHOSTTY_ACTION_RELOAD_CONFIG:
      state.reloadConfigSoft = action.action.reload_config.soft
      return true

    case GHOSTTY_ACTION_CONFIG_CHANGE:
      state.configChangeCount += 1
      return true

    case GHOSTTY_ACTION_OPEN_CONFIG:
      state.openConfigCount += 1
      return true

    case GHOSTTY_ACTION_PRESENT_TERMINAL:
      state.presentTerminalCount += 1
      return true
    case GHOSTTY_ACTION_QUIT_TIMER:
      state.quitTimer = action.action.quit_timer
      return true

    default:
      return false
    }
  }

  private func string(from pointer: UnsafePointer<CChar>?) -> String? {
    guard let pointer else { return nil }
    return String(cString: pointer)
  }

  private func string(from pointer: UnsafePointer<CChar>?, length: Int) -> String? {
    guard let pointer, length > 0 else { return nil }
    let data = Data(bytes: pointer, count: length)
    return String(data: data, encoding: .utf8)
  }

  private func string(from pointer: UnsafePointer<CChar>?, length: UInt) -> String? {
    string(from: pointer, length: Int(length))
  }

  private func string(from pointer: UnsafePointer<CChar>?, length: UInt64) -> String? {
    string(from: pointer, length: Int(length))
  }
}
