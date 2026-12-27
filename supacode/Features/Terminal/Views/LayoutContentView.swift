import AppKit
import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// Renders one worktree's pane tree inside a stable AppKit container, so live
/// renderer views survive structural rebuilds without reparenting the whole
/// hierarchy, assistive tech sees an ordered pane list, and the window tint
/// mask tracks the terminal body. Layout-agnostic; the parent sizes it.
struct LayoutContentView: View {
  let store: StoreOf<LayoutFeature>
  let runtime: ContentRuntime
  /// The `unfocused-split-fill` dim painted over visible unfocused panes.
  var unfocusedOverlay = UnfocusedSplitOverlay()
  /// Worktree-scoped lookups the pane tree needs.
  let services: PaneRenderServices
  /// Workspace lifecycle work, represented on the focused pane's selected tab.
  var isLifecycleBusy = false
  // Captured here, in the outer SwiftUI world, and re-injected past the
  // NSHostingView boundary, which environment objects do not cross.
  @Environment(GhosttyShortcutManager.self) private var ghosttyShortcuts
  @Environment(CommandKeyObserver.self) private var commandKeyObserver

  var body: some View {
    // Body reads register the observation; the AppKit container below only
    // receives resolved values.
    let visiblePaneIDs = store.layout.tree.visibleLeaves()
    LayoutAXContainer(
      store: store,
      renderContext: PaneRenderContext(
        runtime: runtime,
        unfocusedOverlay: unfocusedOverlay,
        services: services,
        isLifecycleBusy: isLifecycleBusy,
        dragModel: services.dragModel
      ),
      ghosttyShortcuts: ghosttyShortcuts,
      commandKeyObserver: commandKeyObserver,
      // Windowed panes render in their own windows; their surfaces are not
      // this container's AX children.
      panes: visiblePaneIDs.compactMap { paneID in
        guard !store.windowedPaneIDs.contains(paneID) else { return nil }
        return store.layout.panes[id: paneID]?.selectedTab.flatMap { runtime.renderer(for: $0.content.id) }
      }
    )
  }
}

/// The `unfocused-split-fill` dim painted over visible unfocused panes.
struct UnfocusedSplitOverlay: Equatable {
  var fill: Color?
  var opacity: Double = 0
}

/// The values every pane renders with, constant across the tree; bundled so
/// the recursive node views forward one value instead of six.
///
/// The conformance is synthesized so a new member cannot silently escape the
/// hosting gate below; that also means every member has to stay a value or a
/// long-lived reference, since a stored closure would make each pane look
/// changed on every pass.
struct PaneRenderContext: Equatable {
  let runtime: ContentRuntime
  var unfocusedOverlay = UnfocusedSplitOverlay()
  var services: PaneRenderServices?
  var isLifecycleBusy = false
  /// Shared tab-drag source: a pane's split zones mount only while it is set,
  /// and gray out invalid drops.
  var dragModel = PaneTabDragModel()
}

/// Everything the hosted pane tree renders from that is not self-observing.
/// The store, the shortcut manager, and the command-key observer publish their
/// own changes into the nested hosting view, so only a change in one of these
/// identities or values means the hosted root has to be rewritten.
///
/// This is the pane tree's whole input surface, not a copy of it, so the
/// hosting gate below cannot fall out of step with what the tree renders.
struct PaneTreeInputs: Equatable {
  let store: StoreOf<LayoutFeature>
  let renderContext: PaneRenderContext
  var ghosttyShortcuts: GhosttyShortcutManager?
  var commandKeyObserver: CommandKeyObserver?
}

/// Renders the pane tree itself: the split structure over panes, each pane a
/// tab strip above its selected content.
struct LayoutPaneTreeView: View {
  let inputs: PaneTreeInputs

  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    let store = inputs.store
    Group {
      if let node = store.layout.tree.visibleNode {
        // Panes and the windowed set flow down by value, so a dismantling copy
        // cannot retarget a content host to post-swap state. Identity lives on
        // the leaves instead of the whole tree, so a split or close
        // re-identifies only the branch it changed.
        PaneNodeView(
          node: node, panes: store.layout.panes, windowedPaneIDs: store.windowedPaneIDs,
          store: store, renderContext: inputs.renderContext
        )
        // With every pane in its own window only their lines are left.
        .frame(maxHeight: .infinity, alignment: .top)
      } else {
        EmptyLayoutView()
      }
    }
    .environment(inputs.ghosttyShortcuts)
    .environment(inputs.commandKeyObserver)
    // The pane tree is hosted in a fresh `NSHostingView`, so the scene's chrome
    // text size has to be republished here to reach the tab strip.
    .appChromeTextSize(settingsFile.global.chromeTextSize)
    .kitTheme(inputs.ghosttyShortcuts?.kitTheme)
  }
}

/// Wraps the pane tree in an AppKit view exposing an ordered pane list to
/// assistive technologies, mirroring the split-tree container it replaces.
private struct LayoutAXContainer: NSViewRepresentable {
  let store: StoreOf<LayoutFeature>
  let renderContext: PaneRenderContext
  let ghosttyShortcuts: GhosttyShortcutManager?
  let commandKeyObserver: CommandKeyObserver?
  let panes: [NSView]

  func makeNSView(context: Context) -> LayoutAXContainerView {
    LayoutAXContainerView()
  }

  func updateNSView(_ nsView: LayoutAXContainerView, context: Context) {
    nsView.update(
      inputs: PaneTreeInputs(
        store: store, renderContext: renderContext,
        ghosttyShortcuts: ghosttyShortcuts, commandKeyObserver: commandKeyObserver),
      panes: panes
    )
  }
}

@MainActor
final class LayoutAXContainerView: NSView {
  // Typed hosting view (no `AnyView`) so re-assigning `rootView` lets SwiftUI
  // diff against a stable concrete view type.
  private var hostingView: NSHostingView<LayoutPaneTreeView>?
  /// Hosted-root writes since creation; the gate that suppresses them is
  /// otherwise unobservable from a test.
  private(set) var hostedRootWrites = 0
  private var panes: [NSView] = []
  private var panesLabel = "Terminal split: 0 panes"
  private var lastPaneIDs: [ObjectIdentifier] = []

  func update(inputs: PaneTreeInputs, panes: [NSView]) {
    if let hostingView {
      // Every assignment re-renders the whole tree behind the AppKit boundary,
      // so an unchanged root is left alone; the hosted body still re-runs on
      // its own observation of the store and the shared settings file.
      if hostingView.rootView.inputs != inputs {
        hostingView.rootView = LayoutPaneTreeView(inputs: inputs)
        hostedRootWrites += 1
      }
    } else {
      let hostingView = NSHostingView(rootView: LayoutPaneTreeView(inputs: inputs))
      hostedRootWrites += 1
      // The parent owns both dimensions through the edge constraints below.
      hostingView.sizingOptions = []
      // The window uses a full-size content view; without this the hosted
      // tree insets below the titlebar wherever the container overlaps it.
      hostingView.safeAreaRegions = []
      hostingView.translatesAutoresizingMaskIntoConstraints = false
      addSubview(hostingView)
      NSLayoutConstraint.activate([
        hostingView.leadingAnchor.constraint(equalTo: leadingAnchor),
        hostingView.trailingAnchor.constraint(equalTo: trailingAnchor),
        hostingView.topAnchor.constraint(equalTo: topAnchor),
        hostingView.bottomAnchor.constraint(equalTo: bottomAnchor),
      ])
      self.hostingView = hostingView
    }

    let newPaneIDs = panes.map(ObjectIdentifier.init)
    self.panes = panes
    panesLabel = "Terminal split: \(panes.count) pane" + (panes.count == 1 ? "" : "s")

    for (index, pane) in panes.enumerated() {
      (pane as? GhosttySurfaceView)?.setAccessibilityPaneIndex(index: index + 1, total: panes.count)
      // Expose panes as direct children of this split group for predictable
      // navigation.
      pane.setAccessibilityParent(self)
    }

    if newPaneIDs != lastPaneIDs {
      lastPaneIDs = newPaneIDs
      // Assistive tech may cache the AX tree; nudge it to re-query when pane
      // membership or order changes.
      NSAccessibility.post(element: self, notification: .layoutChanged)
    }
  }

  override func isAccessibilityElement() -> Bool {
    true
  }

  override func accessibilityRole() -> NSAccessibility.Role? {
    // AppKit doesn't provide a named constant for this role.
    NSAccessibility.Role(rawValue: "AXSplitGroup")
  }

  override func accessibilityLabel() -> String? {
    panesLabel
  }

  /// The terminals in pane order, then the rest of the hosted tree: tab strips, their buttons, ending lines.
  override func accessibilityChildren() -> [Any]? {
    guard let hostingView else { return panes }
    return (panes as [Any]) + NSAccessibility.unignoredChildren(from: [hostingView])
  }
}

/// Defense in depth: the parent gates on non-empty panes, so a consistent
/// layout always has a visible node; this only renders if that invariant slips.
private struct EmptyLayoutView: View {
  var body: some View {
    KitEmptyState("No open tabs", icon: .terminal)
  }
}

/// One node of the pane tree: a split renders its children with a draggable
/// divider, a leaf renders its pane.
private struct PaneNodeView: View {
  private static let logger = SupaLogger("LayoutContentView")

  let node: SplitTree<PaneID>.Node
  let panes: IdentifiedArrayOf<Pane>
  /// Frozen alongside `panes`: a live read here would let a dismantling copy
  /// swap a placeholder back to a strip and steal the survivor's renderer.
  let windowedPaneIDs: Set<PaneID>
  let store: StoreOf<LayoutFeature>
  let renderContext: PaneRenderContext

  var body: some View {
    switch node {
    case .leaf(let paneID):
      // The pane's own id, not the tree's shape: a split or close elsewhere
      // leaves this leaf's identity — and so its mounted surface — untouched.
      leafBody(paneID: paneID).id(paneID)
    case .split(let split):
      PaneSplitView(
        node: node, split: split, panes: panes, windowedPaneIDs: windowedPaneIDs,
        store: store, renderContext: renderContext)
    }
  }

  @ViewBuilder
  private func leafBody(paneID: PaneID) -> some View {
    if let pane = panes[id: paneID] {
      if windowedPaneIDs.contains(paneID) {
        WindowedPaneLine(pane: pane, store: store, renderContext: renderContext)
      } else {
        PaneStripView(
          pane: pane, windowedPaneIDs: windowedPaneIDs, store: store,
          runtime: renderContext.runtime,
          unfocusedOverlay: renderContext.unfocusedOverlay,
          services: renderContext.services,
          isLifecycleBusy: renderContext.isLifecycleBusy,
          dragModel: renderContext.dragModel)
      }
    } else {
      // Tree and panes disagree; render an explicit fallback, never a hole.
      KitEmptyState(
        "This pane could not be opened", text: "Open the worktree again to rebuild it.", icon: .warning
      )
      .onAppear {
        Self.logger.error("Tree leaf \(paneID.rawValue) has no pane; layout state is inconsistent.")
      }
    }
  }
}

/// A split of two child nodes; the divider drag resizes and a double-click
/// equalizes, both through the reducer.
private struct PaneSplitView: View {
  let node: SplitTree<PaneID>.Node
  let split: SplitTree<PaneID>.Split
  let panes: IdentifiedArrayOf<Pane>
  let windowedPaneIDs: Set<PaneID>
  let store: StoreOf<LayoutFeature>
  let renderContext: PaneRenderContext
  @Environment(\.kitTheme) private var theme

  /// The full-span preview direction when an in-flight span drop is anchored on
  /// one of this split's own panes; this split frames both, so it paints the
  /// highlight across the divider.
  private var spanPreviewDirection: SplitTree<PaneID>.NewDirection? {
    guard let target = renderContext.dragModel.spanTarget,
      split.left == .leaf(view: target.anchorPaneID) || split.right == .leaf(view: target.anchorPaneID)
    else { return nil }
    return target.direction
  }

  var body: some View {
    Group {
      if WindowedPaneLine.replaces(split.left, windowed: windowedPaneIDs)
        || WindowedPaneLine.replaces(split.right, windowed: windowedPaneIDs)
      {
        // The other side takes the room; the split comes back with the pane.
        VStack(spacing: 0) {
          child(split.left)
          theme.frame.frame(height: 6)
          child(split.right)
        }
      } else {
        SplitView(
          split.direction,
          ratio: split.ratio,
          left: { child(split.left) },
          right: { child(split.right) },
          onResize: { store.send(.resizePane(node: node, ratio: $0)) },
          onEqualize: { store.send(.equalizePanes) }
        )
      }
    }
    .overlay {
      if let spanPreviewDirection {
        PaneSpanDropPreview(direction: spanPreviewDirection).transition(.opacity)
      }
    }
    .animation(
      MotionPreference.reduceMotion ? nil : .easeInOut(duration: 0.15),
      value: spanPreviewDirection
    )
  }

  private func child(_ node: SplitTree<PaneID>.Node) -> some View {
    PaneNodeView(
      node: node, panes: panes, windowedPaneIDs: windowedPaneIDs, store: store, renderContext: renderContext)
  }
}

/// A pane: its tab strip and the selected tab's content. The pane value is a
/// parameter, never looked up from the store, so a dismantling copy of the
/// embedded tree cannot retarget the content host to post-swap selection.
/// `.windowed` renders the same strip in a pane's own window: no drop zones,
/// no dim.
struct PaneStripView: View {
  enum Context {
    case embedded
    case windowed
  }

  let pane: Pane
  let windowedPaneIDs: Set<PaneID>
  let store: StoreOf<LayoutFeature>
  let runtime: ContentRuntime
  var unfocusedOverlay = UnfocusedSplitOverlay()
  var services: PaneRenderServices?
  var isLifecycleBusy = false
  var context: Context = .embedded
  /// Shared tab-drag source; a pane window sets it but has no drop zones.
  var dragModel: PaneTabDragModel?
  /// Whose terminals a pane window shows, at the end of its strip.
  var windowHeader: PaneWindowHeaderModel?

  @Shared(.settingsFile) private var settingsFile
  @Environment(\.kitTheme) private var theme

  private var isFocused: Bool { store.layout.focusedPaneID == pane.id }

  /// Whether this pane should focus when the pointer moves over it. Read as a
  /// leaf (never threaded through the tree) so a settings change invalidates
  /// only pane strips, never the whole tree.
  private var followsHoverFocus: Bool {
    guard context == .embedded else { return false }
    switch settingsFile.global.hoverFocusMode {
    case .never: return false
    case .terminals: return pane.selectedTab?.content.kind == .terminal
    }
  }
  private var isZoomed: Bool {
    guard case .leaf(let leaf) = store.layout.tree.zoomed else { return false }
    return leaf == pane.id
  }

  /// Only a multi-pane view dims; the sole visible pane (single pane or
  /// zoomed) is always the working one. A windowed pane never dims, and its
  /// placeholder leaf does not count as company.
  private var isDimmed: Bool {
    guard context == .embedded, !isFocused else { return false }
    return Set(store.layout.tree.visibleLeaves()).subtracting(windowedPaneIDs).count > 1
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        // The window's own buttons stand there.
        if windowHeader != nil { Color.clear.frame(width: 72, height: 1) }
        PaneTabStrip(
          pane: pane,
          isFocusedPane: isFocused,
          isZoomed: isZoomed,
          isWindowed: context == .windowed,
          isLifecycleBusy: isLifecycleBusy,
          store: store,
          runtime: runtime,
          services: services,
          dragModel: dragModel
        )
        if let windowHeader {
          PaneWindowHeaderView(model: windowHeader) { store.send(.exitWindowMode(paneID: pane.id)) }
        }
      }
      Group {
        if let tab = pane.selectedTab {
          PaneRendererView(
            contentID: tab.content.id, runtime: runtime,
            unavailable: store.wakeFailedTabs.contains(tab.id)
              ? UnavailableTabView(tab: tab, isPaneFocused: isFocused, store: store) : nil,
            isDimmed: isDimmed, unfocusedOverlay: unfocusedOverlay, isListedByContainer: context == .embedded)
        } else {
          Color.clear
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      // Over the content, never beside it: a bar that takes rows resizes the
      // terminal, which redraws its program and restarts the search.
      .overlay(alignment: .topTrailing) {
        if let contentID = pane.selectedTab?.content.id {
          PaneContentToolbarView(contentID: contentID, runtime: runtime)
        }
      }
      // On the whole content region, so a dormant pane still takes drops.
      .overlay {
        if context == .embedded, let dragModel {
          PaneTabDragOverlay(dragModel: dragModel) {
            PaneSplitDropZones(pane: pane, store: store, dragModel: dragModel)
          }
        }
      }
      // Focus-follows-mouse. Click-through sensor over the content region only,
      // so hovering the tab strip never focuses.
      .overlay {
        if followsHoverFocus {
          PaneHoverFocusSensor {
            guard store.layout.focusedPaneID != pane.id,
              !windowedPaneIDs.contains(pane.id)
            else { return }
            store.send(.focusPane(.pane(pane.id)))
          }
        }
      }
      // Beside the content here: nothing runs in it any more, and the last lines stay readable.
      if let tab = pane.selectedTab {
        PaneEndingLine(tab: tab, store: store, runtime: runtime, services: services)
      }
    }
    .overlay { paneEdge.allowsHitTesting(false) }
  }

  /// Rounds the pane by painting its corners: clipping would draw the terminal offscreen on every frame.
  @ViewBuilder private var paneEdge: some View {
    if context == .embedded {
      let shape = RoundedRectangle(cornerRadius: KitMetrics.panelRadius)
      Rectangle().subtracting(shape).fill(theme.frame)
      shape.strokeBorder(isFocused ? theme.line2 : theme.line)
    }
  }
}

/// Renderer availability is observed below the strip, so a wake does not
/// rebuild the pane's toolbar, tab bar, or interaction overlays.
struct PaneRendererView: View {
  let contentID: ContentID
  let runtime: ContentRuntime
  /// Set when the terminal did not come back.
  var unavailable: UnavailableTabView?
  var isDimmed = false
  var unfocusedOverlay = UnfocusedSplitOverlay()
  /// `LayoutAXContainerView` already names this terminal to assistive technology.
  var isListedByContainer = false

  var body: some View {
    if let renderer = runtime.renderer(for: contentID) {
      ContentHostView(contentID: contentID, runtime: runtime, renderer: renderer)
        .accessibilityHidden(isListedByContainer)
        .overlay {
          if isDimmed, let fill = unfocusedOverlay.fill, unfocusedOverlay.opacity > 0 {
            fill.opacity(unfocusedOverlay.opacity).allowsHitTesting(false)
          }
        }
    } else if let unavailable {
      unavailable
    } else {
      TerminalLoadingView(contentID: contentID.rawValue)
    }
  }
}

/// Floats a content's own toolbar over its renderer, resolved from the runtime
/// like the renderer and chrome. Content-agnostic: it names no toolbar kind, so
/// a terminal find bar or a browser URL bar renders here without the layout
/// knowing which. Reads register on the content's observable toolbar, so the
/// bar appears and disappears without invalidating siblings.
private struct PaneContentToolbarView: View {
  let contentID: ContentID
  let runtime: ContentRuntime

  var body: some View {
    if let toolbar = runtime.content(for: contentID)?.toolbar?.view {
      toolbar
    }
  }
}

/// A first responder that follows the pointer under focus-follows-mouse. Gating
/// on a conforming responder lets the layout name no content kind and keeps hover
/// from stealing the keyboard from the sidebar or file explorer.
protocol HoverFocusEligibleResponder: AnyObject {}

/// Content-agnostic focus-follows-mouse sensor: a click-through overlay
/// (`hitTest` returns nil) that follows the pointer inside the pane, at the
/// layout level rather than the Ghostty mouse path.
private struct PaneHoverFocusSensor: NSViewRepresentable {
  /// Invoked while the pointer is inside, gated to the key window, no held mouse
  /// button, and an eligible responder holding focus.
  let onHoverFocus: () -> Void

  func makeNSView(context: Context) -> HoverFocusSensorView {
    HoverFocusSensorView(onHoverFocus: onHoverFocus)
  }

  func updateNSView(_ nsView: HoverFocusSensorView, context: Context) {
    nsView.onHoverFocus = onHoverFocus
  }
}

private final class HoverFocusSensorView: NSView {
  var onHoverFocus: () -> Void
  private var hoverTracking: NSTrackingArea?

  init(onHoverFocus: @escaping () -> Void) {
    self.onHoverFocus = onHoverFocus
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  // Never claim the pointer: clicks, drags, and selection reach the surface
  // beneath. The tracking area still delivers hover events.
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    guard hoverTracking == nil else { return }
    // `.inVisibleRect` self-sizes the area, so the rect is ignored.
    let tracking = NSTrackingArea(
      rect: .zero,
      options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
      owner: self
    )
    addTrackingArea(tracking)
    hoverTracking = tracking
  }

  override func mouseEntered(with event: NSEvent) { followFocusIfEligible() }
  // Follow on plain movement too, not just boundary crossing: a focus change
  // elsewhere (keyboard nav, a drag that ended here) leaves the pointer inside
  // with no fresh enter event.
  override func mouseMoved(with event: NSEvent) { followFocusIfEligible() }

  private func followFocusIfEligible() {
    // Live window/button/responder reads mirror the surface's own FFM guards:
    // skip background windows, skip mid-drag retargeting, and require a conforming
    // responder so hover never steals focus from the sidebar or file explorer.
    // The drag check is primary/secondary only: a latched auxiliary button would
    // otherwise disable hover-focus for the whole login session.
    guard let window, window.isKeyWindow,
      !NSEvent.isDraggingButtonPressed,
      window.firstResponder is any HoverFocusEligibleResponder
    else { return }
    onHoverFocus()
  }
}

/// What stays in the layout of a pane that has its own window.
private struct WindowedPaneLine: View {
  let pane: Pane
  let store: StoreOf<LayoutFeature>
  let renderContext: PaneRenderContext
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics

  /// Whether only such lines are left of `node`.
  static func replaces(_ node: SplitTree<PaneID>.Node, windowed: Set<PaneID>) -> Bool {
    !windowed.isEmpty && node.leaves().allSatisfy(windowed.contains)
  }

  var body: some View {
    let runtime = renderContext.runtime
    let status = pane.tabs.map { runtime.status(of: $0) }.min { $0.urgency < $1.urgency } ?? .idle
    HStack(spacing: metrics.scaled(7)) {
      KitStatusMark(status)
      Text(pane.selectedTab.map { TabTitle.resolved(for: $0, runtime: runtime) } ?? "Terminal")
        .lineLimit(1)
      Text("in its own window").foregroundStyle(theme.text2).lineLimit(1).layoutPriority(1)
      Spacer(minLength: 0)
      KitButton("Show", help: "Bring its window to the front") {
        renderContext.services?.showWindowedPane(pane.id)
      }
      .fixedSize()
      KitButton("Move Back", kind: .plain, help: "Move it back to this place") {
        store.send(.exitWindowMode(paneID: pane.id))
      }
      .fixedSize()
    }
    .kitFont(.body)
    .foregroundStyle(theme.text)
    .padding(.leading, metrics.space3)
    .padding(.trailing, metrics.scaled(5))
    .frame(height: metrics.tabStrip)
    .kitPanel()
  }
}

/// Mounts drop zones only while a tab drag is running: SwiftUI registers each
/// zone's AppKit view for `public.item`, so an idle zone would take a file drop
/// from the terminal beneath. A leaf of its own, so a drag starting or ending
/// re-evaluates this and not the pane.
struct PaneTabDragOverlay<Zones: View>: View {
  let dragModel: PaneTabDragModel
  @ViewBuilder let zones: () -> Zones

  var body: some View {
    if dragModel.sourceTabID != nil {
      zones()
    }
  }
}

/// Edge drop zones over a pane's content: dropping a dragged tab on an edge
/// splits the pane toward it, previewing the half the new pane will occupy.
private struct PaneSplitDropZones: View {
  let pane: Pane
  let store: StoreOf<LayoutFeature>
  let dragModel: PaneTabDragModel

  @State private var targetedDirection: SplitTree<PaneID>.NewDirection?

  /// The pane's shared divider, if any: the edge the full-span band sits
  /// against and the two perpendicular directions it offers.
  private struct SpanBand {
    let alignment: Alignment
    let isVertical: Bool
    let near: SplitTree<PaneID>.NewDirection
    let far: SplitTree<PaneID>.NewDirection
  }

  private var spanBand: SpanBand? {
    guard let info = store.layout.tree.parentSplitInfo(ofLeaf: pane.id) else { return nil }
    switch info.axis {
    case .horizontal:
      // Side-by-side: divider is vertical, full-span is top / down, and the
      // band is a vertical strip against the divider edge.
      return SpanBand(alignment: info.isLeadingChild ? .trailing : .leading, isVertical: true, near: .top, far: .down)
    case .vertical:
      // Stacked: divider is horizontal, full-span is left / right, band is a
      // horizontal strip against the divider edge.
      return SpanBand(alignment: info.isLeadingChild ? .bottom : .top, isVertical: false, near: .left, far: .right)
    }
  }

  var body: some View {
    HStack(spacing: 0) {
      PaneSplitDropZone(
        direction: .left, pane: pane, store: store, dragModel: dragModel, targeted: $targetedDirection)
      VStack(spacing: 0) {
        PaneSplitDropZone(
          direction: .top, pane: pane, store: store, dragModel: dragModel, targeted: $targetedDirection)
        PaneSplitDropZone(
          direction: .down, pane: pane, store: store, dragModel: dragModel, targeted: $targetedDirection)
      }
      PaneSplitDropZone(
        direction: .right, pane: pane, store: store, dragModel: dragModel, targeted: $targetedDirection)
    }
    // The divider band sits above the per-pane zones so it wins near the shared
    // edge; away from the divider the per-pane split still takes. The full-span
    // preview is painted by the parent split, which reaches across both panes.
    .overlay { spanZones }
    .overlay {
      if let targetedDirection {
        PaneSplitDropPreview(direction: targetedDirection).transition(.opacity)
      }
    }
    .animation(
      MotionPreference.reduceMotion ? nil : .easeInOut(duration: 0.15),
      value: targetedDirection
    )
  }

  @ViewBuilder private var spanZones: some View {
    if let band = spanBand {
      let near = PaneSpanDropZone(
        direction: band.near, pane: pane, store: store, dragModel: dragModel)
      let far = PaneSpanDropZone(
        direction: band.far, pane: pane, store: store, dragModel: dragModel)
      Group {
        if band.isVertical {
          VStack(spacing: 0) {
            near
            far
          }.frame(width: PaneSplitDropMetrics.dividerBand)
        } else {
          HStack(spacing: 0) {
            near
            far
          }.frame(height: PaneSplitDropMetrics.dividerBand)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: band.alignment)
    }
  }
}

private enum PaneSplitDropMetrics {
  /// Width / height of the divider-adjacent full-span band.
  static let dividerBand: CGFloat = 52
  /// Thickness of the full-span preview bar.
  static let spanBar: CGFloat = 10
}

/// One directional drop target; invisible, it only participates in tab drags.
private struct PaneSplitDropZone: View {
  let direction: SplitTree<PaneID>.NewDirection
  let pane: Pane
  let store: StoreOf<LayoutFeature>
  let dragModel: PaneTabDragModel
  @Binding var targeted: SplitTree<PaneID>.NewDirection?

  var body: some View {
    Color.clear
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .dropDestination(for: PaneTabDragPayload.self) { items, _ in
        PaneTabDrag.performSplitDrop(items, anchor: pane, direction: direction, store: store, dragModel: dragModel)
      } isTargeted: { isTargeted in
        // Only preview a drop the pane would actually take, so hovering a tab
        // over its own single-tab pane does not light up.
        if isTargeted, PaneTabDrag.canSplitDrop(sourceTabID: dragModel.sourceTabID, anchor: pane, store: store) {
          targeted = direction
        } else if targeted == direction {
          targeted = nil
        }
      }
  }
}

/// Semi-transparent accent highlight over the half the new pane will occupy.
private struct PaneSplitDropPreview: View {
  let direction: SplitTree<PaneID>.NewDirection

  var body: some View {
    // Two equal flexible children split the pane in half without measuring.
    switch direction {
    case .left:
      HStack(spacing: 0) {
        PaneSplitDropHighlight()
        Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    case .right:
      HStack(spacing: 0) {
        Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        PaneSplitDropHighlight()
      }
    case .top:
      VStack(spacing: 0) {
        PaneSplitDropHighlight()
        Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    case .down:
      VStack(spacing: 0) {
        Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        PaneSplitDropHighlight()
      }
    }
  }
}

/// The accent fill-and-border card previewing the half a drop will occupy.
private struct PaneSplitDropHighlight: View {
  var body: some View {
    RoundedRectangle(cornerRadius: 6)
      .fill(Color.accentColor.opacity(0.2))
      .overlay {
        RoundedRectangle(cornerRadius: 6)
          .strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1.5)
      }
      .padding(3)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .allowsHitTesting(false)
  }
}

/// One full-span drop target in the divider band; dropping here wraps the
/// shared parent split so the new pane spans both siblings. Targeting publishes
/// to the shared drag model so the parent split paints the spanning preview.
private struct PaneSpanDropZone: View {
  let direction: SplitTree<PaneID>.NewDirection
  let pane: Pane
  let store: StoreOf<LayoutFeature>
  let dragModel: PaneTabDragModel

  var body: some View {
    Color.clear
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .dropDestination(for: PaneTabDragPayload.self) { items, _ in
        PaneTabDrag.performSpanningSplitDrop(
          items, anchor: pane, direction: direction, store: store, dragModel: dragModel)
      } isTargeted: { isTargeted in
        let target = PaneTabDragModel.SpanTarget(anchorPaneID: pane.id, direction: direction)
        if isTargeted, PaneTabDrag.canSplitDrop(sourceTabID: dragModel.sourceTabID, anchor: pane, store: store) {
          dragModel.spanTarget = target
        } else if dragModel.spanTarget == target {
          dragModel.spanTarget = nil
        }
      }
  }
}

/// Previews a full-span drop as an accent bar along the edge where the new
/// spanning pane will appear.
private struct PaneSpanDropPreview: View {
  let direction: SplitTree<PaneID>.NewDirection

  private var bar: some View {
    RoundedRectangle(cornerRadius: 4)
      .fill(Color.accentColor.opacity(0.35))
      .overlay {
        RoundedRectangle(cornerRadius: 4)
          .strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1.5)
      }
      .allowsHitTesting(false)
  }

  var body: some View {
    switch direction {
    case .top:
      VStack(spacing: 0) {
        bar.frame(height: PaneSplitDropMetrics.spanBar)
        Color.clear
      }
    case .down:
      VStack(spacing: 0) {
        Color.clear
        bar.frame(height: PaneSplitDropMetrics.spanBar)
      }
    case .left:
      HStack(spacing: 0) {
        bar.frame(width: PaneSplitDropMetrics.spanBar)
        Color.clear
      }
    case .right:
      HStack(spacing: 0) {
        Color.clear
        bar.frame(width: PaneSplitDropMetrics.spanBar)
      }
    }
  }
}

/// Hosts a content's renderer view, resolved from the runtime and swapped when
/// the content hibernates or wakes.
private struct ContentHostView: NSViewRepresentable {
  let contentID: ContentID
  let runtime: ContentRuntime
  let renderer: NSView

  /// This host's claim on the content it last mounted. Structural rebuilds
  /// and window-mode flips briefly overlap two hosts for one content; the
  /// claim keeps a stale host's late update from stealing the renderer.
  final class Coordinator {
    var claimedContentID: ContentID?
    var claim: UInt64 = 0
  }

  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  /// A fresh container per host, deliberately: a container cached per content
  /// would have to be handed to two hosts at once during a structural rebuild,
  /// and SwiftUI owns whatever `makeNSView` returns — the dying host's teardown
  /// would then be free to pull the live container out of the surviving one.
  /// So the surface keeps its wrapper, its scroll state, and its non-zero frame
  /// across a rebuild, but not its window membership; only hosting the pane
  /// tree in a view that outlives the rebuild would keep that.
  func makeNSView(context: Context) -> NSView {
    let container = NSView()
    claim(context.coordinator)
    (renderer as? GhosttySurfaceView)?.coverTheme = context.environment.kitTheme
    mount(into: container)
    return container
  }

  func updateNSView(_ container: NSView, context: Context) {
    // Retargeting to another content (tab switch) re-claims; the same content
    // only mounts while this host still holds the newest claim.
    if context.coordinator.claimedContentID != contentID {
      claim(context.coordinator)
    }
    guard runtime.isCurrentRenderHost(context.coordinator.claim, for: contentID) else { return }
    (renderer as? GhosttySurfaceView)?.coverTheme = context.environment.kitTheme
    mount(into: container)
  }

  // It always fills its space; without this SwiftUI measures the terminal with Auto Layout.
  func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
    proposal.replacingUnspecifiedDimensions()
  }

  private func claim(_ coordinator: Coordinator) {
    coordinator.claimedContentID = contentID
    coordinator.claim = runtime.claimRenderHost(for: contentID)
  }

  private func mount(into container: NSView) {
    guard runtime.renderer(for: contentID) === renderer else {
      container.subviews.forEach { $0.removeFromSuperview() }
      return
    }
    // Terminals mount through their scroll wrapper: it owns the surface's
    // frame, the overlay scroller, and zeroes the window safe-area insets. The
    // surface owns that wrapper, so a structural rebuild re-parents the wrapper
    // instead of building a new one around the surface.
    let hosted = (renderer as? GhosttySurfaceView)?.hostedView() ?? renderer
    // Already showing the right view: nothing to do.
    guard container.subviews.first !== hosted else { return }
    container.subviews.forEach { $0.removeFromSuperview() }
    hosted.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(hosted)
    NSLayoutConstraint.activate([
      hosted.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      hosted.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      hosted.topAnchor.constraint(equalTo: container.topAnchor),
      hosted.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
  }
}
