import AppKit
import IOSurface

/// What closing a tab would stop. The gate, the question and the last check
/// before closing all go by this one answer.
nonisolated enum TabWork: Equatable {
  case none
  case agent(AgentStatus)
  case script
  case program
  /// Nothing can tell what still runs in these two.
  case asleep
  case connectionLost
}

/// A tab's live content: stable identity, a renderer once the session has
/// started, and enough recorded state to snapshot across hibernation.
@MainActor
protocol TabContent: AnyObject {
  var id: ContentID { get }
  var kind: ContentKind { get }
  /// The hosted view; nil until the session starts and while hibernated.
  var renderer: NSView? { get }
  var work: TabWork { get }
  /// Whether the renderer can be torn down with the session surviving (a
  /// terminal whose process lives in zmx).
  var isHibernatable: Bool { get }
  /// Estimated live or restored renderer cost for the optional retention budget.
  var estimatedRetentionBytes: UInt64 { get }
  /// Spawns the session eagerly at an explicit geometry; a second call while
  /// the renderer is alive is a no-op.
  func startSession(at geometry: ContentGeometry)
  /// Tears down the renderer while the underlying session lives on, recording
  /// whatever the content needs to restore.
  func hibernate()
  /// Releases the renderer and its live resources immediately on discard, so
  /// teardown runs at a deterministic point instead of a later dealloc.
  func tearDown()
  /// Live, observable chrome for the tab strip; nil renders a bare tab.
  var chrome: (any TabChrome)? { get }
  /// Live, observable toolbar floating over the content region; nil shows none.
  var toolbar: (any TabContentToolbar)? { get }
  /// The current persistable state, including restoration data.
  func snapshot() -> ContentSnapshot
}

extension TabContent {
  // Most content has nothing to stop; terminals say what runs in them.
  var work: TabWork { .none }
  // Hibernation is opt-in: only content whose session outlives the renderer
  // may claim it.
  var isHibernatable: Bool { false }
  var estimatedRetentionBytes: UInt64 { ContentRetentionPolicy.unknownContentBytes }
  // Renderless content has nothing to release.
  func tearDown() {}
  // Chrome is opt-in per content kind.
  var chrome: (any TabChrome)? { nil }
  // A toolbar is opt-in per content kind.
  var toolbar: (any TabContentToolbar)? { nil }
}

/// Where in the layout a content is being created; a runtime hint for the
/// factory (terminals map it to Ghostty's surface context), never persisted.
nonisolated enum ContentOrigin: Equatable, Sendable {
  /// The first content of an empty layout.
  case first
  /// A tab added to an existing pane.
  case tab
  /// The initial tab of a freshly split pane.
  case split
  /// Content rebuilt from persisted state after a relaunch.
  case restored
}

/// Everything the factory needs to build one tab's content, kind and all.
nonisolated struct ContentRequest: Equatable, Sendable {
  var worktreeID: Worktree.ID
  var tabID: TabID
  var contentID: ContentID
  var content: ContentState
  var origin: ContentOrigin
  /// Source content whose live session seeds inheritable config (cwd, font).
  var inheritedFrom: ContentID?

  init(
    worktreeID: Worktree.ID,
    tabID: TabID,
    contentID: ContentID,
    content: ContentState,
    origin: ContentOrigin,
    inheritedFrom: ContentID? = nil
  ) {
    self.worktreeID = worktreeID
    self.tabID = tabID
    self.contentID = contentID
    self.content = content
    self.origin = origin
    self.inheritedFrom = inheritedFrom
  }
}

/// Renderless content that never starts a session; the fallback when a
/// factory cannot build the real thing, for any content kind.
@MainActor
final class InertTabContent: TabContent {
  let id: ContentID
  private let state: ContentState

  init(id: ContentID, state: ContentState) {
    self.id = id
    self.state = state
  }

  var kind: ContentKind { state.kind }

  var renderer: NSView? { nil }

  // The session it stands for may still run.
  var work: TabWork { .asleep }

  func startSession(at geometry: ContentGeometry) {}

  func hibernate() {}

  func snapshot() -> ContentSnapshot {
    ContentSnapshot(id: id, state: state)
  }
}

/// Terminal content backed by a Ghostty surface. The process itself lives in
/// zmx, so hibernation only drops the renderer, never the session.
@MainActor
final class TerminalContent: TabContent {
  let id: ContentID
  let kind: ContentKind = .terminal
  /// Instance-owned so badges, progress, and locks survive hibernation.
  let terminalChrome = TerminalTabChrome()
  /// Instance-owned so the find bar tracks this content's surface.
  private let searchToolbar: TerminalSearchToolbar

  var chrome: (any TabChrome)? { terminalChrome }
  var toolbar: (any TabContentToolbar)? { searchToolbar }

  /// Which spawn a `makeSurface` call is; one-shot inheritance (source cwd,
  /// font, split context) applies to the first only, never a re-wake.
  nonisolated enum SpawnPhase: Equatable, Sendable {
    case first
    case rewake
  }

  /// A constructed surface plus whether its process lives in zmx, which is
  /// what makes renderer teardown recoverable.
  nonisolated struct SpawnedSurface {
    let view: GhosttySurfaceView
    let usesZmx: Bool
  }

  // Surface construction needs heavy config owned elsewhere, so it is
  // injected; it receives the current recorded state so a wake replans from
  // the hibernation-recorded grid and cwd, not the creation-time seed.
  private let makeSurface: (ContentGeometry, TerminalContentState, SpawnPhase) -> SpawnedSurface
  // Latest recorded terminal state, so hibernated snapshots stay truthful.
  private var state: TerminalContentState
  private var surfaceView: GhosttySurfaceView?
  private var usesZmx = false
  private var hasSpawned = false

  init(
    id: ContentID,
    makeSurface: @escaping (ContentGeometry, TerminalContentState, SpawnPhase) -> SpawnedSurface,
    initialState: TerminalContentState
  ) {
    self.id = id
    self.makeSurface = makeSurface
    self.state = initialState
    self.searchToolbar = TerminalSearchToolbar(contentID: id)
  }

  var renderer: NSView? { surfaceView }

  var estimatedRetentionBytes: UInt64 {
    if let target = surfaceView?.layer?.contents as? IOSurface {
      return ContentRetentionPolicy.terminalBytes(
        displayedTargetBytes: UInt64(max(0, target.allocationSize)))
    }
    let size =
      state.frozenGrid.map { CGSize(width: $0.backingWidth, height: $0.backingHeight) }
      ?? ContentGeometry.fallback.pixelSize
    let bytes = size.width * size.height * 4
    guard bytes.isFinite, bytes > 0, bytes < Double(UInt64.max) else { return .max }
    return ContentRetentionPolicy.terminalBytes(displayedTargetBytes: UInt64(bytes.rounded(.up)))
  }

  // A locked tab (completed blocking script) parks its runner alive, so
  // Ghostty keeps reporting confirm-quit for work nothing can lose; the lock
  // is the gate, NOT Ghostty's read-only bit, which a user can toggle on a
  // genuinely busy terminal.
  // A lost connection says nothing about the session on the host, which closing the tab ends too.
  // An agent can work in the background, where Ghostty sees only a prompt, and goes on after its mark was read.
  var work: TabWork {
    guard !terminalChrome.isReadOnly else { return .none }
    if let ending = terminalChrome.ending {
      switch ending {
      case .connectionLost: return .connectionLost
      // Only the zmx client ended for certain; its session may run on.
      case .endedRightAway where usesZmx: return .connectionLost
      case .endedRightAway, .script: return .none
      }
    }
    let agent = terminalChrome.agent
    if let interrupted = agent?.interrupted { return .agent(interrupted) }
    if terminalChrome.isScriptRunning { return .script }
    guard let surfaceView else { return .asleep }
    guard surfaceView.needsCloseConfirmation else { return .none }
    return agent.map(TabWork.agent) ?? .program
  }

  // Only a zmx-backed live surface can drop its renderer and reattach. An ended one would come back as a new shell.
  var isHibernatable: Bool { surfaceView != nil && usesZmx && terminalChrome.ending == nil }

  func startSession(at geometry: ContentGeometry) {
    guard surfaceView == nil else { return }
    let spawned = makeSurface(geometry, state, hasSpawned ? .rewake : .first)
    surfaceView = spawned.view
    searchToolbar.surfaceView = spawned.view
    usesZmx = spawned.usesZmx
    hasSpawned = true
  }

  func hibernate() {
    guard let surfaceView else { return }
    state = recordedState(from: surfaceView)
    surfaceView.closeSurfaceDeferringFree()
    self.surfaceView = nil
    searchToolbar.surfaceView = nil
  }

  // Detach the Ghostty surface at event time: leaving it to the view's dealloc
  // would run teardown mid-render when SwiftUI drops the last reference. The
  // free itself is deferred, so the layout redraws without waiting on it.
  func tearDown() {
    surfaceView?.closeSurfaceDeferringFree()
    surfaceView = nil
    searchToolbar.surfaceView = nil
  }

  func snapshot() -> ContentSnapshot {
    guard let surfaceView else {
      return ContentSnapshot(id: id, state: .terminal(state))
    }
    return ContentSnapshot(id: id, state: .terminal(recordedState(from: surfaceView)))
  }

  // Live values when the surface can report them, else the last recorded ones.
  private func recordedState(from surfaceView: GhosttySurfaceView) -> TerminalContentState {
    TerminalContentState(
      workingDirectory: surfaceView.bridge.state.pwd ?? state.workingDirectory,
      agents: state.agents,
      frozenGrid: surfaceView.captureFrozenGrid() ?? state.frozenGrid,
      launch: state.launch
    )
  }
}
