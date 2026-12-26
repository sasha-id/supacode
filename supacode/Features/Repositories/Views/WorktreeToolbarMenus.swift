import ComposableArchitecture
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// What the right part of the toolbar needs to know of the selected worktree.
struct ToolbarTools: Equatable {
  let worktreeID: Worktree.ID
  /// Or the folder's name.
  let repositoryName: String
  let isFolder: Bool
  let isRemote: Bool
  /// False while it is created or deleted, and when its folder is missing.
  let isActive: Bool
  let pullRequestNumber: Int?
  let runningScripts: IdentifiedArrayOf<SidebarItemFeature.State.RunningScript>
  /// The pane that is open.
  let pane: WorktreeInspectorPane?
}

/// Changes, what needs you, Run and Files; in a narrow window all but the numbers in one menu.
struct WorktreeToolbarTrailingView: View {
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<AppFeature>
  let repositoriesStore: StoreOf<RepositoriesFeature>
  let tools: ToolbarTools
  let room: ToolbarRoom

  var body: some View {
    let fit = room.fit ?? .narrowest
    HStack(spacing: metrics.scaled(10)) {
      if fit.showsButtons {
        ToolbarChangesButton(
          repositoriesStore: repositoriesStore, worktreeID: tools.worktreeID,
          pullRequestNumber: tools.pullRequestNumber, showsLineCounts: fit.showsLineCounts, isOn: tools.pane == .git)
      }
      ToolbarAttentionButton(repositoriesStore: repositoriesStore)
      if !fit.showsButtons, tools.isActive || !tools.isFolder {
        ToolbarMoreMenu(store: store, repositoriesStore: repositoriesStore, tools: tools)
      } else if fit.showsButtons, tools.isActive {
        ToolbarRunButton(store: store, tools: tools)
        ToolbarFilesButton(isOn: tools.pane == .files, isRemote: tools.isRemote) {
          repositoriesStore.send(.toggleInspectorPane(.files))
        }
      }
    }
  }
}

extension ToolbarScripts {
  /// Read in the body of the view that shows them, so a changed script redraws only that.
  init(store: StoreOf<AppFeature>, tools: ToolbarTools) {
    self.init(
      running: tools.runningScripts, repository: store.hasLoadedRepoScripts ? store.repoScripts : nil,
      global: store.globalScripts)
  }
}

extension ToolbarScripts.Button {
  /// Does what the button said when it was drawn. False when it is the list that has to open.
  @MainActor
  fileprivate func act(on store: StoreOf<AppFeature>) -> Bool {
    switch self {
    // Without a script this opens the settings to add one.
    case .setUp: store.send(.runScript)
    case .run(let script): store.send(.runNamedScript(script))
    case .stop(let script): store.send(.stopScript(script.id))
    case .list: return false
    }
    return true
  }
}

/// A play mark at rest, else the name of what runs; the arrow opens the list.
private struct ToolbarRunButton: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<AppFeature>
  let tools: ToolbarTools
  @State private var showsList = false
  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    let button = ToolbarScripts(store: store, tools: tools).button
    Group {
      if button == .setUp {
        KitButton(button.title, kind: .plain, icon: .run) { _ = button.act(on: store) }
      } else {
        HStack(spacing: 0) {
          Button {
            showsList = !button.act(on: store)
          } label: {
            label(button)
          }
          .buttonStyle(KitChipButtonStyle())
          .help(button.title + (key(button).map { " (\($0))" } ?? ""))
          .accessibilityLabel(button.title)
          Button {
            showsList = true
          } label: {
            KitIcon(.down, size: 11).padding(.horizontal, -metrics.scaled(4))
          }
          .buttonStyle(KitChipButtonStyle())
          .help("Scripts")
          .accessibilityLabel("Scripts")
        }
        .background(showsList ? theme.selected : .clear, in: .rect(cornerRadius: KitMetrics.controlRadius))
      }
    }
    .fixedSize()
    .modifier(ToolbarScriptPopover(isPresented: $showsList, store: store, tools: tools))
  }

  @ViewBuilder private func label(_ button: ToolbarScripts.Button) -> some View {
    switch button {
    case .setUp, .run, .list(running: 0):
      KitIcon(.run)
    case .stop(let script):
      KitIcon(.stop)
      Text(ToolbarScripts.short(script.title)).foregroundStyle(theme.text)
    case .list(let running):
      KitIcon(.terminal)
      Text("\(running) running").foregroundStyle(theme.text)
    }
  }

  private func key(_ button: ToolbarScripts.Button) -> String? {
    let overrides = settingsFile.global.shortcutOverrides
    return switch button {
    case .run: AppShortcuts.runScript.effective(from: overrides)?.display
    case .stop: AppShortcuts.stopRunScript.effective(from: overrides)?.display
    case .setUp, .list: nil
    }
  }
}

/// Pull request, Run and Files of a narrow toolbar.
private struct ToolbarMoreMenu: View {
  let store: StoreOf<AppFeature>
  let repositoriesStore: StoreOf<RepositoriesFeature>
  let tools: ToolbarTools
  @State private var showsList = false
  @Shared(.settingsFile) private var settingsFile

  /// What the entries say and which are on.
  private struct Identity: Hashable {
    let isActive: Bool
    let isFolder: Bool
    let isRemote: Bool
    let pullRequestNumber: Int?
    let pane: WorktreeInspectorPane?
    let run: String
    /// The script the entry runs or stops: another repository's has the same title.
    let scriptID: UUID?
  }

  var body: some View {
    let scripts = ToolbarScripts(store: store, tools: tools)
    let overrides = settingsFile.global.shortcutOverrides
    Menu {
      if !tools.isFolder {
        Button {
          repositoriesStore.send(.toggleInspectorPane(.git))
        } label: {
          Label(tools.pullRequestNumber.map { "Pull Request #\($0)" } ?? "Pull Request", kitIcon: .pull)
        }
        .appKeyboardShortcut(AppShortcuts.togglePullRequestInspector.effective(from: overrides))
      }
      if tools.isActive {
        runItem(scripts.button)
        Button {
          repositoriesStore.send(.toggleInspectorPane(.files))
        } label: {
          Label("Files", kitIcon: .files)
        }
        .appKeyboardShortcut(AppShortcuts.toggleFilesInspector.effective(from: overrides))
        .disabled(tools.isRemote && tools.pane != .files)
        .help(tools.isRemote ? ToolbarFilesButton.remoteReason : "Files")
      }
    } label: {
      KitIcon(.more)
    }
    .menuStyle(.button)
    .menuIndicator(.hidden)
    .buttonStyle(KitChipButtonStyle())
    .fixedSize()
    .help("Run, Files and pull request")
    .accessibilityLabel("Run, Files and pull request")
    // AppKit keeps the menu, and with it old names and items that are off, until the view is a new one.
    .id(
      Identity(
        isActive: tools.isActive, isFolder: tools.isFolder, isRemote: tools.isRemote,
        pullRequestNumber: tools.pullRequestNumber, pane: tools.pane, run: scripts.button.title,
        scriptID: scripts.button.scriptID)
    )
    .transaction { $0.animation = nil }
    .modifier(ToolbarScriptPopover(isPresented: $showsList, store: store, tools: tools))
  }

  private func runItem(_ button: ToolbarScripts.Button) -> some View {
    let overrides = settingsFile.global.shortcutOverrides
    let item: (shortcut: AppShortcut?, icon: KitIcon.Name) =
      switch button {
      case .setUp: (nil, .run)
      case .run: (AppShortcuts.runScript.effective(from: overrides), .run)
      case .stop: (AppShortcuts.stopRunScript.effective(from: overrides), .stop)
      case .list: (nil, .terminal)
      }
    return Button {
      showsList = !button.act(on: store)
    } label: {
      Label(button.title, kitIcon: item.icon)
    }
    .appKeyboardShortcut(item.shortcut)
  }
}

private struct ToolbarScriptPopover: ViewModifier {
  @Binding var isPresented: Bool
  let store: StoreOf<AppFeature>
  let tools: ToolbarTools

  func body(content: Content) -> some View {
    content
      .popover(isPresented: $isPresented, arrowEdge: .bottom) {
        ToolbarScriptList(store: store, tools: tools) { isPresented = false }
      }
      // The list of another worktree must not take its place under the pointer.
      .onChange(of: tools.worktreeID) { isPresented = false }
  }
}

/// What runs, then what can be run. Exists only while it is open.
private struct ToolbarScriptList: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<AppFeature>
  let tools: ToolbarTools
  let onClose: () -> Void
  @State private var highlighted: ToolbarScripts.Entry?
  @FocusState private var isFocused: Bool
  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    let scripts = ToolbarScripts(store: store, tools: tools)
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if !scripts.running.isEmpty { running(scripts.running) }
        section(tools.repositoryName, scripts: scripts.repository)
        section("Every repository", scripts: scripts.everywhere)
        KitMenuRow("Edit Scripts…", mark: .icon(.edit), isHighlighted: highlighted == .edit) { choose(.edit) }
      }
      .padding(metrics.space1)
    }
    .scrollBounceBehavior(.basedOnSize)
    .frame(maxHeight: metrics.scaled(520))
    .fixedSize(horizontal: false, vertical: true)
    .frame(width: metrics.scaled(264))
    .background(theme.raised)
    .focusable()
    .focusEffectDisabled()
    .focused($isFocused)
    .task { isFocused = true }
    .onKeyPress(.downArrow) { move(in: scripts, by: 1) }
    .onKeyPress(.upArrow) { move(in: scripts, by: -1) }
    .onKeyPress(.escape) {
      onClose()
      return .handled
    }
    .onKeyPress(.return) {
      // It may have ended or gone meanwhile.
      guard let highlighted, scripts.entries.contains(highlighted) else { return .handled }
      choose(highlighted)
      return .handled
    }
  }

  @ViewBuilder private func running(_ running: [ToolbarScripts.Running]) -> some View {
    KitMenuHeading("Running")
    ForEach(running) { script in
      KitMenuRow(script.title, mark: .status(.working), isHighlighted: highlighted == .stop(script.id)) {
        choose(.stop(script.id))
      } end: {
        if let startedAt = script.startedAt { ToolbarScriptAge(since: startedAt) }
        KitIcon(.stop, size: 12)
      }
      .help("Stop \(script.title)")
      .accessibilityLabel("Stop \(script.title)")
    }
    if running.count > 1 {
      KitMenuRow(
        "Stop All", mark: .icon(.stop),
        key: AppShortcuts.stopRunScript.effective(from: settingsFile.global.shortcutOverrides)?.display,
        isHighlighted: highlighted == .stopAll
      ) { choose(.stopAll) }
    }
    KitMenuDivider()
  }

  @ViewBuilder private func section(_ title: String, scripts: [ScriptDefinition]) -> some View {
    if !scripts.isEmpty {
      KitMenuHeading(title)
      ForEach(scripts) { script in
        KitMenuRow(
          script.hasCommand ? script.displayName : "\(script.displayName) (no command yet)", mark: .icon(.run),
          isHighlighted: highlighted == .run(script.id)
        ) { choose(.run(script.id)) }
        .disabled(!script.hasCommand)
      }
      KitMenuDivider()
    }
  }

  private func move(in scripts: ToolbarScripts, by step: Int) -> KeyPress.Result {
    highlighted = scripts.entry(after: highlighted, by: step)
    return .handled
  }

  private func choose(_ entry: ToolbarScripts.Entry) {
    switch entry {
    case .stop(let id): store.send(.stopScript(id))
    case .stopAll: store.send(.stopRunScripts)
    case .run(let id):
      if let script = store.state.resolveScript(id: id) { store.send(.runNamedScript(script)) }
    case .edit: store.send(.manageRepositoryScripts)
    }
    onClose()
  }
}

private struct ToolbarScriptAge: View {
  let since: Date

  var body: some View {
    TimelineView(.periodic(from: since, by: 1)) { context in
      Text(ToolbarScripts.age(since: since, now: context.date)).kitFont(.mono)
    }
  }
}
