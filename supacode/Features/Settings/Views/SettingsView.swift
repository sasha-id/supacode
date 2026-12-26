import AppKit
import ComposableArchitecture
import Foundation
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

struct SettingsView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @Bindable var settingsStore: StoreOf<SettingsFeature>
  @Bindable var repositoriesStore: StoreOf<RepositoriesFeature>
  /// Both searches and the page read it, and typing does not ask the keyboard layout for every key again.
  @State private var shortcuts = ShortcutList.defaults

  init(store: StoreOf<AppFeature>) {
    settingsStore = store.scope(state: \.settings, action: \.settings)
    repositoriesStore = store.scope(state: \.repositories, action: \.repositories)
  }

  var body: some View {
    let selection = settingsStore.selection ?? .general
    HStack(spacing: 0) {
      SettingsSidebarView(store: settingsStore, shortcuts: shortcuts)
        .frame(width: metrics.scaled(210))
      VStack(alignment: .leading, spacing: 0) {
        SettingsHeaderView(store: settingsStore, repositoriesStore: repositoriesStore, selection: selection)
          .padding(.top, metrics.scaled(18))
          .padding(.horizontal, metrics.scaled(28))
        SettingsDetailView(selection: selection, settingsStore: settingsStore, shortcuts: shortcuts)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .kitPanel()
      .padding([.vertical, .trailing], 6)
      .environment(\.markedSettingID, settingsStore.markedSettingID)
    }
    .background(theme.frame)
    .ignoresSafeArea(.container, edges: .top)
    .toolbar {
      // Some pages still have toolbar items: without this one the window's buttons would move with them.
      ToolbarItem(placement: .principal) { Color.clear.frame(width: 0, height: 0) }
    }
    .sheet(item: $repositoriesStore.scope(state: \.expiryQuestion, action: \.expiryQuestion)) {
      ExpiryQuestionView(store: $0, colors: repositoryColors)
    }
    .frame(minWidth: 750, minHeight: 500)
    .onChange(of: settingsStore.state.shortcutKeys, initial: true) { _, keys in shortcuts = ShortcutList(keys) }
    .onAppear {
      settingsStore.send(.openTapped)
    }
    .onDisappear {
      settingsStore.send(.setSelection(nil))
      if repositoriesStore.expiryQuestion != nil { repositoriesStore.send(.expiryQuestion(.dismiss)) }
    }
  }

  private var repositoryColors: [String: RepositoryColor] {
    let colors = settingsStore.repositorySummaries.map { ($0.id, $0.color) }
    return Dictionary(colors) { first, _ in first }.compactMapValues(\.self)
  }
}

/// The pages and repositories, or what the search found.
private struct SettingsSidebarView: View {
  /// Everything search knows by itself; shortcuts and repositories are added by it.
  private static let searchEntries =
    AppearanceSettingsView.searchEntries + AgentsSettingsView.searchEntries + NotificationsSettingsView.searchEntries
    + TerminalSettingsView.searchEntries + WorktreeSettingsView.searchEntries + ForgesSettingsView.searchEntries
    + GlobalScriptsSettingsView.searchEntries + KeyboardShortcutsSettingsView.searchEntries

  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<SettingsFeature>
  let shortcuts: ShortcutList
  @State private var query = ""
  /// Kept, so that an arrow key does not search again.
  @State private var groups: [SettingsSearch.Group] = []
  @State private var highlighted: SettingsSearch.Result.ID?
  @FocusState private var isListFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      KitSearchField("Search settings", text: $query)
        .onKeyPress(.downArrow) { move(by: 1) }
        .onKeyPress(.upArrow) { move(by: -1) }
        .onKeyPress(.return) { openHighlighted() }
        .onKeyPress(.escape) {
          guard !query.isEmpty else { return .ignored }
          query = ""
          return .handled
        }
        .padding(.horizontal, metrics.scaled(10))
        .padding(.bottom, metrics.space2)
      if !isSearching {
        list { SettingsPagesList(store: store, isFocused: isListFocused) }
      } else if groups.isEmpty {
        KitEmptyState("No results for “\(shownQuery)”", text: "Try another word.")
      } else {
        list {
          SettingsResultsList(groups: groups, words: SettingsSearch.words(in: query), highlighted: highlighted) {
            open($0)
          }
        }
      }
    }
    // The window's buttons lie on top of it.
    .padding(.top, metrics.toolbar)
    .onChange(of: query) { search() }
    .onChange(of: store.repositorySummaries) { search(keepsHighlight: true) }
    .onChange(of: store.repositorySettingsByID) { search(keepsHighlight: true) }
  }

  private var isSearching: Bool { !SettingsSearch.words(in: query).isEmpty }

  private var shownQuery: String { query.count <= 30 ? query : "\(query.prefix(30))…" }

  private func list(@ViewBuilder content: @escaping () -> some View) -> some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 1) { content() }
          .padding(.horizontal, metrics.scaled(10))
          .padding(.bottom, metrics.scaled(10))
      }
      .kitScrollLine()
      .focusable()
      .focusEffectDisabled()
      .focused($isListFocused)
      .onKeyPress(.downArrow) { move(by: 1) }
      .onKeyPress(.upArrow) { move(by: -1) }
      .onKeyPress(.return) { openHighlighted() }
      .onChange(of: highlighted) { if let highlighted { proxy.scrollTo(highlighted) } }
      .onChange(of: store.selection) {
        if !isSearching, let row = store.state.sidebarRow { proxy.scrollTo(row) }
      }
    }
  }

  private func search(keepsHighlight: Bool = false) {
    guard isSearching else {
      groups = []
      highlighted = nil
      return
    }
    groups = SettingsSearch.groups(
      for: query, entries: Self.searchEntries, shortcuts: shortcuts, repositories: store.repositorySummaries,
      repositorySettings: store.repositorySettingsByID)
    let results = groups.flatMap(\.results)
    if keepsHighlight, results.contains(where: { $0.id == highlighted }) { return }
    highlighted = results.first?.id
  }

  private func move(by step: Int) -> KeyPress.Result {
    if isSearching {
      let results = groups.flatMap(\.results)
      guard !results.isEmpty else { return .handled }
      let index = results.firstIndex { $0.id == highlighted } ?? 0
      open(results[min(max(index + step, 0), results.count - 1)])
      return .handled
    }
    let rows = SettingsSection.pages + store.repositorySummaries.map(\.section)
    let index = store.state.sidebarRow.flatMap { rows.firstIndex(of: $0) } ?? 0
    let row = rows[min(max(index + step, 0), rows.count - 1)]
    if row != store.state.sidebarRow { store.send(.setSelection(row)) }
    return .handled
  }

  private func openHighlighted() -> KeyPress.Result {
    guard let result = groups.flatMap(\.results).first(where: { $0.id == highlighted }) else { return .ignored }
    open(result)
    return .handled
  }

  private func open(_ result: SettingsSearch.Result) {
    highlighted = result.id
    store.send(.searchResultSelected(result))
  }
}

extension SettingsFeature.State {
  /// The row of the sidebar that stands for the visible page: a repository has one for both of its pages.
  fileprivate var sidebarRow: SettingsSection? {
    guard let repositoryID = selection?.repositoryID else { return selection }
    return repositorySummaries.first { $0.id == repositoryID }?.section
  }
}

private struct SettingsPagesList: View {
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<SettingsFeature>
  let isFocused: Bool

  var body: some View {
    let selected = store.state.sidebarRow
    ForEach(SettingsSection.pages, id: \.self) { page in
      row(page, isSelected: page == selected) {
        KitRow(
          .text(page.title), mark: .icon(page.icon), height: metrics.settingsSidebarRow, isSelected: page == selected,
          isFocused: isFocused && page == selected)
      }
    }
    if !store.repositorySummaries.isEmpty {
      KitHeading("Repositories")
      ForEach(store.repositorySummaries, id: \.id) { repository in
        row(repository.section, isSelected: repository.section == selected) {
          KitRow(
            .text(repository.name), mark: .stripe(repository.color), height: metrics.settingsSidebarRow,
            isSelected: repository.section == selected, isFocused: isFocused && repository.section == selected
          ) { RepositoryHostLabel(repository: repository) }
        }
        .help(repository.name)
      }
    }
  }

  private func row(
    _ section: SettingsSection, isSelected: Bool, @ViewBuilder label: () -> some View
  ) -> some View {
    Button {
      if !isSelected { store.send(.setSelection(section)) }
    } label: {
      label()
    }
    .buttonStyle(.plain)
    .id(section)
  }
}

/// The machine a remote repository is on.
private struct RepositoryHostLabel: View {
  @Environment(\.kitTheme) private var theme
  let repository: SettingsRepositorySummary

  var body: some View {
    if let host = repository.host {
      Text(host.alias).kitFont(.small).foregroundStyle(theme.text2).lineLimit(1)
    }
  }
}

private struct SettingsResultsList: View {
  @Environment(\.kitMetrics) private var metrics
  let groups: [SettingsSearch.Group]
  let words: [String]
  let highlighted: SettingsSearch.Result.ID?
  let open: (SettingsSearch.Result) -> Void

  var body: some View {
    ForEach(groups) { group in
      heading(of: group.place)
      ForEach(group.results) { result in
        Button {
          open(result)
        } label: {
          KitRow(
            .styled(title(of: result)), height: metrics.settingsSidebarRow, isSelected: result.id == highlighted
          ) {
            if let key = result.key { KitKeyHint(key) }
          }
        }
        .buttonStyle(.plain)
        .help(result.title)
        .id(result.id)
      }
    }
  }

  @ViewBuilder private func heading(of place: SettingsSearch.Place) -> some View {
    switch place {
    case .pages: KitHeading("Pages")
    case .page(let page): heading(page.title, mark: .icon(page.icon))
    case .repository(let repository): heading(repository.name, mark: .stripe(repository.color))
    case .repositories: KitHeading("Repositories")
    }
  }

  private func heading(_ title: String, mark: KitMark) -> some View {
    HStack(alignment: .bottom, spacing: 0) {
      KitMarkView(mark).padding(.leading, metrics.space2).padding(.bottom, metrics.space1)
      KitHeading(title)
    }
  }

  /// What he typed is bold where the title has it.
  private func title(of result: SettingsSearch.Result) -> AttributedString {
    var title = AttributedString(result.title)
    for word in words {
      guard let range = title.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
      title[range].inlinePresentationIntent = .stronglyEmphasized
    }
    return title
  }
}

/// The title of the page. For a repository also where it is and the way to its other page.
private struct SettingsHeaderView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @Environment(\.openWindow) private var openWindow
  let store: StoreOf<SettingsFeature>
  let repositoriesStore: StoreOf<RepositoriesFeature>
  let selection: SettingsSection
  /// The new name while it is typed.
  @State private var name: String?
  @FocusState private var isNameFocused: Bool

  var body: some View {
    if let repository = store.repositorySummaries.first(where: { $0.id == selection.repositoryID }) {
      VStack(alignment: .leading, spacing: metrics.space3) {
        HStack(spacing: metrics.space2) {
          KitStripe(repository.color)
          VStack(alignment: .leading, spacing: 0) {
            if name != nil {
              nameField(repository)
            } else {
              Text(repository.name).kitFont(.page).accessibilityAddTraits(.isHeader)
            }
            Text(Self.place(of: repository)).kitFont(.small).foregroundStyle(theme.text2)
          }
          .lineLimit(1)
          Spacer(minLength: 0)
          actions(repository)
        }
        if repository.isGitRepository {
          KitSegmented(
            "Page", selection: Binding(get: { selection }, set: { store.send(.setSelection($0)) }),
            options: [.repository(repository.id), .repositoryScripts(repository.id)], title: \.title)
        }
      }
      .onChange(of: repository.id) { name = nil }
    } else {
      Text(selection.title).kitFont(.page).lineLimit(1).accessibilityAddTraits(.isHeader)
    }
  }

  private func nameField(_ repository: SettingsRepositorySummary) -> some View {
    KitTextField("Name", text: Binding(get: { name ?? "" }, set: { name = $0 }))
      .frame(width: metrics.scaled(240))
      .focused($isNameFocused)
      .onAppear { isNameFocused = true }
      .onSubmit {
        let id = RepositoryID(repository.id)
        let row = folderRow(repository)
        repositoriesStore.send(.commitRename(name ?? "", for: row.map { .worktree($0, id) } ?? .repository(id)))
        name = nil
      }
      .onExitCommand { name = nil }
      .onChange(of: isNameFocused) { if !isNameFocused { name = nil } }
  }

  @ViewBuilder private func actions(_ repository: SettingsRepositorySummary) -> some View {
    let id = RepositoryID(repository.id)
    if repository.host != nil {
      KitButton("Edit Connection…", help: "Edit the SSH server, port, user, or path") {
        // The form is a sheet of the main window.
        openWindow(id: WindowID.main)
        NSApplication.shared.surfaceMainWindow()
        repositoriesStore.send(.requestEditRemoteRepository(id))
      }
    }
    KitToolMenu(.more, label: "Rename, colour") {
      Button {
        name = repository.name
      } label: {
        Label("Rename…", kitIcon: .edit)
      }
      SidebarColourMenu(current: repository.color, store: repositoriesStore) {
        folderRow(repository).map {
          SidebarColourTarget(worktrees: [.init(worktreeID: $0, repositoryID: id)])
        } ?? SidebarColourTarget(repositoryID: id)
      }
    }
  }

  /// The row that carries name and colour of a folder without Git, as in the sidebar.
  private func folderRow(_ repository: SettingsRepositorySummary) -> Worktree.ID? {
    guard !repository.isGitRepository else { return nil }
    return repositoriesStore.state.repositories[id: RepositoryID(repository.id)]?.folderRowID
  }

  private static func place(of repository: SettingsRepositorySummary) -> String {
    let path = repository.rootURL.path(percentEncoded: false)
    guard let host = repository.host else { return (path as NSString).abbreviatingWithTildeInPath }
    return "\(host.displayAuthority), \(path)"
  }
}

private struct SettingsDetailView: View {
  let selection: SettingsSection
  let settingsStore: StoreOf<SettingsFeature>
  let shortcuts: ShortcutList
  @Environment(GhosttyShortcutManager.self) private var ghosttyShortcuts: GhosttyShortcutManager?

  var body: some View {
    switch selection {
    case .general:
      AppearanceSettingsView(store: settingsStore)
    case .terminal:
      TerminalSettingsView(
        store: settingsStore,
        standardConfigPath: GhosttyRuntime.standardConfigFilePath,
        reloadTerminalConfig: { ghosttyShortcuts?.reloadConfig() }
      )
    case .notifications:
      NotificationsSettingsView(store: settingsStore)
    case .worktree:
      WorktreeSettingsView(store: settingsStore)
    case .developer:
      AgentsSettingsView(store: settingsStore)
    case .shortcuts:
      KeyboardShortcutsSettingsView(store: settingsStore, shortcuts: shortcuts)
    case .forges:
      ForgesSettingsView(store: settingsStore)
    case .scripts:
      GlobalScriptsSettingsView(store: settingsStore)
    case .repository(let id):
      if let store = settingsStore.scope(state: \.repositorySettings, action: \.repositorySettings) {
        RepositorySettingsView(store: store, settings: settingsStore).id(id)
      }
    case .repositoryScripts(let id):
      if let store = settingsStore.scope(state: \.repositorySettings, action: \.repositorySettings) {
        RepositoryScriptsSettingsView(store: store, settings: settingsStore).id(id)
      }
    }
  }
}
