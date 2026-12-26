import AppKit
import ComposableArchitecture
import Sharing
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

/// The sidebar's other content, opened with the bell: every agent that needs you, failed or finished, one entry each.
/// Reads its cache in its own body, so agents invalidate only this list.
struct NotificationsSidebarView: View {
  let store: StoreOf<RepositoriesFeature>
  let terminalManager: WorktreeTerminalManager
  @Shared(.settingsFile) private var settingsFile
  /// Opened with the keyboard: then the keyboard works in the list, and goes back to the terminal after it.
  @State private var isOpenedByKey = false
  @FocusState private var isOffPageFocused: Bool

  var body: some View {
    let list = store.menuBarSectionsCache
    let earlier = store.earlierEntries
    VStack(alignment: .leading, spacing: 0) {
      NotificationsTitleRow(
        canClearEarlier: earlier.contains { !$0.isUnread },
        clearEarlier: { clearEarlier(earlier) },
        openSettings: { terminalManager.appStore?.send(.settings(.setSelection(.notifications))) }
      )
      if settingsFile.global.inAppNotificationsEnabled {
        AgentListView(
          store: store,
          list: list,
          earlier: earlier,
          nextAgentKey: AppShortcuts.jumpToLatestUnread
            .effective(from: settingsFile.global.shortcutOverrides)?.keyboardShortcut.kitHint,
          tabNumber: tabNumber,
          takesKeyboard: isOpenedByKey
        )
      } else {
        KitEmptyState(
          "The list is off",
          text: "Supacode does not keep notifications, and the bell shows no number.",
          icon: .bell
        ) {
          KitButton("Turn On", help: "Keep a list of notifications") {
            let settings = terminalManager.appStore?.scope(state: \.settings, action: \.settings)
            settings?.inAppNotificationsEnabled = true
          }
        }
        .modifier(NotificationsKeyboard(store: store, isFocused: $isOffPageFocused, takesKeyboard: isOpenedByKey))
      }
    }
    .onAppear { isOpenedByKey = NSApp.currentEvent?.type == .keyDown }
    .onDisappear {
      guard isOpenedByKey, let worktreeID = store.selectedWorktreeID else { return }
      store.send(.sidebarItems(.element(id: worktreeID, action: .focusTerminalRequested)))
    }
  }

  private func clearEarlier(_ entries: [AgentList.Entry]) {
    for (worktreeID, entries) in Dictionary(grouping: entries, by: \.worktreeID) {
      terminalManager.hostIfExists(for: worktreeID)?
        .dismissReadNotifications(ofSurfaces: Set(entries.map(\.surfaceID)))
    }
  }

  /// The number the tab shows in its pane.
  private func tabNumber(_ entry: AgentList.Entry) -> Int? {
    guard entry.hasSiblings,
      let (pane, tab) = terminalManager.appStore?.withState({
        $0.terminals.layouts[id: entry.worktreeID]?.layout
          .tab(containingContent: ContentID(rawValue: entry.surfaceID))
      }),
      let index = pane.tabs.index(id: tab.id)
    else { return nil }
    return index + 1
  }
}

private struct NotificationsTitleRow: View {
  @Environment(\.kitMetrics) private var metrics
  let canClearEarlier: Bool
  let clearEarlier: () -> Void
  let openSettings: () -> Void

  var body: some View {
    HStack(spacing: metrics.space1) {
      Text("Notifications")
        .kitFont(.large, weight: .semibold)
        .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 0)
      Menu {
        Button("Clear Earlier", action: clearEarlier).disabled(!canClearEarlier)
        Button("Notification Settings", action: openSettings)
      } label: {
        KitIcon(.more)
      }
      .menuStyle(.button)
      .menuIndicator(.hidden)
      .buttonStyle(KitChipButtonStyle())
      .fixedSize()
      .help("Clear Earlier, Notification Settings")
      .accessibilityLabel("More")
    }
    .padding(.leading, metrics.space4)
    .padding(.trailing, metrics.space2)
  }
}

/// Takes the keyboard when the list was opened with it; Esc closes the list.
private struct NotificationsKeyboard: ViewModifier {
  let store: StoreOf<RepositoriesFeature>
  let isFocused: FocusState<Bool>.Binding
  let takesKeyboard: Bool

  func body(content: Content) -> some View {
    content
      .focusable()
      .focused(isFocused)
      .focusEffectDisabled()
      .onKeyPress(.escape) {
        store.send(.toggleNotificationsPane)
        return .handled
      }
      .onChange(of: takesKeyboard, initial: true) { if takesKeyboard { isFocused.wrappedValue = true } }
  }
}

private struct AgentListView: View {
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<RepositoriesFeature>
  let list: AgentList
  let earlier: [AgentList.Entry]
  let nextAgentKey: String?
  let tabNumber: (AgentList.Entry) -> Int?
  let takesKeyboard: Bool
  @State private var isEarlierExpanded = true
  /// The entry the arrow keys are on.
  @State private var cursor: AgentList.Entry.ID?
  @FocusState private var isFocused: Bool

  var body: some View {
    let selectedWorktreeID = store.selectedWorktreeID
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
          if list.isCalm {
            KitEmptyState(
              "Nothing needs you",
              text: list.workingCount > 0 ? "\(list.workingCount) still working." : nil,
              icon: .bell
            )
          }
          if !list.needsYou.isEmpty {
            Section {
              agentRows(list.needsYou, selected: selectedWorktreeID)
            } header: {
              KitHeading("Needs you", count: list.needsYou.count) {
                if let nextAgentKey { KitKeyHint(nextAgentKey) }
              }
            }
          }
          if !list.failed.isEmpty {
            Section {
              agentRows(list.failed, selected: selectedWorktreeID)
            } header: {
              KitHeading("Failed", count: list.failed.count)
            }
          }
          if !list.finished.isEmpty {
            Section {
              agentRows(list.finished, selected: selectedWorktreeID)
            } header: {
              KitHeading("Finished", count: list.finished.count) {
                Button("Mark All as Read") { store.send(.agentStatus(.markAllFinishedRead)) }
                  .buttonStyle(.plain)
                  .help("Mark all finished agents as read")
              }
            }
          }
          if !earlier.isEmpty {
            KitDivider()
            Section {
              if isEarlierExpanded { earlierRows }
            } header: {
              KitHeading("Earlier", count: earlier.count, isExpanded: $isEarlierExpanded)
            }
          }
        }
        .padding(.horizontal, metrics.space2)
        .padding(.bottom, metrics.space2)
      }
      .kitScrollLine()
      .modifier(NotificationsKeyboard(store: store, isFocused: $isFocused, takesKeyboard: takesKeyboard))
      // The Delete key types U+007F, while `.delete` is U+0008.
      .onKeyPress(keys: [.upArrow, .downArrow, .return, .delete, "\u{7F}"], action: handle)
      .onChange(of: cursor) { if let cursor { proxy.scrollTo(cursor) } }
    }
  }

  private func agentRows(_ entries: [AgentList.Entry], selected: Worktree.ID?) -> some View {
    ForEach(entries) { entry in
      AgentListRow(
        entry: entry,
        tabNumber: tabNumber(entry),
        // As many as fit without pushing the other agents out of view.
        noteLines: 2,
        isSelected: entry.worktreeID == selected,
        isFocused: isFocused && cursor == entry.id,
        markRead: { markRead(entry) },
        show: { show(entry) }
      )
    }
  }

  private var earlierRows: some View {
    ForEach(earlier) { entry in
      AgentListRow(entry: entry, isFocused: isFocused && cursor == entry.id) { show(entry) }
    }
  }

  private func show(_ entry: AgentList.Entry) {
    store.send(.agentStatus(.show(worktreeID: entry.worktreeID, surfaceID: entry.surfaceID)))
  }

  private func markRead(_ entry: AgentList.Entry) {
    guard let agent = entry.agent else { return }
    store.send(.agentStatus(.markAgentRead(.init(agent: agent, surfaceID: entry.surfaceID))))
  }

  private func handle(_ press: KeyPress) -> KeyPress.Result {
    let entries = list.needsYou + list.failed + list.finished + (isEarlierExpanded ? earlier : [])
    guard !entries.isEmpty else { return .ignored }
    let index = entries.firstIndex { $0.id == cursor }
    switch press.key {
    case .upArrow:
      cursor = entries[max((index ?? 0) - 1, 0)].id
    case .downArrow:
      cursor = entries[min(index.map { $0 + 1 } ?? 0, entries.count - 1)].id
    case .return:
      guard let index, entries[index].isOpen else { return .ignored }
      show(entries[index])
    default:
      guard let index, entries[index].agent != nil else { return .ignored }
      markRead(entries[index])
      cursor = (entries[(index + 1)...].first ?? entries[..<index].last)?.id
    }
    return .handled
  }
}

/// One entry of the bell's list or of the menu bar.
struct AgentListRow: View {
  @Environment(\.kitMetrics) private var metrics
  @State private var isHovered = false
  let entry: AgentList.Entry
  var tabNumber: Int?
  var noteLines = 1
  var isSelected = false
  var isFocused = false
  /// Offers a button for it under the pointer.
  var markRead: (() -> Void)?
  let show: () -> Void

  var body: some View {
    Button(action: show) {
      TimelineView(.everyMinute) { _ in row }
    }
    .buttonStyle(.plain)
    .disabled(!entry.isOpen)
    .help(entry.isOpen ? entry.question ?? entry.message ?? "Show this tab" : "This tab is closed")
    .accessibilityValue(entry.isUnread ? "Unread" : "")
    .overlay(alignment: .topTrailing) {
      if isHovered, let markRead {
        KitToolButton(.check, label: "Mark as Read", key: "Delete", action: markRead)
          .padding(.trailing, metrics.space2)
      }
    }
    .onHover { isHovered = $0 }
    .accessibilityActions {
      if let markRead { Button("Mark as Read", action: markRead) }
    }
  }

  @ViewBuilder private var row: some View {
    let age = entry.state.since.map { AgentList.ageText(since: $0, now: .now) }
    if entry.agent == nil {
      KitRow(
        entry.title, mark: .icon(entry.isUnread ? .bell : .check), subtitle: entry.message,
        repository: entry.repository, age: age, isDimmed: !entry.isUnread, isFocused: isFocused, isTopAligned: true)
    } else {
      KitRow(
        entry.title,
        mark: .status(entry.state.status),
        subtitle: entry.place(tab: tabNumber),
        note: entry.question,
        noteLines: noteLines,
        // The button takes the age's place.
        age: isHovered && markRead != nil ? "" : age,
        isSelected: isSelected,
        isFocused: isFocused,
        isTopAligned: true
      )
    }
  }
}
