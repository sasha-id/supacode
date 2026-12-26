import AppKit
import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// Everything one worktree's terminal tree renders from, as one value.
///
/// `WorktreeLayoutView` holds `@State` and so cannot be `Equatable` itself;
/// this is its whole input surface, which lets the stack rewrite a hosted root
/// only when something the tree actually reads moved.
struct WorktreeTerminalInputs: Equatable {
  let worktree: Worktree
  let manager: WorktreeTerminalManager
  let terminalsStore: StoreOf<TerminalsFeature>
  let runtime: ContentRuntime
  var isSelected = true
  var isLifecycleBusy = false
  let ghosttyShortcuts: GhosttyShortcutManager
  let commandKeyObserver: CommandKeyObserver

  func deselected() -> Self {
    var copy = self
    copy.isSelected = false
    return copy
  }
}

/// The hosted root of one worktree's terminal tree. Environment objects do not
/// cross a hosting boundary, so the ones the pane tree needs are re-injected.
struct WorktreeTerminalRoot: View {
  let inputs: WorktreeTerminalInputs

  var body: some View {
    WorktreeLayoutView(
      worktree: inputs.worktree,
      manager: inputs.manager,
      terminalsStore: inputs.terminalsStore,
      runtime: inputs.runtime,
      isSelected: inputs.isSelected,
      isLifecycleBusy: inputs.isLifecycleBusy
    )
    .environment(inputs.ghosttyShortcuts)
    .environment(inputs.commandKeyObserver)
    .kitTheme(inputs.ghosttyShortcuts.kitTheme)
  }
}

/// Mounts the selected worktree's terminal tree and keeps the recently visited
/// ones mounted but hidden, so selecting another worktree flips visibility
/// instead of tearing the hosting chain down and reparenting live surfaces.
struct WorktreeTerminalStack: View {
  /// nil parks the stack: every tree stays mounted but hidden, so a transient
  /// detail state (loading, multi-selection, archived list) never tears the
  /// hosting chain down.
  let inputs: WorktreeTerminalInputs?
  /// Asks for the keyboard. Not one of the inputs: a request is raised and
  /// consumed within a switch, and each change would render the tree again.
  let requestsFocus: Bool

  var body: some View {
    WorktreeTerminalStackBridge(
      inputs: inputs,
      requestsFocus: requestsFocus,
      retainedWorktreeIDs: inputs?.terminalsStore.recentWorktreeIDs ?? []
    )
  }
}

private struct WorktreeTerminalStackBridge: NSViewRepresentable {
  let inputs: WorktreeTerminalInputs?
  let requestsFocus: Bool
  let retainedWorktreeIDs: [Worktree.ID]

  func makeNSView(context: Context) -> WorktreeTerminalStackView {
    WorktreeTerminalStackView()
  }

  func updateNSView(_ nsView: WorktreeTerminalStackView, context: Context) {
    nsView.select(inputs, retaining: retainedWorktreeIDs, requestsFocus: requestsFocus)
  }

  // It always fills its space; without this SwiftUI measures the tree with Auto Layout.
  func sizeThatFits(
    _ proposal: ProposedViewSize, nsView: WorktreeTerminalStackView, context: Context
  ) -> CGSize? {
    proposal.replacingUnspecifiedDimensions()
  }
}

@MainActor
final class WorktreeTerminalStackView: NSView {
  private static let logger = SupaLogger("Terminal")
  private var hosted: [Worktree.ID: NSHostingView<WorktreeTerminalRoot>] = [:]
  /// Mounted worktrees, least recently selected first.
  private var mountOrder: [Worktree.ID] = []
  /// Hosted-root writes since creation; the gate that suppresses them is
  /// otherwise unobservable from a test.
  private(set) var hostedRootWrites = 0
  private(set) var selectedWorktreeID: Worktree.ID?
  /// Whether the keyboard was inside the stack when it was parked, so
  /// re-selecting can hand it back instead of leaving focus wherever the
  /// transient overlay dropped it.
  private var parkedHeldKeyboard = false
  /// Whether the last pass already carried the focus request, which stays up
  /// until the store has consumed it.
  private var servedFocusRequest = false
  /// Where the pointer was at the last cursor update passed on, until the window is key again.
  private var cursorUpdateLocation: NSPoint?
  var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }

  var mountedWorktreeIDs: [Worktree.ID] { mountOrder }

  /// Visibility is re-derived here as well as in `select(_:retaining:)`, so a
  /// selection update that never reaches the representable cannot leave another
  /// worktree's live tree on screen for the rest of the session. The pass is a
  /// dictionary walk over at most a handful of trees, and every write is
  /// guarded by a compare, so an already-correct stack costs nothing.
  override func layout() {
    super.layout()
    applyVisibility()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    applyVisibility()
    // Another app may have changed the cursor meanwhile, with the pointer at rest.
    NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
    NotificationCenter.default.addObserver(
      self, selector: #selector(forgetCursorUpdate), name: NSWindow.didBecomeKeyNotification, object: window)
  }

  @objc private func forgetCursorUpdate() {
    cursorUpdateLocation = nil
  }

  /// An update that gets here was claimed by no view below, so it ends with AppKit setting the
  /// arrow. Swapping the view under a resting pointer sends one each time, and with a customised
  /// pointer every set renders the image again, even for the arrow already on screen.
  override func cursorUpdate(with event: NSEvent) {
    let location = pointerLocation()
    guard location != cursorUpdateLocation || NSCursor.current != .arrow else { return }
    cursorUpdateLocation = location
    super.cursorUpdate(with: event)
  }

  /// The hosting view a worktree's tree lives in, for asserting that a switch
  /// left it in place.
  func hostedView(for worktreeID: Worktree.ID) -> NSView? {
    hosted[worktreeID]
  }

  func select(
    _ inputs: WorktreeTerminalInputs?,
    retaining retainedWorktreeIDs: [Worktree.ID],
    requestsFocus: Bool = false
  ) {
    let interval = TerminalPerformance.begin("Worktree host selection")
    defer { TerminalPerformance.end("Worktree host selection", interval) }
    let isNewFocusRequest = requestsFocus && !servedFocusRequest
    servedFocusRequest = requestsFocus
    guard let inputs else {
      park()
      return
    }
    let worktreeID = inputs.worktree.id
    let selectionMoved = selectedWorktreeID != worktreeID
    let resumesFromPark = selectionMoved && selectedWorktreeID == nil && parkedHeldKeyboard
    parkedHeldKeyboard = false
    // Read before anything hides: AppKit leaves first responder inside a hidden
    // subtree, so whatever the outgoing tree holds — a surface, the find bar's
    // field, a rename field — has to be handed over by hand.
    let outgoing = selectionMoved ? selectedWorktreeID.flatMap { hosted[$0] } : nil
    let outgoingHoldsKeyboard = outgoing.map { Self.containsFirstResponder($0) } ?? false
    if let previousID = selectedWorktreeID, selectionMoved {
      deselect(previousID)
    }
    let hosting = hosted[worktreeID] ?? mount(worktreeID: worktreeID, inputs: inputs)
    write(inputs, to: hosting)
    selectedWorktreeID = worktreeID
    mountOrder.removeAll { $0 == worktreeID }
    mountOrder.append(worktreeID)
    applyVisibility()
    if selectionMoved {
      // Hiding a tree drops its holes from the window tint without moving any
      // region, so nothing else would mark the mask dirty.
      WindowTintMaskRegistry.regionVisibilityDidChange(in: self)
      Self.logger.debug(
        "Stack selection \(worktreeID.rawValue) mounted=\(mountOrder.map(\.rawValue)) writes=\(hostedRootWrites)"
      )
    }
    if let outgoing, outgoingHoldsKeyboard {
      handOverFirstResponder(from: outgoing, to: worktreeID, manager: inputs.manager)
    } else if resumesFromPark || isNewFocusRequest || (requestsFocus && selectionMoved) {
      // Parking took the keyboard away by hand; selecting again gives it back.
      // A request for the worktree already on screen changes no selection.
      inputs.manager.hostIfExists(for: worktreeID)?.focusSelectedTab()
    }
    evictOutsideRetention(Set(retainedWorktreeIDs).union([worktreeID]))
  }

  /// Derives every tree's visibility from `selectedWorktreeID` — the one place
  /// that decides it. Hiding a tree also takes the keyboard off it: AppKit
  /// resigns a first responder whose ancestor becomes hidden, which is what
  /// makes this the difference between showing another worktree's pane and
  /// typing into its agent.
  private func applyVisibility() {
    for (id, view) in hosted {
      let shouldHide = id != selectedWorktreeID
      if view.isHidden != shouldHide {
        view.isHidden = shouldHide
      }
    }
  }

  /// Deselects and hides the current tree without unmounting anything; the
  /// stack sits invisible under a transient overlay until the next selection.
  private func park() {
    guard let previousID = selectedWorktreeID else { return }
    let outgoing = hosted[previousID]
    parkedHeldKeyboard = outgoing.map { Self.containsFirstResponder($0) } ?? false
    deselect(previousID)
    selectedWorktreeID = nil
    if let outgoing, !outgoing.isHidden {
      outgoing.isHidden = true
      WindowTintMaskRegistry.regionVisibilityDidChange(in: self)
    }
    if parkedHeldKeyboard {
      window?.makeFirstResponder(nil)
    }
  }

  /// Hands the keyboard to the incoming worktree's focused terminal, then parks
  /// anything the outgoing tree still holds so a hidden tree never keeps first
  /// responder. A hibernated target latches the claim and lands it through
  /// `applySurfaceActivity` instead.
  private func handOverFirstResponder(
    from outgoing: NSView,
    to worktreeID: Worktree.ID,
    manager: WorktreeTerminalManager
  ) {
    manager.hostIfExists(for: worktreeID)?.focusSelectedTab()
    guard Self.containsFirstResponder(outgoing) else { return }
    outgoing.window?.makeFirstResponder(nil)
  }

  /// Whether the window's first responder lives inside `view`. An editing text
  /// field answers through its field editor, which is mounted inside it.
  static func containsFirstResponder(_ view: NSView) -> Bool {
    guard let responder = view.window?.firstResponder as? NSView else { return false }
    return responder.isDescendant(of: view)
  }

  /// Republishes the outgoing tree as deselected: it stays mounted, so nothing
  /// else tells it to stop claiming terminal focus or window activity.
  private func deselect(_ worktreeID: Worktree.ID) {
    guard let hosting = hosted[worktreeID] else { return }
    write(hosting.rootView.inputs.deselected(), to: hosting)
  }

  private func write(_ inputs: WorktreeTerminalInputs, to hosting: NSHostingView<WorktreeTerminalRoot>) {
    // Every assignment re-renders the whole tree behind the AppKit boundary,
    // so an unchanged root is left alone; the hosted body still re-runs on its
    // own observation of the store and the shared settings file.
    guard hosting.rootView.inputs != inputs else { return }
    hosting.rootView = WorktreeTerminalRoot(inputs: inputs)
    hostedRootWrites += 1
  }

  private func mount(
    worktreeID: Worktree.ID,
    inputs: WorktreeTerminalInputs
  ) -> NSHostingView<WorktreeTerminalRoot> {
    let hosting = NSHostingView(rootView: WorktreeTerminalRoot(inputs: inputs))
    hostedRootWrites += 1
    // Retained trees fill this container; their content need not be measured
    // again to derive minimum, ideal, or maximum host sizes.
    hosting.sizingOptions = []
    // The window uses a full-size content view; without this the hosted tree
    // insets below the titlebar wherever the stack overlaps it.
    hosting.safeAreaRegions = []
    hosting.translatesAutoresizingMaskIntoConstraints = false
    addSubview(hosting)
    NSLayoutConstraint.activate([
      hosting.leadingAnchor.constraint(equalTo: leadingAnchor),
      hosting.trailingAnchor.constraint(equalTo: trailingAnchor),
      hosting.topAnchor.constraint(equalTo: topAnchor),
      hosting.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    hosted[worktreeID] = hosting
    return hosting
  }

  private func evictOutsideRetention(_ retained: Set<Worktree.ID>) {
    for evicted in mountOrder where !retained.contains(evicted) {
      hosted.removeValue(forKey: evicted)?.removeFromSuperview()
    }
    mountOrder.removeAll { !retained.contains($0) }
  }
}
