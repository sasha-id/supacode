import AppKit
import ComposableArchitecture
import Sharing
import SupacodeSettingsShared
import SwiftUI

struct SidebarListView: View {
  @Bindable var store: StoreOf<RepositoriesFeature>
  let terminalManager: WorktreeTerminalManager
  private enum Area { case pinned, list }
  @FocusState private var focusedArea: Area?
  @State private var pinnedSelection = SidebarPinnedSelection()
  @State private var isNarrow = false
  @Environment(\.kitMetrics) private var metrics
  @Shared(.settingsFile) private var settingsFile
  /// Read here purely so SwiftUI re-runs the body (and fires the `.onChange`
  /// below) when the menu writes a new value. The structure compute itself
  /// reads the toggles via local `@Shared` inside the reducer.
  @Shared(.sidebarNestWorktreesByBranch) private var nestWorktreesByBranch: Bool
  @Shared(.sidebarSectionSort) private var sectionSort: SidebarSectionSort
  @Shared(.sidebarPinnedClosed) private var isPinnedClosed: Bool

  var body: some View {
    let state = store.state
    let structure = state.sidebarStructure
    let currentSelections = state.sidebarSelections
    let pinnedRowIDs = structure.pinnedRowIDs
    let sections = structure.listSections
    // The list never hears of a selected pinned row: it would keep it beside its own.
    let listSelections = currentSelections.subtracting(pinnedRowIDs.map(SidebarSelection.worktree))
    let selection = Binding<Set<SidebarSelection>>(
      get: { listSelections },
      set: { newValue in
        guard newValue != listSelections else { return }
        store.send(.selectionChanged(newValue, focusTerminal: true))
      }
    )
    let pendingSidebarReveal = state.pendingSidebarReveal

    // The only legal view-side computation: a trivial join of the pinned rows
    // with the shortcut overrides. The modifier keys are read by the row's
    // number, so a press doesn't re-run this body.
    let overrides = settingsFile.global.shortcutOverrides
    var shortcutHintByID: [Worktree.ID: String] = [:]
    for (index, rowID) in structure.numberedRowIDs.enumerated() {
      shortcutHintByID[rowID] = AppShortcuts.worktreeSelectionShortcutDisplay(atSlot: index, overrides: overrides)
    }

    let selectedArea: Area = state.selectedWorktreeID.map(structure.openPinnedRowIDs.contains) == true ? .pinned : .list
    let isSidebarFocused = focusedArea != nil
    let context = SidebarListContext(
      nameTailByID: structure.nameTailByID,
      shortcutHintByID: shortcutHintByID,
      selectedRowIDs: Set(currentSelections.compactMap(\.worktreeID)),
      isFocused: isSidebarFocused,
      renaming: state.renaming
    )
    let raisedSectionIDs = structure.raisedSectionIDs
    let groupAboveDivider = structure.groupAboveDivider
    let isFiltered = state.statusFilter != .all
    let narrowWidth = metrics.scaled(280)
    let isFailureSelected = { (section: SidebarStructure.Section) in
      section.repositoryID.map { currentSelections.contains(.failedRepository($0)) } ?? false
    }
    let isEmpty = state.hasNoRepositories

    return ScrollViewReader { scrollProxy in
      SidebarPinnedLayout {
        if !pinnedRowIDs.isEmpty {
          SidebarPinnedArea(
            rowIDs: pinnedRowIDs, context: context.restricted(to: pinnedRowIDs),
            repositoryHighlightByID: structure.repositoryHighlightByID, marks: structure.pinnedScrollMarks,
            isClosed: structure.isPinnedClosed, isNarrow: isNarrow, store: store, click: clickPinned
          )
          .equatable()
          .focusable()
          .focused($focusedArea, equals: .pinned)
          .focusEffectDisabled()
          .onKeyPress { handle($0) }
          .dropDestination(for: URL.self) { urls, _ in openFolders(urls) }
        }
        VStack(spacing: 0) {
          if case .highlight(.needsYou, let rowIDs) = sections.first, !rowIDs.isEmpty {
            // Above the list and not in it, so it stays while the rows scroll.
            SidebarGroupHeading(
              kind: .needsYou,
              count: rowIDs.count,
              nextAgentKey: AppShortcuts.jumpToLatestUnread.effective(from: overrides)?.display,
              isFiltered: isFiltered
            )
            .padding(.horizontal, metrics.space2)
          }
          List(selection: selection) {
            ForEach(sections) { section in
              SidebarSectionDispatcher(
                section: section,
                heading: section.repositoryID.flatMap { structure.headingByID[$0] },
                repositoryHighlightByID: section.isHighlight ? structure.repositoryHighlightByID : [:],
                context: context.restricted(to: section.rowIDs),
                isRaised: raisedSectionIDs.contains(section.id),
                hasDivider: groupAboveDivider.map { section.id == .highlight($0) } ?? false,
                isFiltered: isFiltered,
                isNarrow: isNarrow,
                newWorktreeKey: AppShortcuts.newWorktree.effective(from: overrides)?.display,
                isFailureSelected: isFailureSelected(section),
                isFailureFocused: isSidebarFocused && isFailureSelected(section),
                missingRowIDs: section.repositoryID.flatMap { structure.missingRowIDs[$0] } ?? [],
                headingRenaming: section.repositoryID.flatMap { state.renaming?.ofHeading($0) },
                store: store
              )
            }
            .onMove(
              perform: sectionSort.allowsReordering
                ? { offsets, destination in
                  handleRepositoryMove(
                    offsets: offsets,
                    destination: destination,
                    structure: structure
                  )
                } : nil
            )
            .listRowSeparator(.hidden)
            if !isFiltered { SidebarCloneRows(store: store) }
          }
          // Full-bleed rows without the padding of `.sidebar`; `KitRow` draws selection and hover.
          .listStyle(.plain)
          .scrollContentBackground(.hidden)
          .focused($focusedArea, equals: .list)
          .onChange(of: state.statusFilter) { _, filter in
            // Esc must reach the list, not the agent in the terminal.
            if filter != .all { focusedArea = .list }
          }
          .onChange(of: nestWorktreesByBranch, initial: true) { _, _ in
            store.send(.sidebarNestByBranchChanged)
          }
          .onChange(of: isPinnedClosed) { _, _ in
            // Has no effect of its own: the structure is built again and reads the new value.
            store.send(.sidebarNestByBranchChanged, animation: .easeOut(duration: 0.2))
          }
          .onChange(of: sectionSort, initial: true) { oldValue, newValue in
            // `initial: true` so a change made while the sidebar column is
            // collapsed still lands on the next appear (the View menu writes
            // `@Shared` even when this view is unmounted). Animate a real toggle;
            // the initial appear (oldValue == newValue) resyncs without motion.
            store.send(.sidebarSectionSortChanged, animation: oldValue == newValue ? nil : .default)
          }
          .dropDestination(for: URL.self) { urls, _ in
            openFolders(urls)
          }
          .onKeyPress { handle($0) }
          .background(
            // NSOutlineView consumes arrow keys before SwiftUI `onKeyPress` runs.
            SidebarArrowMonitor(isSidebarFocused: isSidebarFocused) { key, extends in
              takeArrow(key, extends: extends) { scrollProxy.scrollTo($0) }
            }
          )
          .background(SidebarSelectionHighlightRemover())
          .environment(\.defaultMinListRowHeight, 1)
          .kitScrollLine(
            marks: structure.scrollMarks, staysAtTop: state.renaming == nil && pendingSidebarReveal == nil
          )
          .overlay {
            if isEmpty {
              SidebarNoRepositories(
                key: AppShortcuts.openRepository.effective(from: overrides)?.keyboardShortcut.kitHint
              ) {
                store.send(.setOpenPanelPresented(true))
              }
              .dropDestination(for: URL.self) { urls, _ in openFolders(urls) }
            } else if isFiltered, case .highlight(let kind, let rowIDs) = sections.first, rowIDs.isEmpty {
              SidebarNoMatches(kind: kind) { store.send(.setStatusFilter(.all)) }
            }
          }
        }
      }
      .frame(minWidth: 220)
      .onChange(of: state.selection) { previous, selection in
        guard previous != nil, let rowID = selection?.worktreeID else { return }
        // Only as far as needed; a row in view stays where it is.
        scrollProxy.scrollTo(rowID)
      }
      .onChange(of: selectedArea) { _, area in
        // Also when the worktree is unpinned or archived, or "Pinned" is closed, and its row is gone.
        if focusedArea != nil { focusedArea = area }
      }
      .onGeometryChange(for: Bool.self) { proxy in
        proxy.size.width < narrowWidth
      } action: {
        isNarrow = $0
      }
      .task(id: pendingSidebarReveal?.id) {
        await revealPendingSidebarWorktree(pendingSidebarReveal, with: scrollProxy)
      }
      .task(id: state.renaming) {
        guard let renaming = store.renaming else { return }
        // The row may be in a group that has just been opened.
        await Task.yield()
        await Task.yield()
        if let rowID = renaming.rowID {
          scrollProxy.scrollTo(rowID)
        } else if case .repository(let id) = renaming.target {
          scrollProxy.scrollTo(SidebarStructure.Section.SectionID.repository(id))
        }
      }
    }
  }

  /// A click in "Pinned". The list handles its own.
  private func clickPinned(_ rowID: Worktree.ID) {
    let modifiers = NSApp.currentEvent?.modifierFlags.intersection([.command, .shift]) ?? []
    let selected = store.state.sidebarSelections
    let next = pinnedSelection.click(
      rowID, modifiers: modifiers, selected: selected, in: store.sidebarStructure.pinnedRowIDs)
    focusedArea = .pinned
    if next != selected { store.send(.selectionChanged(next, focusTerminal: modifiers.isEmpty)) }
  }

  /// `NSOutlineView` consumes arrow keys before SwiftUI `onKeyPress` runs, and at its first row it does nothing.
  private func takeArrow(_ key: NSEvent.SpecialKey, extends: Bool, scrollTo: (Worktree.ID) -> Void) -> Bool {
    guard store.renaming == nil else { return false }
    if key == .rightArrow {
      guard !extends, let host = selectedTerminalHost else { return false }
      host.focusSelectedTab()
      return true
    }
    let selected = store.state.sidebarSelections
    let structure = store.sidebarStructure
    guard
      let next = pinnedSelection.arrow(isUp: key == .upArrow, extends: extends, selected: selected, in: structure)
    else { return false }
    if next != selected { store.send(.selectionChanged(next, focusTerminal: !extends)) }
    let marked = structure.pinnedRowIDs.filter { next.contains(.worktree($0)) }
    if extends, let rowID = pinnedSelection.end(of: marked) { scrollTo(rowID) }
    return true
  }

  private var selectedTerminalHost: WorktreeContentHost? {
    guard let worktreeID = store.selectedWorktreeID, store.sidebarSelectedWorktreeIDs == [worktreeID] else {
      return nil
    }
    return terminalManager.hostIfExists(for: worktreeID)
  }

  /// The same keys in both areas.
  private func handle(_ keyPress: KeyPress) -> KeyPress.Result {
    // What is typed for a name is for the field alone.
    guard store.renaming == nil else { return .ignored }
    if keyPress.key == .escape {
      // Never forwarded below: in a terminal it interrupts the agent.
      if store.sidebarSelectedWorktreeIDs.count > 1 {
        SelectionBar.clear(store)
      } else if store.statusFilter != .all {
        store.send(.setStatusFilter(.all))
      }
      return .handled
    }
    if keyPress.key == .return, store.selection == nil {
      if keyPress.phase == .down { NothingSelectedPage(store.state).rows.first?.open(in: store) }
      return .handled
    }
    guard !keyPress.characters.isEmpty else { return .ignored }
    let navigationKeys: Set<KeyEquivalent> = [
      .upArrow, .downArrow, .leftArrow, .rightArrow,
      .home, .end, .pageUp, .pageDown,
    ]
    guard !navigationKeys.contains(keyPress.key) else { return .ignored }
    let hasCommandModifier = keyPress.modifiers.contains(.command)
    if hasCommandModifier { return .ignored }
    guard let host = selectedTerminalHost else { return .ignored }
    host.focusAndInsertText(keyPress.characters)
    return .handled
  }

  private func openFolders(_ urls: [URL]) {
    let folders = urls.filter(\.isFileURL)
    guard !folders.isEmpty else { return }
    store.send(.openRepositories(folders))
  }

  /// SwiftUI's `.onMove` reports offsets in the flat ForEach data array. The
  /// structure exposes `reorderableRepositoryIDs` so we can translate a flat
  /// move into the repository index space the `.repositoriesMoved` reducer
  /// expects. Non-repo sections carry `.moveDisabled(true)` so they can't be
  /// sources of a drag; the destination clamps below.
  private func handleRepositoryMove(
    offsets: IndexSet,
    destination: Int,
    structure: SidebarStructure
  ) {
    let sections = structure.listSections
    let repoIDs = structure.reorderableRepositoryIDs
    guard !repoIDs.isEmpty else { return }
    let sourceFlat = offsets.sorted()
    let sectionsCount = sections.count
    // Map flat section indices to repo indices via SectionID matching. Skip
    // any flat offset that doesn't correspond to a reorderable repo section.
    var repoOffsets = IndexSet()
    for index in sourceFlat where index < sectionsCount {
      let section = sections[index]
      switch section {
      case .repository(let repositoryID, _),
        .folder(let repositoryID, _),
        .singleWorktree(let repositoryID, _),
        .failedRepository(let repositoryID, _, _, _, _),
        .environmentBlockedRepository(let repositoryID, _, _, _):
        if let repoIndex = repoIDs.firstIndex(of: repositoryID) {
          repoOffsets.insert(repoIndex)
        }
      case .highlight, .placeholder:
        continue
      }
    }
    guard !repoOffsets.isEmpty else { return }
    let clampedDestination = min(max(destination, 0), sectionsCount)
    let repoDestination: Int
    if clampedDestination >= sectionsCount {
      repoDestination = repoIDs.count
    } else {
      let section = sections[clampedDestination]
      switch section {
      case .repository(let repositoryID, _),
        .folder(let repositoryID, _),
        .singleWorktree(let repositoryID, _),
        .failedRepository(let repositoryID, _, _, _, _),
        .environmentBlockedRepository(let repositoryID, _, _, _):
        repoDestination = repoIDs.firstIndex(of: repositoryID) ?? repoIDs.count
      case .highlight, .placeholder:
        // Dropping above the highlight prefix collapses to "before the first repo".
        repoDestination = 0
      }
    }
    store.send(.repositoriesMoved(repoOffsets, repoDestination))
  }

  @MainActor
  private func revealPendingSidebarWorktree(
    _ pendingSidebarReveal: RepositoriesFeature.PendingSidebarReveal?,
    with scrollProxy: ScrollViewProxy
  ) async {
    guard let pendingSidebarReveal else { return }
    if store.state.isHiddenByFilter(pendingSidebarReveal.worktreeID) { store.send(.setStatusFilter(.all)) }
    if store.sidebarStructure.isPinnedClosed, store.sidebarStructure.isPinned(pendingSidebarReveal.worktreeID) {
      $isPinnedClosed.withLock { $0 = false }
      // Now, not in the next update: the rows must be there before the scrolling.
      store.send(.sidebarNestByBranchChanged)
    }
    // Give SwiftUI time to materialize newly expanded section rows before scrolling.
    await Task.yield()
    await Task.yield()
    focusedArea = store.sidebarStructure.isPinned(pendingSidebarReveal.worktreeID) ? .pinned : .list
    withAnimation(.easeOut(duration: 0.2)) {
      scrollProxy.scrollTo(pendingSidebarReveal.worktreeID, anchor: .center)
    }
    store.send(.consumePendingSidebarReveal(pendingSidebarReveal.id))
  }
}

extension SidebarStructure.Section {
  fileprivate var repositoryID: Repository.ID? {
    switch self {
    case .highlight, .placeholder: nil
    case .repository(let id, _), .folder(let id, _), .singleWorktree(let id, _),
      .failedRepository(let id, _, _, _, _), .environmentBlockedRepository(let id, _, _, _):
      id
    }
  }
}

/// The sidebar before the first repository is added.
private struct SidebarNoRepositories: View {
  @Environment(\.kitMetrics) private var metrics
  let key: String?
  let add: () -> Void

  var body: some View {
    KitEmptyState("No repositories yet", text: "Drop a folder here, or add one.") {
      KitButton("Add Repository…", key: key, action: add)
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding(.top, metrics.scaled(20))
    .frame(maxHeight: .infinity, alignment: .top)
    .contentShape(.rect)
  }
}

/// What a filter without matches shows instead of rows.
private struct SidebarNoMatches: View {
  @Environment(\.kitMetrics) private var metrics
  let kind: SidebarStructure.HighlightKind
  let showAll: () -> Void

  var body: some View {
    KitEmptyState(title) {
      KitButton("Show All", key: "Esc", action: showAll)
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding(.top, metrics.scaled(28))
    .frame(maxHeight: .infinity, alignment: .top)
  }

  private var title: String {
    switch kind {
    case .needsYou: "No agent needs you"
    case .failed: "Nothing failed"
    case .working: "Nothing is working"
    case .finished: "Nothing new is finished"
    case .pinned: "Nothing is pinned"
    }
  }
}

/// Turns one `SidebarStructure.Section` into its view. The structure already answered what stands where; this only
/// receives what its own section shows, so that a change in one leaves the others alone.
private struct SidebarSectionDispatcher: View {
  let section: SidebarStructure.Section
  let heading: SidebarRepositoryHeading?
  let repositoryHighlightByID: [Repository.ID: SidebarHighlightRepoTag]
  let context: SidebarListContext
  let isRaised: Bool
  let hasDivider: Bool
  let isFiltered: Bool
  let isNarrow: Bool
  let newWorktreeKey: String?
  let isFailureSelected: Bool
  let isFailureFocused: Bool
  let missingRowIDs: [Worktree.ID]
  let headingRenaming: SidebarRenaming?
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    switch section {
    case .placeholder:
      SidebarPlaceholderView(store: store)
        .moveDisabled(true)
    case .highlight(let kind, let rowIDs):
      SidebarHighlightSection(
        kind: kind,
        rowIDs: rowIDs,
        context: context,
        repositoryHighlightByID: repositoryHighlightByID,
        hasDivider: hasDivider,
        isFiltered: isFiltered,
        isNarrow: isNarrow,
        store: store
      )
      .moveDisabled(true)
    case .failedRepository(let repositoryID, let rootURL, let customTitle, let color, _):
      SidebarUnavailableRepositorySection(
        repositoryID: repositoryID,
        rootURL: rootURL,
        customTitle: customTitle,
        color: color,
        isSelected: isFailureSelected,
        isFocused: isFailureFocused,
        isRaised: isRaised,
        store: store
      )
    case .environmentBlockedRepository(let repositoryID, let rootURL, let customTitle, let color):
      SidebarUnavailableRepositorySection(
        repositoryID: repositoryID,
        rootURL: rootURL,
        customTitle: customTitle,
        color: color,
        isWaitingForGit: true,
        isRaised: isRaised,
        store: store
      )
    case .folder(let repositoryID, let rowID), .singleWorktree(let repositoryID, let rowID):
      if let heading, let repository = store.state.repositories[id: repositoryID] {
        // One row that must be a direct child of the outer `.onMove` to receive repository drags.
        Section {
          SidebarItemRow(
            rowID: rowID,
            store: store,
            context: context.row(rowID),
            style: .repository(heading),
            isRepositoryRemoving: store.state.isRemovingRepository(repository),
            moveMode: .alwaysEnabled,
            standsForRepository: repository.isGitRepository,
            isRaised: isRaised
          )
        } header: {
          EmptyView()
        }
      }
    case .repository(let repositoryID, let groups):
      if let heading, let repository = store.state.repositories[id: repositoryID] {
        let isRemoving = store.state.isRemovingRepository(repository)
        // The heading is the section's own first row, not its `header:` slot, so that the outer `.onMove` sees one
        // draggable element per repository. The empty `header:` keeps two adjacent repositories apart.
        Section {
          SidebarRepositoryHeadingRow(
            repositoryID: repositoryID,
            heading: heading,
            isRemoving: isRemoving,
            isRaised: isRaised,
            newWorktreeKey: newWorktreeKey,
            renaming: headingRenaming,
            store: store
          )
          if heading.isExpanded {
            SidebarItemsView(
              repositoryID: repositoryID,
              groups: groups,
              context: context,
              isRepositoryRemoving: isRemoving,
              store: store
            )
            if !missingRowIDs.isEmpty, !isRemoving {
              SidebarMissingFoldersMessage(repositoryID: repositoryID, rowIDs: missingRowIDs, store: store)
            }
          }
        } header: {
          EmptyView()
        }
      }
    }
  }
}

/// One question for all of a repository's worktrees whose folder is gone.
private struct SidebarMissingFoldersMessage: View {
  let repositoryID: Repository.ID
  let rowIDs: [Worktree.ID]
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    KitMessage("\(rowIDs.count) folders are missing", mark: .status(.missing), isInline: true) {
      KitButton("Delete All…") {
        store.send(.requestDeleteSidebarItems(rowIDs.map { .init(worktreeID: $0, repositoryID: repositoryID) }))
      }
    }
    .sidebarListRow()
    .moveDisabled(true)
  }
}

/// Follows the counts of all repositories, so that `SidebarRepositoryHeadingView` is drawn again only for its own.
private struct SidebarRepositoryHeadingRow: View {
  let repositoryID: Repository.ID
  let heading: SidebarRepositoryHeading
  let isRemoving: Bool
  let isRaised: Bool
  let newWorktreeKey: String?
  let renaming: SidebarRenaming?
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    let counts = store.statusCountsByRepositoryID[repositoryID]?.all ?? StatusCounts()
    Group {
      if let renaming {
        SidebarRepositoryRenameHeading(renaming: renaming, heading: heading, count: counts[.all], store: store)
      } else {
        SidebarRepositoryHeadingView(
          repositoryID: repositoryID,
          heading: heading,
          counts: counts,
          isRemoving: isRemoving,
          newWorktreeKey: newWorktreeKey,
          store: store
        )
      }
    }
    .sidebarListRow(isRaised: isRaised)
  }
}

/// Drawn as the kit's heading, with a field for the name.
private struct SidebarRepositoryRenameHeading: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let renaming: SidebarRenaming
  let heading: SidebarRepositoryHeading
  let count: Int
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    HStack(spacing: metrics.scaled(6)) {
      KitIcon(heading.isExpanded ? .down : .right, size: 12)
      KitStripe(heading.color)
      SidebarRenameField(renaming: renaming, store: store)
      Text(count, format: .number.grouping(.never)).kitFont(.mono)
    }
    .foregroundStyle(theme.text2)
    .padding(.leading, metrics.scaled(6))
    .padding(.trailing, metrics.space2)
    .frame(height: metrics.heading, alignment: .bottom)
    .moveDisabled(true)
  }
}

/// Only the arrow and the buttons take clicks. This row is the one element the outer `.onMove` owns, and
/// `NSOutlineView` starts a drag from its own `mouseDown`: a click target over the whole row claims that event first
/// and repositories can no longer be moved. So the kit's heading, itself a button, lets the pointer through.
private struct SidebarRepositoryHeadingView: View {
  @Environment(\.kitMetrics) private var metrics
  @State private var isHovered = false
  let repositoryID: Repository.ID
  let heading: SidebarRepositoryHeading
  let counts: StatusCounts
  let isRemoving: Bool
  let newWorktreeKey: String?
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    let isExpanded = Binding(
      get: { heading.isExpanded },
      set: { newValue in
        _ = withAnimation(.easeInOut(duration: 0.2)) {
          store.send(.repositoryExpansionChanged(repositoryID, isExpanded: newValue))
        }
      }
    )
    KitHeading(
      repository: heading.name, color: heading.color, count: counts[.all], isExpanded: isExpanded, isOpaque: false
    ) {
      if let host = heading.hostInfo { SidebarHostLabel(host: host) }
      if isRemoving { KitStatusMark(.deleting) }
      if isHovered {
        // Room for the buttons.
        Color.clear.frame(width: 2 * metrics.toolWidth - metrics.scaled(6), height: 1)
      } else if !heading.isExpanded {
        KitStatusCounts(counts)
      }
    }
    .allowsHitTesting(false)
    .overlay(alignment: .leading) {
      Button {
        isExpanded.wrappedValue.toggle()
      } label: {
        Color.clear.frame(width: metrics.scaled(27)).contentShape(.rect)
      }
      .buttonStyle(.plain)
      .help(heading.isExpanded ? "Collapse \(heading.name)" : "Expand \(heading.name)")
      .accessibilityHidden(true)
    }
    .overlay(alignment: .trailing) {
      // Hidden and not removed: the menu must outlive the pointer leaving the row while it is open.
      HStack(spacing: 0) {
        KitToolMenu(.more, label: "More") { menuItems(showsKey: false) }
        KitToolButton(.plus, label: "New Worktree", key: newWorktreeKey) {
          store.send(.createRandomWorktreeInRepository(repositoryID))
        }
        .disabled(isRemoving)
      }
      .padding(.trailing, metrics.scaled(2))
      .opacity(isHovered ? 1 : 0)
      .allowsHitTesting(isHovered)
    }
    .kitRowGround()
    .onHover { isHovered = $0 }
    .contextMenu { menuItems(showsKey: true) }
  }

  private func menuItems(showsKey: Bool) -> some View {
    SidebarRepositoryMenuItems(
      repositoryID: repositoryID, isRemoving: isRemoving, isRemote: heading.hostInfo != nil, showsKey: showsKey,
      store: store)
  }
}

/// `KitRow` draws the selection, so the table under the `List` must not. SwiftUI has no setting for it.
struct SidebarSelectionHighlightRemover: NSViewRepresentable {
  func makeNSView(context: Context) -> NSView { FinderView() }

  func updateNSView(_ nsView: NSView, context: Context) {}

  private final class FinderView: NSView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      needsLayout = true
    }

    override func layout() {
      super.layout()
      var ancestor = superview
      while let view = ancestor {
        if let table = Self.table(in: view) {
          table.selectionHighlightStyle = .none
          return
        }
        ancestor = view.superview
      }
    }

    private static func table(in view: NSView) -> NSTableView? {
      if let table = view as? NSTableView { return table }
      for child in view.subviews {
        if let table = table(in: child) { return table }
      }
      return nil
    }
  }
}

/// Sees →, ↑ and ↓ before the view with the keyboard, which gets those that `handle` leaves.
private struct SidebarArrowMonitor: NSViewRepresentable {
  let isSidebarFocused: Bool
  /// The key, and whether ⇧ is held.
  let handle: (NSEvent.SpecialKey, Bool) -> Bool

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> NSView {
    let view = NSView(frame: .zero)
    context.coordinator.update(isSidebarFocused: isSidebarFocused, handle: handle)
    context.coordinator.install(host: view)
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {
    context.coordinator.update(isSidebarFocused: isSidebarFocused, handle: handle)
  }

  static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
    coordinator.uninstall()
  }

  @MainActor
  final class Coordinator {
    private var isSidebarFocused = false
    private var handle: (NSEvent.SpecialKey, Bool) -> Bool = { _, _ in false }
    private var monitor: Any?

    func update(isSidebarFocused: Bool, handle: @escaping (NSEvent.SpecialKey, Bool) -> Bool) {
      self.isSidebarFocused = isSidebarFocused
      self.handle = handle
    }

    func install(host: NSView) {
      guard monitor == nil else { return }
      // Local monitors are process-global; scope to the host's window so a
      // stale `@FocusState` in another window can't steal the keystroke.
      monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak host] event in
        guard let key = event.specialKey, [.rightArrow, .upArrow, .downArrow].contains(key) else { return event }
        let extends = event.modifierFlags.contains(.shift)
        let userModifiers: NSEvent.ModifierFlags = [.command, .option, .control]
        guard event.modifierFlags.isDisjoint(with: userModifiers) else { return event }
        guard let host, event.window === host.window else { return event }
        let consumed = MainActor.assumeIsolated {
          (self?.isSidebarFocused ?? false) && (self?.handle(key, extends) ?? false)
        }
        return consumed ? nil : event
      }
    }

    func uninstall() {
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
    }
  }
}
