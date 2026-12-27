import AppKit
import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Testing

@testable import supacode

/// Locks the switch contract: a worktree's mounted tree survives deselection,
/// so no live Ghostty surface is ever reparented by a selection change.
@MainActor
struct WorktreeTerminalStackViewTests {
  @Test func mountingHonorsTheCoordinatedRetentionSetBeyondEightTrees() {
    let fixture = Fixture()
    let retained = (0..<12).map { Worktree.ID("/tmp/repo/cheap-\($0)") }
    for id in retained {
      fixture.stack.select(fixture.inputs(id.rawValue), retaining: retained)
    }
    #expect(fixture.stack.mountedWorktreeIDs == retained)
  }

  @Test func shrinkingRetentionEvictsHiddenTreesWithoutRewritingTheSelectedRoot() {
    let fixture = Fixture()
    let first = fixture.inputs("/tmp/repo/wt-a")
    let second = fixture.inputs("/tmp/repo/wt-b")
    fixture.select(first)
    fixture.select(second)
    let writes = fixture.stack.hostedRootWrites
    fixture.stack.select(second, retaining: [])
    #expect(fixture.stack.mountedWorktreeIDs == [second.worktree.id])
    #expect(fixture.stack.hostedView(for: first.worktree.id) == nil)
    #expect(fixture.stack.hostedRootWrites == writes)
  }

  /// The shared references a stack's inputs carry, minted once per test so
  /// only the worktree distinguishes two input values.
  @MainActor
  private struct Fixture {
    let stack = WorktreeTerminalStackView()
    let contentRuntime = ContentRuntime()
    let commandKeys = CommandKeyObserver()
    let manager: WorktreeTerminalManager
    let terminalsStore: StoreOf<TerminalsFeature>
    let shortcuts: GhosttyShortcutManager

    init() {
      let runtime = GhosttyRuntime()
      manager = WorktreeTerminalManager(runtime: runtime)
      terminalsStore = Store(initialState: TerminalsFeature.State()) { TerminalsFeature() }
      shortcuts = GhosttyShortcutManager(runtime: runtime)
    }

    func select(_ inputs: WorktreeTerminalInputs?) {
      terminalsStore.send(.selectedWorktreeChanged(inputs?.worktree.id))
      stack.select(inputs, retaining: terminalsStore.withState { $0.recentWorktreeIDs })
    }

    func inputs(_ id: String) -> WorktreeTerminalInputs {
      WorktreeTerminalInputs(
        worktree: Worktree(
          id: WorktreeID(id),
          name: URL(fileURLWithPath: id).lastPathComponent,
          detail: "detail",
          workingDirectory: URL(fileURLWithPath: id),
          repositoryRootURL: URL(fileURLWithPath: "/tmp/repo")
        ),
        manager: manager,
        terminalsStore: terminalsStore,
        runtime: contentRuntime,
        ghosttyShortcuts: shortcuts,
        commandKeyObserver: commandKeys
      )
    }
  }

  @Test func reselectingTheSameWorktreeLeavesTheHostedRootAlone() {
    let fixture = Fixture()
    let inputs = fixture.inputs("/tmp/repo/wt-a")

    fixture.select(inputs)
    #expect(fixture.stack.hostedRootWrites == 1)

    fixture.select(inputs)
    #expect(fixture.stack.hostedRootWrites == 1)
    #expect(fixture.stack.mountedWorktreeIDs == [inputs.worktree.id])
  }

  @Test func switchingKeepsTheOutgoingTreeMountedAndHidden() {
    let fixture = Fixture()
    let first = fixture.inputs("/tmp/repo/wt-a")
    let second = fixture.inputs("/tmp/repo/wt-b")

    fixture.select(first)
    let firstHost = fixture.stack.hostedView(for: first.worktree.id)
    fixture.select(second)

    #expect(fixture.stack.selectedWorktreeID == second.worktree.id)
    // Same view object, still in the hierarchy: nothing it hosts was detached,
    // so nothing under it was reparented.
    #expect(fixture.stack.hostedView(for: first.worktree.id) === firstHost)
    #expect(firstHost?.superview === fixture.stack)
    #expect(firstHost?.isHidden == true)
    #expect(fixture.stack.hostedView(for: second.worktree.id)?.isHidden == false)
  }

  @Test func switchingBackReusesTheMountedTree() {
    let fixture = Fixture()
    let first = fixture.inputs("/tmp/repo/wt-a")
    let second = fixture.inputs("/tmp/repo/wt-b")

    fixture.select(first)
    let firstHost = fixture.stack.hostedView(for: first.worktree.id)
    fixture.select(second)
    fixture.select(first)

    #expect(fixture.stack.hostedView(for: first.worktree.id) === firstHost)
    #expect(firstHost?.isHidden == false)
    #expect(fixture.stack.hostedView(for: second.worktree.id)?.isHidden == true)
    #expect(fixture.stack.mountedWorktreeIDs == [second.worktree.id, first.worktree.id])
  }

  /// The keyboard can sit on a text field (find bar, tab rename), not only on a
  /// surface, so the handoff asks the whole outgoing tree — a field answers
  /// through its field editor, mounted inside it.
  @Test func aTextFieldInTheTreeCountsAsHoldingTheKeyboard() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
      styleMask: [.titled],
      backing: .buffered,
      defer: true
    )
    let tree = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
    tree.addSubview(field)
    window.contentView?.addSubview(tree)

    #expect(!WorktreeTerminalStackView.containsFirstResponder(tree))
    #expect(window.makeFirstResponder(field))
    #expect(WorktreeTerminalStackView.containsFirstResponder(tree))

    // Parking on the window is what the handoff does to free the keyboard.
    window.makeFirstResponder(nil)
    #expect(!WorktreeTerminalStackView.containsFirstResponder(tree))
  }

  /// A transient detail state (loading, multi-selection, archived list) parks
  /// the stack instead of unmounting it, so returning costs nothing.
  @Test func parkingKeepsEveryTreeMountedAndHidden() {
    let fixture = Fixture()
    let first = fixture.inputs("/tmp/repo/wt-a")
    let second = fixture.inputs("/tmp/repo/wt-b")

    fixture.select(first)
    fixture.select(second)
    let firstHost = fixture.stack.hostedView(for: first.worktree.id)
    let secondHost = fixture.stack.hostedView(for: second.worktree.id)

    fixture.select(nil)

    #expect(fixture.stack.selectedWorktreeID == nil)
    #expect(fixture.stack.hostedView(for: first.worktree.id) === firstHost)
    #expect(fixture.stack.hostedView(for: second.worktree.id) === secondHost)
    #expect(firstHost?.superview === fixture.stack)
    #expect(secondHost?.superview === fixture.stack)
    #expect(firstHost?.isHidden == true)
    #expect(secondHost?.isHidden == true)

    fixture.select(second)
    #expect(fixture.stack.hostedView(for: second.worktree.id) === secondHost)
    #expect(secondHost?.isHidden == false)
    #expect(fixture.stack.mountedWorktreeIDs == [first.worktree.id, second.worktree.id])
  }

  /// Visibility has to be re-derivable from the stack's own state. Every other
  /// test drives `select()`, which is exactly why none of them can see a
  /// selection update that never arrives — and a stale one leaves another
  /// worktree's live tree on screen for the rest of the session.
  @Test func layoutReassertsVisibilityWithoutASelection() {
    let fixture = Fixture()
    let first = fixture.inputs("/tmp/repo/wt-a")
    let second = fixture.inputs("/tmp/repo/wt-b")
    fixture.select(first)
    fixture.select(second)
    // Stands in for the outgoing tree never being told to hide.
    fixture.stack.hostedView(for: first.worktree.id)?.isHidden = false

    fixture.stack.layout()

    #expect(fixture.stack.hostedView(for: first.worktree.id)?.isHidden == true)
    #expect(fixture.stack.hostedView(for: second.worktree.id)?.isHidden == false)
  }

  /// Every hosted-root write renders the whole tree again, and a request comes
  /// and goes on each worktree switch.
  @Test(.dependencies) func everyFocusRequestIsServedWithoutRewritingTheRoot() {
    let fixture = Fixture()
    let inputs = fixture.inputs("/tmp/repo/wt-a")
    let host = fixture.manager.host(for: inputs.worktree)
    // No terminal is open, so a served request shows as a latched claim, which
    // deselecting the host drops again.
    func servesFocus(requested: Bool) -> Bool {
      host.setWorktreeSelected(true)
      host.setWorktreeSelected(false)
      fixture.stack.select(inputs, retaining: [], requestsFocus: requested)
      return host.pendingFocusClaim
    }

    #expect(servesFocus(requested: true))
    // Still up until the store has consumed it; serving it again would take
    // the keyboard back from wherever the user has gone since.
    #expect(!servesFocus(requested: true))
    #expect(!servesFocus(requested: false))
    #expect(servesFocus(requested: true))
    #expect(fixture.stack.hostedRootWrites == 1)
  }

  /// Stands in for the views above the stack, where AppKit ends up setting the arrow.
  private final class CursorUpdateRecorder: NSView {
    var updates = 0
    override func cursorUpdate(with event: NSEvent) { updates += 1 }
  }

  @Test func cursorUpdatesUnderARestingPointerPassOnlyOnce() throws {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
      styleMask: [.titled], backing: .buffered, defer: true)
    let above = CursorUpdateRecorder()
    let stack = WorktreeTerminalStackView()
    var pointer = NSPoint(x: 10, y: 10)
    stack.pointerLocation = { pointer }
    above.addSubview(stack)
    window.contentView = above
    let event = try #require(
      NSEvent.enterExitEvent(
        with: .cursorUpdate, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
    NSCursor.arrow.set()
    defer { NSCursor.arrow.set() }

    stack.cursorUpdate(with: event)
    stack.cursorUpdate(with: event)
    #expect(above.updates == 1)

    pointer.x += 1
    stack.cursorUpdate(with: event)
    #expect(above.updates == 2)

    // A divider or a text field had set its own cursor; the arrow has to come back.
    NSCursor.iBeam.set()
    stack.cursorUpdate(with: event)
    #expect(above.updates == 3)

    // Another app was in front, so its cursor may still be on screen.
    NSCursor.arrow.set()
    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
    stack.cursorUpdate(with: event)
    #expect(above.updates == 4)
  }

  @Test func mountingPastTheLimitEvictsTheLeastRecentlySelected() {
    let fixture = Fixture()
    let visited = (0...8).map { fixture.inputs("/tmp/repo/wt-\($0)") }

    for inputs in visited {
      fixture.select(inputs)
    }

    #expect(fixture.stack.mountedWorktreeIDs.count == 8)
    #expect(fixture.stack.hostedView(for: visited[0].worktree.id) == nil)
    #expect(fixture.stack.selectedWorktreeID == visited[visited.count - 1].worktree.id)
  }
}
