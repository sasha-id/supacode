import AppKit
import ComposableArchitecture
import OrderedCollections
import SupacodeSettingsShared
import SwiftUI

/// What the detail lists while no worktree is open: the agents that wait, else the worktrees used last.
struct NothingSelectedPage: Equatable {
  enum Row: Equatable, Identifiable {
    case agent(AgentList.Entry)
    case worktree(Worktree.ID)

    enum Key: Hashable {
      case agent(AgentList.Entry.Key)
      case worktree(Worktree.ID)
    }

    var id: Key {
      switch self {
      case .agent(let entry): .agent(entry.id)
      case .worktree(let id): .worktree(id)
      }
    }

    func open(in store: StoreOf<RepositoriesFeature>) {
      switch self {
      case .agent(let entry):
        store.send(.agentStatus(.show(worktreeID: entry.worktreeID, surfaceID: entry.surfaceID)))
      case .worktree(let id):
        store.send(.selectWorktree(id, focusTerminal: true))
      }
    }
  }

  struct Section: Equatable, Identifiable {
    let title: String
    let rows: [Row]

    var id: String { title }
  }

  let title: String
  let text: String?
  let sections: [Section]

  init(_ state: RepositoriesFeature.State) {
    self.init(state.agentList) { state.recentWorktrees }
  }

  /// `recent` is asked only when no agent has anything for the person.
  init(_ list: AgentList, recent: () -> RecentWorktrees) {
    let waiting = list.needsYou.count
    let failed = list.failed.count
    let finished = list.finished.count
    if waiting > 0 {
      title = waiting == 1 ? "1 agent needs you" : "\(waiting) agents need you"
    } else {
      title = "Nothing needs you"
    }
    if failed + finished > 0 {
      let parts = [(failed, "failed"), (finished, "finished")].filter { $0.0 > 0 }
      let words = parts.map { "\(Self.word($0.0)) \($0.1)" }.joined(separator: " and ")
      let sentence = words.prefix(1).uppercased() + words.dropFirst()
      text = finished > 0 ? "\(sentence) since you last looked." : "\(sentence)."
    } else if waiting == 0, list.workingCount > 0 {
      text = list.workingCount == 1 ? "1 agent is working." : "\(list.workingCount) agents are working."
    } else {
      text = nil
    }
    var sections = [("Needs you", list.needsYou), ("Failed", list.failed), ("Finished", list.finished)]
      .filter { !$0.1.isEmpty }
      .map { Section(title: $0.0, rows: $0.1.map(Row.agent)) }
    if sections.isEmpty {
      let recent = recent()
      if !recent.ids.isEmpty {
        sections = [Section(title: recent.isPinned ? "Pinned" : "Recent", rows: recent.ids.map(Row.worktree))]
      }
    }
    self.sections = sections
  }

  var rows: [Row] { sections.flatMap(\.rows) }

  private static func word(_ number: Int) -> String {
    let words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
    return words.indices.contains(number - 1) ? words[number - 1] : "\(number)"
  }
}

struct RecentWorktrees: Equatable {
  var ids: [Worktree.ID]
  /// Nothing was opened since the start, which forgets what was.
  var isPinned = false
}

extension RepositoriesFeature.State {
  var recentWorktrees: RecentWorktrees {
    let recent = worktreeMRU.lazy.filter { isSelectionValid($0) }.prefix(5)
    guard recent.isEmpty else { return RecentWorktrees(ids: Array(recent)) }
    return RecentWorktrees(ids: Array(orderedHighlightPinnedIDs().prefix(5)), isPinned: true)
  }
}

struct NothingSelectedView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<AppFeature>
  let repositoriesStore: StoreOf<RepositoriesFeature>
  /// The row the arrow keys are on; the first one until they are used.
  @State private var cursor: NothingSelectedPage.Row.Key?
  @FocusState private var isFocused: Bool

  var body: some View {
    let page = NothingSelectedPage(repositoriesStore.state)
    let rows = page.rows
    let current = rows.first { $0.id == cursor }?.id ?? rows.first?.id
    ScrollViewReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: metrics.scaled(20)) {
          ViewThatFits(in: .horizontal) {
            HStack(spacing: metrics.space2) {
              heading(page)
              Spacer(minLength: metrics.space4)
              NothingSelectedActions(store: store)
            }
            VStack(alignment: .leading, spacing: metrics.space3) {
              heading(page)
              HStack(spacing: metrics.space2) { NothingSelectedActions(store: store) }
            }
          }
          ForEach(page.sections) { section in
            VStack(alignment: .leading, spacing: 0) {
              sectionHeading(section)
              ForEach(section.rows) { row in
                NothingSelectedRow(
                  row: row, isCurrent: row.id == current, store: repositoriesStore
                ) {
                  row.open(in: repositoriesStore)
                }
              }
            }
          }
        }
        .frame(maxWidth: metrics.scaled(680))
        .padding(.top, metrics.scaled(56))
        .padding([.horizontal, .bottom], metrics.scaled(32))
        .frame(maxWidth: .infinity)
      }
      .kitScrollLine()
      .onChange(of: cursor) { if let cursor { proxy.scrollTo(cursor) } }
    }
    .kitFont(.body)
    .foregroundStyle(theme.text)
    .focusable()
    .focused($isFocused)
    .focusEffectDisabled()
    // Return in the sidebar's list opens the first one, so that is the marked one then.
    .onChange(of: isFocused) { if !isFocused { cursor = nil } }
    .onKeyPress(keys: [.upArrow, .downArrow, .return], phases: [.down, .repeat]) { press in
      guard let index = rows.firstIndex(where: { $0.id == current }) else { return .ignored }
      switch press.key {
      case .upArrow: cursor = rows[max(index - 1, 0)].id
      case .downArrow: cursor = rows[min(index + 1, rows.count - 1)].id
      // Not while it is held: it may have been pressed for what was here before.
      default: if press.phase == .down { rows[index].open(in: repositoriesStore) }
      }
      return .handled
    }
    .task {
      // Only when nothing else has the keyboard, such as the list in the sidebar.
      if NSApp.keyWindow?.firstResponder is NSWindow { isFocused = true }
    }
  }

  private func heading(_ page: NothingSelectedPage) -> some View {
    VStack(alignment: .leading, spacing: metrics.scaled(3)) {
      Text(page.title).kitFont(.page).accessibilityAddTraits(.isHeader)
      if let text = page.text { Text(text).foregroundStyle(theme.text2) }
    }
    .fixedSize()
  }

  private func sectionHeading(_ section: NothingSelectedPage.Section) -> some View {
    HStack(spacing: metrics.scaled(6)) {
      Text(section.title)
      Text(section.rows.count, format: .number.grouping(.never)).kitFont(.mono)
    }
    .foregroundStyle(theme.text2)
    .padding(.horizontal, metrics.scaled(10))
    .padding(.bottom, metrics.scaled(5))
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay(alignment: .bottom) { theme.line.frame(height: 1) }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
  }
}

private struct NothingSelectedActions: View {
  let store: StoreOf<AppFeature>

  var body: some View {
    let menu = store.worktreeMenuSnapshot
    let find = AppShortcuts.worktreeSwitcher.effective(from: menu.shortcutOverrides)?.keyboardShortcut.kitHint
    let new = AppShortcuts.newWorktree.effective(from: menu.shortcutOverrides)?.keyboardShortcut.kitHint
    KitButton("Go to Worktree", icon: .search, key: find) {
      store.send(.commandPalette(.togglePresentInMode(.worktreeSwitcher)))
    }
    KitButton("New Worktree", icon: .plus, key: new) {
      store.send(.repositories(.createRandomWorktree))
    }
    .disabled(!menu.canCreateWorktree)
  }
}

private struct NothingSelectedRow: View {
  @Environment(\.kitMetrics) private var metrics
  let row: NothingSelectedPage.Row
  let isCurrent: Bool
  let store: StoreOf<RepositoriesFeature>
  let open: () -> Void

  var body: some View {
    Button(action: open) {
      TimelineView(.everyMinute) { context in content(now: context.date) }
    }
    .buttonStyle(.plain)
  }

  @ViewBuilder
  private func content(now: Date) -> some View {
    switch row {
    case .agent(let entry):
      line(
        entry.title, status: entry.state, question: entry.question, repository: entry.repository, now: now)
    case .worktree(let id):
      if let item = store.sidebarItems[id: id] {
        let title = SidebarDisplayName.resolved(custom: item.customTitle, fallback: nil).map(KitRowTitle.text)
        line(
          title ?? (item.isFolder ? .text(item.name) : .name(item.branchName)), status: item.activity,
          question: nil,
          repository: item.isFolder ? nil : store.sidebarStructure.headingByID[item.repositoryID]?.name, now: now)
      }
    }
  }

  private func line(
    _ title: KitRowTitle, status: ActivityState, question: String?, repository: String?, now: Date
  ) -> some View {
    KitRow(
      title, mark: .status(status.status), subtitle: question, repository: repository ?? "",
      age: SidebarRowText.age(since: status.since, now: now), height: metrics.scaled(question == nil ? 31 : 45),
      isSelected: isCurrent
    ) {
      KitKeyHint("↩").opacity(isCurrent ? 1 : 0).accessibilityHidden(true)
    }
    .help(question ?? "")
  }
}

private struct UnavailableRepositoryTitle: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let repositoryID: Repository.ID
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    let problem = store.state.problem(of: repositoryID)
    let section = store.sidebar.sections[repositoryID]
    let url = URL(fileURLWithPath: repositoryID.rawValue).standardizedFileURL
    KitStripe(section?.color ?? section?.folderWorktreeItem(for: repositoryID)?.color)
    Text(
      Repository.sidebarDisplayName(
        custom: store.sidebar.customTitleForUnloadedRepository(repositoryID), fallback: Repository.name(for: url))
    )
    .kitFont(.large, weight: .medium)
    if let host = RepositoriesFeature.parseRemoteRoot(repositoryID.rawValue)?.host {
      SidebarHostLabel(host: host.displayAuthority)
    }
    KitMarkView(problem.mark).padding(.leading, metrics.space3)
    Text(problem.reason).foregroundStyle(theme.text2)
  }
}

/// Names the detail in the toolbar while no worktree is open.
struct DetailPageTitle: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<RepositoriesFeature>
  let scheme: ColorScheme

  var body: some View {
    HStack(spacing: metrics.scaled(7)) {
      if store.state.isShowingArchivedWorktrees {
        KitIcon(.archive)
        Text("Archived worktrees").kitFont(.large, weight: .medium)
        let count = store.state.archivedWorktreesByRepository().reduce(0) { $0 + $1.worktrees.count }
        if count > 0 {
          Text(count, format: .number.grouping(.never))
            .kitFont(.mono)
            .foregroundStyle(theme.text2)
        }
      } else if let repositoryID = store.state.selectedFailedRepositoryID {
        UnavailableRepositoryTitle(repositoryID: repositoryID, store: store)
      } else if store.selection == nil, !store.repositories.isEmpty {
        Text("No worktree open").kitFont(.large).foregroundStyle(theme.text2)
      }
    }
    .foregroundStyle(theme.text)
    .fixedSize()
    .frame(height: metrics.control)
    .background { TerminalSchemeHost(scheme: scheme) { Color.clear } }
    .accessibilityElement(children: .combine)
  }
}
