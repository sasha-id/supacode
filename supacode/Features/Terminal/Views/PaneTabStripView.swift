import AppKit
import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI
import UniformTypeIdentifiers

nonisolated extension UTType {
  /// Private pasteboard type for tab drags, so dropping a tab on a terminal
  /// or another app transfers nothing readable.
  static let supacodeTabID = UTType(exportedAs: "sh.supacode.tabId")
}

/// The tab-drag pasteboard payload; a drop from another worktree's window
/// simply fails the local lookup and is ignored.
nonisolated struct PaneTabDragPayload: Codable, Sendable, Transferable {
  let tabID: UUID

  static var transferRepresentation: some TransferRepresentation {
    CodableRepresentation(contentType: .supacodeTabID)
  }
}

/// Per-worktree drag state shared across sibling panes and pane windows: the source tab
/// (captured at drag start, since `.dropDestination`'s `isTargeted` has no
/// payload access) and the full-span target the parent split paints across both
/// its sides.
@MainActor @Observable final class PaneTabDragModel {
  var sourceTabID: TabID?
  var spanTarget: SpanTarget?

  struct SpanTarget: Equatable {
    let anchorPaneID: PaneID
    let direction: SplitTree<PaneID>.NewDirection
  }

  /// Records the source at drag start, clearing any target a prior drag left.
  func startDrag(from tabID: TabID) {
    sourceTabID = tabID
    spanTarget = nil
  }

  /// Clears every in-flight signal when the drag ends, on drop or cancel.
  func reset() {
    sourceTabID = nil
    spanTarget = nil
  }
}

/// Identity equality, so the views carrying this reference stay diffable.
extension PaneTabDragModel: Equatable {
  nonisolated static func == (lhs: PaneTabDragModel, rhs: PaneTabDragModel) -> Bool {
    lhs === rhs
  }
}

/// Which tabs the strip cannot show, written by the tabs and read by the button
/// at the end alone, so scrolling never re-evaluates the strip.
@MainActor @Observable final class PaneTabScrollModel {
  private(set) var outOfView: Set<TabID> = []
  /// False when all tabs fit: then selecting a tab has nothing to scroll.
  @ObservationIgnored var isScrollable = false
  /// How wide all tabs are together.
  var contentWidth: CGFloat = 0
  /// The person scrolled, so the strip stays there until the next selection.
  @ObservationIgnored var isScrolledByHand = false
  /// Counts the wishes to see the selected tab again after scrolling away from it.
  var revealRequests = 0

  func setOutOfView(_ isOutOfView: Bool, _ tabID: TabID) {
    guard outOfView.contains(tabID) != isOutOfView else { return }
    if isOutOfView { outOfView.insert(tabID) } else { outOfView.remove(tabID) }
  }
}

extension PaneTabScrollModel: Equatable {
  nonisolated static func == (lhs: PaneTabScrollModel, rhs: PaneTabScrollModel) -> Bool {
    lhs === rhs
  }
}

/// One pane's tab strip: the tabs, "New Tab" right behind them, and at the end
/// what is out of view and the split button.
struct PaneTabStrip: View {
  let pane: Pane
  let isFocusedPane: Bool
  let isZoomed: Bool
  var isWindowed = false
  let isLifecycleBusy: Bool
  let store: StoreOf<LayoutFeature>
  let runtime: ContentRuntime
  let services: PaneRenderServices?
  /// Shared drag source; mounts the split zones and drives their graying.
  var dragModel: PaneTabDragModel?

  @Environment(\.kitMetrics) private var metrics
  @State private var scroll = PaneTabScrollModel()
  @State private var stripWidth: CGFloat?
  @State private var zoomButtonWidth: CGFloat = 0
  @State private var overflowButtonWidth: CGFloat = 0
  @State private var isAppendDropTargeted = false

  private var spacing: CGFloat { metrics.scaled(2) }
  /// Room for the mark and the number: however narrow the pane, one tab shows.
  private var minimumTab: CGFloat { metrics.scaled(48) }

  var body: some View {
    // Counts lose their words where the tabs need the room more.
    let isCompact = stripWidth.map { $0 < metrics.scaled(600) } ?? false
    PaneTabStripLayout(spacing: spacing, minimumTab: minimumTab) {
      tabsScroller
      PaneNewTabButton(contentID: pane.selectedTab?.content.id, store: store)
      HStack(spacing: spacing) {
        PaneTabOverflowButton(
          pane: pane, scroll: scroll, room: tabRoom, isCompact: isCompact, store: store, runtime: runtime,
          width: $overflowButtonWidth)
        if isZoomed {
          PaneExitZoomButton(paneID: pane.id, isCompact: isCompact, store: store, runtime: runtime)
            .onGeometryChange(for: CGFloat.self) {
              $0.size.width
            } action: {
              zoomButtonWidth = $0
            }
        }
        if !isWindowed {
          // Keeps its place in the other panes, so moving between panes moves no tab.
          PaneSplitButton(contentID: pane.selectedTab?.content.id, store: store, runtime: runtime)
            .opacity(isFocusedPane ? 1 : 0)
            .allowsHitTesting(isFocusedPane)
            .accessibilityHidden(!isFocusedPane)
        }
      }
    }
    .padding(.horizontal, metrics.scaled(5))
    .frame(height: metrics.tabStrip)
    .clipped()
    .contentShape(.rect)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: {
      stripWidth = $0
    }
    .dropDestination(for: PaneTabDragPayload.self) { items, _ in
      // A drop on the strip body (past the tabs) appends to this pane.
      PaneTabDrag.performDrop(items, into: pane, at: pane.tabs.count, store: store, dragModel: dragModel)
    } isTargeted: {
      isAppendDropTargeted = $0
    }
  }

  /// The room the tabs have without the overflow button, so the button cannot decide about itself.
  private var tabRoom: CGFloat {
    guard let stripWidth else { return .infinity }
    let splitButton = spacing + (isWindowed ? 0 : metrics.toolWidth)
    let zoomButton = isZoomed ? zoomButtonWidth + spacing : 0
    let room = stripWidth - 2 * metrics.scaled(5) - metrics.toolWidth - spacing - splitButton - zoomButton
    return max(minimumTab, room)
  }

  private var tabsScroller: some View {
    ScrollViewReader { scrollReader in
      ScrollView(.horizontal) {
        PaneTabRowLayout(
          room: tabRoom, visible: max(minimumTab, tabRoom - overflowButtonWidth - spacing), spacing: spacing,
          limits: metrics.scaled(176)...metrics.scaled(220)
        ) {
          ForEach(Array(pane.tabs.enumerated()), id: \.element.id) { index, tab in
            let isSelected = pane.selectedTabID == tab.id
            PaneTabView(
              tab: tab,
              paneID: pane.id,
              index: index,
              isOnly: pane.tabs.count == 1,
              isLast: index == pane.tabs.count - 1,
              isSelected: isSelected,
              isFilled: isSelected && isFocusedPane,
              isLifecycleBusy: isSelected && isFocusedPane && isLifecycleBusy,
              isWindowed: isWindowed,
              store: store,
              runtime: runtime,
              services: services,
              scroll: scroll,
              dragModel: dragModel
            )
            .id(tab.id)
          }
        }
        .frame(height: metrics.tabStrip)
        .overlay(alignment: .trailing) {
          if isAppendDropTargeted { PaneTabDropIndicator() }
        }
      }
      .scrollIndicators(.never)
      .onScrollGeometryChange(for: Bool.self) { geometry in
        geometry.contentSize.width > geometry.containerSize.width + 1
      } action: { _, isScrollable in
        scroll.isScrollable = isScrollable
      }
      .onScrollGeometryChange(for: CGFloat.self) {
        $0.contentSize.width
      } action: { _, width in
        scroll.contentWidth = width
        keepSelectedInView(in: scrollReader)
      }
      .onScrollGeometryChange(for: CGFloat.self) {
        $0.containerSize.width
      } action: { _, _ in
        keepSelectedInView(in: scrollReader)
      }
      .onScrollPhaseChange { _, phase in
        if phase == .interacting { scroll.isScrolledByHand = true }
      }
      .onAppear { reveal(pane.selectedTabID, in: scrollReader) }
      .onChange(of: scroll.revealRequests) { reveal(pane.selectedTabID, in: scrollReader) }
      .onChange(of: pane.selectedTabID) { _, tabID in
        guard scroll.isScrollable else { return }
        reveal(tabID, in: scrollReader)
      }
      .onChange(of: pane.tabs.count) { _, _ in
        // An opened or closed tab has its place only after this layout pass.
        Task { @MainActor in
          guard scroll.isScrollable else { return }
          reveal(pane.selectedTabID, in: scrollReader)
        }
      }
    }
  }

  /// A longer title or a wider button at the end can push the selected tab out.
  private func keepSelectedInView(in scrollReader: ScrollViewProxy) {
    guard scroll.isScrollable, !scroll.isScrolledByHand else { return }
    reveal(pane.selectedTabID, in: scrollReader)
  }

  /// Without an anchor a tab that already shows stays where it is.
  private func reveal(_ tabID: TabID?, in scrollReader: ScrollViewProxy) {
    guard let tabID else { return }
    scroll.isScrolledByHand = false
    scrollReader.scrollTo(tabID)
  }
}

/// Tabs, the button behind them, and the end pinned to the right. The tabs get
/// what the other two leave.
private struct PaneTabStripLayout: Layout {
  let spacing: CGFloat
  let minimumTab: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    proposal.replacingUnspecifiedDimensions()
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard subviews.count == 3 else { return }
    let button = subviews[1].sizeThatFits(.unspecified)
    let end = subviews[2].sizeThatFits(.unspecified)
    let room = max(minimumTab, bounds.width - button.width - end.width - 2 * spacing)
    let tabs = min(room, subviews[0].sizeThatFits(.unspecified).width)
    subviews[0].place(
      at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading,
      proposal: ProposedViewSize(width: tabs, height: bounds.height))
    subviews[1].place(
      at: CGPoint(x: bounds.minX + tabs + spacing, y: bounds.midY), anchor: .leading, proposal: .unspecified)
    // Without room for everything the end runs out of the pane, its first button last.
    let endStart = max(bounds.maxX - end.width, bounds.minX + tabs + button.width + 2 * spacing)
    subviews[2].place(at: CGPoint(x: endStart, y: bounds.midY), anchor: .leading, proposal: .unspecified)
  }
}

/// The tabs themselves, each as wide as its title where there is room.
private struct PaneTabRowLayout: Layout {
  let room: CGFloat
  let visible: CGFloat
  let spacing: CGFloat
  let limits: ClosedRange<CGFloat>

  struct WidthKey: LayoutValueKey {
    static let defaultValue = TabWidths.Key()
  }

  /// Width a tab uses only under the pointer; its title gives way for it.
  struct TransientWidth: LayoutValueKey {
    static let defaultValue: CGFloat = 0
  }

  func makeCache(subviews: Subviews) -> TabWidths { TabWidths() }

  /// The default would forget every width.
  func updateCache(_ cache: inout TabWidths, subviews: Subviews) {}

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout TabWidths) -> CGSize {
    CGSize(width: row(subviews, &cache).width, height: proposal.replacingUnspecifiedDimensions().height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout TabWidths) {
    var left = bounds.minX
    let row = row(subviews, &cache)
    for (subview, width) in zip(subviews, row.widths) {
      subview.place(
        at: CGPoint(x: left, y: bounds.midY), anchor: .leading,
        proposal: ProposedViewSize(width: width, height: bounds.height))
      left += width + row.spacing
    }
  }

  private func row(_ subviews: Subviews, _ cache: inout TabWidths) -> TabWidths.Row {
    let keys = subviews.map { $0[WidthKey.self] }
    return cache.row(for: keys, room: room, visible: visible, spacing: spacing, limits: limits) {
      (subviews[$0].sizeThatFits(.unspecified).width - subviews[$0][TransientWidth.self]).rounded(.up)
    }
  }
}

/// Resolves tab-strip drag payloads into `moveTab` sends.
enum PaneTabDrag {
  @MainActor
  static func performDrop(
    _ items: [PaneTabDragPayload],
    into pane: Pane,
    at index: Int,
    store: StoreOf<LayoutFeature>,
    dragModel: PaneTabDragModel? = nil
  ) -> Bool {
    dragModel?.reset()
    guard let raw = items.first else { return false }
    let tabID = TabID(rawValue: raw.tabID)
    guard let sourcePane = store.layout.pane(containingTab: tabID) else { return false }
    var target = index
    if sourcePane.id == pane.id,
      let sourceIndex = sourcePane.tabs.index(id: tabID), sourceIndex < index
    {
      // The reducer removes the source before inserting; compensate so a
      // rightward drag still inserts before the tab it was dropped on.
      target -= 1
    }
    store.send(.moveTab(id: tabID, toPane: pane.id, index: target))
    return true
  }

  /// A drop on a pane's edge zone: the tab moves into a new pane split off
  /// the anchor.
  @MainActor
  static func performSplitDrop(
    _ items: [PaneTabDragPayload],
    anchor pane: Pane,
    direction: SplitTree<PaneID>.NewDirection,
    store: StoreOf<LayoutFeature>,
    dragModel: PaneTabDragModel? = nil
  ) -> Bool {
    dragModel?.reset()
    guard let raw = items.first else { return false }
    let tabID = TabID(rawValue: raw.tabID)
    guard let sourcePane = store.layout.pane(containingTab: tabID) else { return false }
    // A pane's only tab dropped on its own edge is a no-op reshuffle.
    guard sourcePane.id != pane.id || sourcePane.tabs.count > 1 else { return false }
    store.send(.moveTabToSplit(id: tabID, anchor: pane.id, direction: direction))
    return true
  }

  /// A drop near a shared divider: the tab moves into a new pane spanning both
  /// sides of it (the anchor's parent split).
  @MainActor
  static func performSpanningSplitDrop(
    _ items: [PaneTabDragPayload],
    anchor pane: Pane,
    direction: SplitTree<PaneID>.NewDirection,
    store: StoreOf<LayoutFeature>,
    dragModel: PaneTabDragModel? = nil
  ) -> Bool {
    dragModel?.reset()
    guard let raw = items.first else { return false }
    let tabID = TabID(rawValue: raw.tabID)
    guard let sourcePane = store.layout.pane(containingTab: tabID) else { return false }
    guard sourcePane.id != pane.id || sourcePane.tabs.count > 1 else { return false }
    store.send(.moveTabToSpanningSplit(id: tabID, anchor: pane.id, direction: direction))
    return true
  }

  /// Whether a split drop of the dragged tab onto `pane`'s edge would take.
  /// A pane's only tab dropped on its own edge is refused; an unknown source
  /// can't be proven invalid, so it stays highlightable.
  @MainActor
  static func canSplitDrop(
    sourceTabID: TabID?,
    anchor pane: Pane,
    store: StoreOf<LayoutFeature>
  ) -> Bool {
    guard let sourceTabID, let sourcePane = store.layout.pane(containingTab: sourceTabID) else {
      return true
    }
    return sourcePane.id != pane.id || sourcePane.tabs.count > 1
  }
}

/// Marks the insertion point of an in-flight tab drag.
private struct PaneTabDropIndicator: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics

  var body: some View {
    Capsule()
      .fill(theme.text2)
      .frame(width: 2, height: metrics.scaled(20))
      .allowsHitTesting(false)
  }
}

/// The floating preview shown under the cursor while a tab is dragged.
private struct PaneTabDragPreview: View {
  let title: String

  var body: some View {
    Text(title)
      .kitFont(.body)
      .lineLimit(1)
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
      .background(.regularMaterial, in: RoundedRectangle(cornerRadius: KitMetrics.popoverRadius))
  }
}

/// A single tab: mark, number and title of the kit, plus selecting, closing,
/// renaming and dragging. Takes values and not the pane, so selecting a tab
/// re-evaluates the two tabs that changed.
private struct PaneTabView: View {
  let tab: TabItem
  let paneID: PaneID
  let index: Int
  let isOnly: Bool
  let isLast: Bool
  let isSelected: Bool
  let isFilled: Bool
  let isLifecycleBusy: Bool
  let isWindowed: Bool
  let store: StoreOf<LayoutFeature>
  let runtime: ContentRuntime
  let services: PaneRenderServices?
  let scroll: PaneTabScrollModel
  var dragModel: PaneTabDragModel?

  @Shared(.settingsFile) private var settingsFile
  @State private var isHovering = false
  @State private var editingTitle = ""
  @State private var initialEditingTitle = ""
  @State private var cancelOnExit = false
  @State private var isDropTargeted = false
  @State private var isOutOfView = false
  @FocusState private var isFieldFocused: Bool
  @Environment(CommandKeyObserver.self) private var commandKeyObserver
  @Environment(\.kitMetrics) private var metrics
  @Environment(\.kitTheme) private var theme

  private var isEditing: Bool {
    store.editingTabID == tab.id
  }

  var body: some View {
    // Content-owned observable chrome: reads register per-tab observation, so
    // an agent storm or progress tick re-renders only this tab.
    let chrome = runtime.content(for: tab.content.id)?.chrome
    let status = status(chrome)
    let title = TabTitle.resolved(for: tab, chrome: chrome)
    let closeWidth = metrics.smallIcon + metrics.scaled(6)
    let note = isSelected ? chrome?.ending?.tabNote : nil
    Button {
      store.send(.selectTab(id: tab.id))
    } label: {
      KitTab(
        title, number: index + 1, status: status, isSelected: isSelected, isPaneFocused: isFilled,
        help: tooltip(title: title, status: status, chrome: chrome)
      ) {
        if let note { Text(note).kitFont(.body).foregroundStyle(theme.text2).fixedSize() }
        // Room for the close button, which lies above this button.
        if isHovering { Color.clear.frame(width: metrics.smallIcon, height: 1) }
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(title)
    .accessibilityValue(accessibilityValue(status: status, chrome: chrome))
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityAction(named: "Close Tab", requestClose)
    .draggable(PaneTabDragPayload(tabID: tab.id.rawValue)) {
      // The preview appears when the drag starts: capture the source so the
      // split zones mount and gray out drops this tab can't take.
      PaneTabDragPreview(title: title)
        .onAppear { dragModel?.startDrag(from: tab.id) }
        .onDisappear { endDragIfSource() }
    }
    // Catches a cancel the preview misses; a stale source would leave the
    // zones over the terminal.
    .onDragSessionUpdated { session in
      switch session.phase {
      case .ended, .dataTransferCompleted: endDragIfSource()
      default: break
      }
    }
    .overlay(alignment: .trailing) {
      if isHovering {
        PaneTabCloseButton(key: display(AppShortcuts.closeTab), action: requestClose)
          .padding(.trailing, metrics.space2)
      }
    }
    .opacity(isEditing ? 0 : 1)
    .allowsHitTesting(!isEditing)
    // A short title leaves too little room to type a longer one.
    .frame(minWidth: isEditing ? metrics.scaled(160) : nil)
    .overlay {
      if isEditing { renameField }
    }
    .contentShape(.rect)
    .onHover { isHovering = $0 }
    .onGeometryChange(for: Bool.self) { proxy in
      TabOverflow.isOutOfView(proxy.size, visible: proxy.bounds(of: .scrollView(axis: .horizontal)))
    } action: {
      isOutOfView = $0
      scroll.setOutOfView($0, tab.id)
    }
    .simultaneousGesture(
      TapGesture(count: 2).onEnded {
        beginRename()
      }
    )
    .onChange(of: isEditing) { _, editing in
      if editing {
        editingTitle = title
        initialEditingTitle = title
        cancelOnExit = false
      } else if cancelOnExit {
        cancelOnExit = false
      } else if editingTitle != initialEditingTitle {
        // An empty commit clears the override on every commit path.
        store.send(.renameTab(id: tab.id, title: editingTitle))
      }
    }
    // The double-click's Button action focuses the terminal after its gesture
    // fires. Defer one turn so the replacement field wins; tying the task to
    // edit state cancels a stale focus request when editing ends first.
    .task(id: isEditing) {
      guard isEditing else { return }
      await Task.yield()
      guard !Task.isCancelled else { return }
      isFieldFocused = true
    }
    .onDisappear {
      // A tab torn down mid-drag never sees its session end.
      endDragIfSource()
      guard isEditing else { return }
      defer { store.send(.endTabRename) }
      guard !cancelOnExit, editingTitle != initialEditingTitle else { return }
      store.send(.renameTab(id: tab.id, title: editingTitle))
    }
    .overlay {
      MiddleClickView(action: requestClose)
    }
    .overlay(alignment: .leading) {
      // Dropping on a tab inserts before it.
      if isDropTargeted {
        PaneTabDropIndicator()
      }
    }
    .dropDestination(for: PaneTabDragPayload.self) { items, _ in
      guard let pane = store.layout.panes[id: paneID], let index = pane.tabs.index(id: tab.id) else { return false }
      return PaneTabDrag.performDrop(items, into: pane, at: index, store: store, dragModel: dragModel)
    } isTargeted: {
      isDropTargeted = $0
    }
    .contextMenu { contextMenuItems }
    // Only whole tabs show and take clicks.
    .opacity(isOutOfView ? 0 : 1)
    .allowsHitTesting(!isOutOfView)
    // Last: the modifiers above would hide them from the row.
    .layoutValue(
      key: PaneTabRowLayout.WidthKey.self,
      value: TabWidths.Key(
        title: title, digits: index < 9 ? 1 : index < 99 ? 2 : 3, isEditing: isEditing, scale: metrics.scale,
        note: note)
    )
    .layoutValue(key: PaneTabRowLayout.TransientWidth.self, value: isHovering && !isEditing ? closeWidth : 0)
  }

  /// Work on the worktree itself shows on the tab you are in.
  private func status(_ chrome: (any TabChrome)?) -> ActivityStatus {
    let own = chrome?.status ?? .idle
    return isLifecycleBusy && ActivityStatus.working.urgency < own.urgency ? .working : own
  }

  /// Full title, agent and state, and the key. The last parts are read only
  /// under the pointer, so they stay current without waking the tab.
  private func tooltip(title: String, status: ActivityStatus, chrome: (any TabChrome)?) -> String {
    guard isHovering else { return "\(title)\n\(status.title)" }
    let agent = chrome?.agentName(showing: status)
    let activity = chrome?.activity
    let since = activity?.status == status ? activity?.since : nil
    var lines = [title]
    lines.append(
      [agent, agent == nil ? status.title : status.title.lowercased(), since.map(Self.age)]
        .compactMap(\.self).joined(separator: ", "))
    if tab.isLocked { lines.append(Self.lockedText) }
    // Only the focused pane's tabs answer the number keys.
    if store.layout.focusedPaneID == paneID, let key = commandKeyObserver.tabSelectionHint(atSlot: index) {
      lines.append("Go to tab \(key)")
    }
    return lines.joined(separator: "\n")
  }

  private static let lockedText = "Script tab, cannot be renamed"

  private static func age(since start: Date) -> String {
    let age = Duration.seconds(max(0, Date.now.timeIntervalSince(start)))
    guard age >= .seconds(60) else { return "now" }
    return age.formatted(
      .units(
        allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 1,
        fractionalPart: .hide(rounded: .down)))
  }

  private func accessibilityValue(status: ActivityStatus, chrome: (any TabChrome)?) -> String {
    var parts = ["Tab \(index + 1)", status.title]
    if let progress = chrome?.presentedProgress, case .determinate = progress.style {
      parts.append(progress.accessibilityValue)
    }
    if let note = chrome?.ending?.tabNote { parts.append(note) }
    if tab.isLocked { parts.append(Self.lockedText) }
    return parts.joined(separator: ", ")
  }

  /// Only the tab that started the drag ends it, so a late teardown cannot
  /// cancel a newer one.
  private func endDragIfSource() {
    guard dragModel?.sourceTabID == tab.id else { return }
    dragModel?.reset()
  }

  private var renameField: some View {
    KitTextField("Tab name", text: $editingTitle, size: .row)
      .focused($isFieldFocused)
      .accessibilityLabel("Rename tab")
      .onSubmit { store.send(.endTabRename) }
      .onExitCommand {
        cancelOnExit = true
        store.send(.endTabRename)
      }
      .onChange(of: isFieldFocused) { _, focused in
        guard !focused, isEditing else { return }
        store.send(.endTabRename)
      }
  }

  @ViewBuilder
  private var contextMenuItems: some View {
    Button("Rename Tab…", action: beginRename)
      .appKeyboardShortcut(effective(AppShortcuts.renameTab))
      .disabled(tab.isLocked)
    Button("Mark as Read") { services?.markTabRead(tab.content.id.rawValue) }
    Divider()
    Button("Split Right") { split(.right) }
      .appKeyboardShortcut(effective(AppShortcuts.splitRight))
      .disabled(isWindowed)
    Button("Split Down") { split(.down) }
      .appKeyboardShortcut(effective(AppShortcuts.splitDown))
      .disabled(isWindowed)
    Button(isWindowed ? "Return to Main Window" : "Move to New Window") {
      store.send(isWindowed ? .exitWindowMode(paneID: paneID) : .enterWindowMode(paneID: paneID))
    }
    .appKeyboardShortcut(effective(AppShortcuts.toggleWindowMode))
    Divider()
    Button("Close Tab", action: requestClose)
      .appKeyboardShortcut(effective(AppShortcuts.closeTab))
    Button("Close Other Tabs") {
      store.send(.contentRequestedClose(content: tab.content.id, scope: .otherTabs))
    }
    .disabled(isOnly)
    Button("Close Tabs to the Right") {
      store.send(.contentRequestedClose(content: tab.content.id, scope: .tabsToTheRight))
    }
    .disabled(isLast)
  }

  private func effective(_ shortcut: AppShortcut) -> AppShortcut? {
    shortcut.effective(from: settingsFile.global.shortcutOverrides)
  }

  private func display(_ shortcut: AppShortcut) -> String? {
    effective(shortcut)?.display
  }

  private func split(_ direction: SplitTree<PaneID>.NewDirection) {
    store.send(.contentRequestedSplit(content: tab.content.id, direction: direction))
  }

  private func requestClose() {
    // Through the confirm gate: the three-way close-tab mode decides whether
    // this needs an alert.
    store.send(.contentRequestedClose(content: tab.content.id, scope: .tab))
  }

  private func beginRename() {
    guard !tab.isLocked else { return }
    store.send(.beginTabRename(id: tab.id))
  }
}

/// Shown under the pointer, over the end of the title.
private struct PaneTabCloseButton: View {
  @Environment(\.kitTheme) private var theme
  let key: String?
  let action: () -> Void
  @State private var isHovering = false

  var body: some View {
    Button(action: action) {
      KitIcon(.close, size: 11)
        .foregroundStyle(isHovering ? theme.text : theme.text2)
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .onHover { isHovering = $0 }
    .help("Close Tab" + (key.map { " (\($0))" } ?? ""))
    .accessibilityLabel("Close Tab")
  }
}

private struct PaneNewTabButton: View {
  let contentID: ContentID?
  let store: StoreOf<LayoutFeature>

  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    KitToolButton(
      .plus, label: "New Tab",
      key: AppShortcuts.newTerminalTab.effective(from: settingsFile.global.shortcutOverrides)?.display
    ) {
      guard let contentID else { return }
      store.send(.contentRequestedNewTab(content: contentID))
    }
    .disabled(contentID == nil)
  }
}

private struct PaneSplitButton: View {
  let contentID: ContentID?
  let store: StoreOf<LayoutFeature>
  let runtime: ContentRuntime

  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    KitToolButton(
      .splitRight, label: "Split Right",
      key: AppShortcuts.splitRight.effective(from: settingsFile.global.shortcutOverrides)?.display
    ) {
      guard let contentID else { return }
      store.send(.contentRequestedSplit(content: contentID, direction: .right))
    }
    .disabled(contentID.map { runtime.renderer(for: $0) == nil } ?? true)
  }
}

/// "6 more, 1 needs you": how many are not on screen, and what is urgent there.
/// Compact, the marks stand without their words.
private struct PaneHiddenCount: View {
  let overflow: TabOverflow
  let word: String
  let isCompact: Bool

  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics

  var body: some View {
    let isUrgent = overflow.waiting + overflow.failed > 0
    Text("\(overflow.hidden) \(word)\(isUrgent ? "," : "")")
    if overflow.waiting > 0 { urgent(.waiting, overflow.waitingText) }
    if overflow.failed > 0 {
      urgent(.failed, overflow.failedText)
        .padding(.leading, overflow.waiting > 0 && !isCompact ? metrics.scaled(6) : 0)
    }
  }

  private func urgent(_ status: ActivityStatus, _ text: String) -> some View {
    HStack(spacing: metrics.scaled(6)) {
      KitStatusMark(status)
      if !isCompact { Text(text).foregroundStyle(theme.text) }
    }
  }
}

/// Appears when the tabs do not fit and opens the list of all tabs. Its own
/// view: it reads the marks of hidden tabs, and no title until it is open.
private struct PaneTabOverflowButton: View {
  let pane: Pane
  let scroll: PaneTabScrollModel
  let room: CGFloat
  let isCompact: Bool
  let store: StoreOf<LayoutFeature>
  let runtime: ContentRuntime
  @Binding var width: CGFloat

  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @State private var isPresented = false

  /// A popover centers on its anchor: as wide as the list and ending with the button, it keeps the list in the window.
  private var listAnchor: CGRect {
    let listWidth = metrics.scaled(PaneTabList.width)
    return CGRect(x: width - listWidth, y: 0, width: listWidth, height: metrics.control)
  }

  var body: some View {
    if pane.tabs.count > 1, scroll.contentWidth > room {
      let outOfView = scroll.outOfView
      let overflow = TabOverflow(pane.tabs.filter { outOfView.contains($0.id) }.map(runtime.status(of:)))
      // Until the tabs are measured.
      let isAll = overflow.hidden == 0
      Button {
        isPresented.toggle()
      } label: {
        HStack(spacing: metrics.scaled(6)) {
          if isAll {
            Text("All tabs")
          } else {
            PaneHiddenCount(overflow: overflow, word: "more", isCompact: isCompact)
          }
          KitIcon(.down, size: 11)
        }
        .fixedSize()
      }
      .buttonStyle(KitChipButtonStyle(isOn: isPresented))
      .onGeometryChange(for: CGFloat.self) {
        $0.size.width
      } action: {
        width = $0
      }
      .help("Show all tabs")
      .accessibilityLabel(isAll ? "All tabs" : overflow.text("more"))
      .popover(isPresented: $isPresented, attachmentAnchor: .rect(.rect(listAnchor)), arrowEdge: .bottom) {
        PaneTabList(pane: pane, outOfView: outOfView, store: store, runtime: runtime) { tabID in
          isPresented = false
          store.send(.selectTab(id: tabID))
          // Selecting it again changes nothing, so nothing would scroll.
          if tabID == pane.selectedTabID { scroll.revealRequests += 1 }
        }
        .presentationBackground(theme.raised)
      }
    }
  }
}

/// All tabs of a pane, the ones out of view first.
private struct PaneTabList: View {
  static let width: CGFloat = 380

  let pane: Pane
  let outOfView: Set<TabID>
  let store: StoreOf<LayoutFeature>
  let runtime: ContentRuntime
  let select: (TabID) -> Void

  @Environment(\.kitMetrics) private var metrics
  @Environment(CommandKeyObserver.self) private var commandKeyObserver
  @State private var highlighted: TabID?
  @FocusState private var isFocused: Bool

  private struct Entry: Identifiable {
    let tab: TabItem
    let number: Int
    var id: TabID { tab.id }
  }

  var body: some View {
    let entries = pane.tabs.enumerated().map { Entry(tab: $1, number: $0 + 1) }
    let hidden = entries.filter { outOfView.contains($0.id) }
    let shown = entries.filter { !outOfView.contains($0.id) }
    ScrollViewReader { scrollReader in
      ViewThatFits(in: .vertical) {
        list(hidden: hidden, shown: shown)
        ScrollView { list(hidden: hidden, shown: shown) }
      }
      .onChange(of: highlighted) { _, tabID in
        guard let tabID else { return }
        scrollReader.scrollTo(tabID)
      }
    }
    .padding(metrics.space1)
    .frame(width: metrics.scaled(Self.width))
    .frame(maxHeight: metrics.scaled(560))
    .focusable()
    .focusEffectDisabled()
    .focused($isFocused)
    .onAppear { isFocused = true }
    .onMoveCommand { direction in
      let ids = (hidden + shown).map(\.id)
      let current = highlighted.flatMap { ids.firstIndex(of: $0) }
      switch direction {
      case .down: highlighted = ids[min((current ?? -1) + 1, ids.count - 1)]
      case .up: highlighted = ids[max((current ?? ids.count) - 1, 0)]
      default: break
      }
    }
    .onKeyPress(.return) {
      guard let highlighted else { return .ignored }
      select(highlighted)
      return .handled
    }
  }

  private func list(hidden: [Entry], shown: [Entry]) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      if !hidden.isEmpty {
        KitMenuHeading("Not in view")
        ForEach(hidden, content: row)
      }
      if !hidden.isEmpty, !shown.isEmpty { KitMenuDivider() }
      if !shown.isEmpty {
        KitMenuHeading("In view")
        ForEach(shown, content: row)
      }
    }
  }

  private func row(_ entry: Entry) -> some View {
    let chrome = runtime.content(for: entry.tab.content.id)?.chrome
    let status = chrome?.status ?? .idle
    // Only the focused pane's tabs answer the number keys.
    let key =
      store.layout.focusedPaneID == pane.id ? commandKeyObserver.tabSelectionHint(atSlot: entry.number - 1) : nil
    return KitMenuRow(
      TabTitle.resolved(for: entry.tab, chrome: chrome),
      mark: .status(status), number: entry.number,
      isHighlighted: highlighted == entry.id
    ) {
      select(entry.id)
    } end: {
      if let agent = chrome?.agentName(showing: status) { Text(agent).lineLimit(1) }
      Text(key ?? "")
        .kitFont(.mono)
        .fixedSize()
        .frame(minWidth: metrics.scaled(20), alignment: .trailing)
    }
    .id(entry.id)
  }
}

/// Ends the zoom, and says what it hides.
private struct PaneExitZoomButton: View {
  let paneID: PaneID
  let isCompact: Bool
  let store: StoreOf<LayoutFeature>
  let runtime: ContentRuntime

  @Shared(.settingsFile) private var settingsFile
  @Environment(\.kitMetrics) private var metrics

  var body: some View {
    let overflow = TabOverflow(
      panes: TabOverflow.panesHiddenByZoom(in: store.layout, windowed: store.windowedPaneIDs),
      status: runtime.status(of:))
    let key = AppShortcuts.toggleSplitZoom.effective(from: settingsFile.global.shortcutOverrides)?.display
    Button {
      store.send(.toggleZoom(paneID: paneID))
    } label: {
      HStack(spacing: metrics.scaled(6)) {
        KitIcon(.zoom)
        PaneHiddenCount(overflow: overflow, word: "hidden", isCompact: isCompact)
      }
      .fixedSize()
    }
    .buttonStyle(KitChipButtonStyle(isOn: true))
    .help("Exit Zoom" + (key.map { " (\($0))" } ?? ""))
    .accessibilityLabel("Exit Zoom, \(overflow.text("hidden"))")
  }
}

extension ContentRuntime {
  /// The live mark, also of a tab in a strip that is not on screen.
  fileprivate func status(of tab: TabItem) -> ActivityStatus {
    content(for: tab.content.id)?.chrome?.status ?? .idle
  }
}

private struct MiddleClickView: NSViewRepresentable {
  let action: () -> Void

  func makeNSView(context: Context) -> MiddleClickNSView {
    MiddleClickNSView(action: action)
  }

  func updateNSView(_ nsView: MiddleClickNSView, context: Context) {
    nsView.action = action
  }
}

private final class MiddleClickNSView: NSView {
  var action: () -> Void

  init(action: @escaping () -> Void) {
    self.action = action
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let event = NSApp.currentEvent,
      event.type == .otherMouseDown || event.type == .otherMouseUp
    else { return nil }
    return super.hitTest(point)
  }

  override func otherMouseUp(with event: NSEvent) {
    if event.buttonNumber == 2 {
      action()
    } else {
      super.otherMouseUp(with: event)
    }
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
