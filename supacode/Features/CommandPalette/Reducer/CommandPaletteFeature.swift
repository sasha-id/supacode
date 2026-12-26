import ComposableArchitecture
import Foundation
import Sharing
import SupacodeSettingsShared

@Reducer
struct CommandPaletteFeature {
  /// Two narrow surfaces sharing one palette UI. `.commands` is the full
  /// command palette (see `CommandPalette`);
  /// `.worktreeSwitcher` shows only worktrees (see `WorktreeSwitcher`). Mode lives in State so the
  /// items builder, the view, and the dismiss handler all read the same
  /// source of truth.
  enum PaletteMode: Equatable, Sendable {
    case commands
    case worktreeSwitcher
  }

  /// What the open panel shows of the app's live state.
  enum PanelContent: Equatable {
    /// The terminal's own commands; the rest is in `State.commands`.
    case commands([GhosttyCommand])
    /// The state of every worktree; the rows themselves are in `State.switcher`.
    case worktrees([Worktree.ID: ActivityState])
  }

  @ObservableState
  struct State: Equatable {
    var isPresented = false
    var mode: PaletteMode = .commands
    var query = ""
    var selectedIndex: Int?
    var recencyByItemID: [CommandPaletteItem.ID: TimeInterval] = [:]
    /// Filled by `AppFeature` when the panel opens in their mode.
    var commands = CommandPalette()
    var switcher = WorktreeSwitcher()
    /// Goes up when the notifications are asked for: the window may have to open its sidebar.
    var notificationsRequests = 0
    /// Counts up when the chosen settings page is already open, to bring its window to the front.
    var settingsRequests = 0
  }

  enum SelectionMove: Equatable {
    case upSelection
    case downSelection
  }

  enum Action: BindableAction, Equatable {
    case binding(BindingAction<State>)
    case setPresented(Bool)
    /// The one transition behind every palette shortcut: opens in `mode` when
    /// closed, switches surface when open in another mode, and closes when open
    /// in the same mode. Wired to the Cmd+P / Cmd+Shift+P menu items in
    /// `supacodeApp.swift` and to the palette panel's key monitor.
    case togglePresentInMode(PaletteMode)
    case terminalCommandsLoaded([GhosttyCommand])
    /// The selected command, or the one clicked on; what is listed now decides, not what a view last drew.
    case activateSelectedCommand
    case activateCommand(CommandPaletteItem.ID)
    /// The place in the switcher's list; the one after the last match is the new worktree.
    case activateSwitcherRow(Int)
    case moveSelection(SelectionMove)
    case pruneRecency([CommandPaletteItem.ID])
    case delegate(Delegate)
  }

  @CasePathable
  enum Delegate: Equatable {
    case selectWorktree(Worktree.ID)
    case newWorktreeNamed(String)
    /// With the worktree the command was listed for; `nil` when it is not about one.
    case run(CommandPaletteItem.Kind, seenIn: Worktree.ID? = nil)
    /// Palette closed without the user activating an item (Esc, outside
    /// tap, programmatic dismiss). AppFeature uses this to refocus the
    /// current worktree's terminal, the "terminal is the default
    /// focus" invariant.
    case dismissedWithoutSelection
  }

  @Dependency(\.date.now) private var now

  var body: some Reducer<State, Action> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .binding(\.query):
        switch state.mode {
        case .commands: state.commands.search(state.query)
        case .worktreeSwitcher: state.switcher.search(state.query)
        }
        state.selectedIndex = state.firstChoice
        return .none

      case .binding:
        return .none

      case .setPresented(let isPresented):
        let wasPresented = state.isPresented
        state.isPresented = isPresented
        if !isPresented { state.resetForDismiss() }
        if wasPresented, !isPresented {
          return .send(.delegate(.dismissedWithoutSelection))
        }
        return .none

      case .togglePresentInMode(let mode):
        // Re-pressing the shortcut that opened the palette closes it. Route through
        // `setPresented(false)` so the dismiss delegate refocuses the terminal.
        guard !state.isPresented || state.mode != mode else {
          return .send(.setPresented(false))
        }
        // Switching surfaces keeps the panel key, so no dismiss delegate here. The
        // query is dropped because the two modes filter disjoint item sets.
        state.isPresented = true
        state.mode = mode
        if mode == .commands {
          loadRecency(into: &state)
          state.commands.open(recency: state.recencyByItemID)
        }
        state.query = ""
        state.selectedIndex = state.firstChoice
        return .none

      case .terminalCommandsLoaded(let commands):
        state.commands.add(commands)
        guard !state.query.isEmpty else { return .none }
        state.commands.search(state.query)
        state.selectedIndex = state.firstChoice
        return .none

      case .activateSelectedCommand:
        let rows = state.commands.rows
        guard let index = state.selectedIndex, rows.indices.contains(index) else { return .none }
        return activate(rows[index].item, state: &state)

      case .activateCommand(let id):
        guard let row = state.commands.rows.first(where: { $0.id == id }) else { return .none }
        return activate(row.item, state: &state)

      case .activateSwitcherRow(let index):
        let matches = state.switcher.matches
        let delegate: Delegate
        if matches.indices.contains(index) {
          delegate = .selectWorktree(matches[index].id)
        } else if index == matches.count, let name = state.switcher.newWorktreeName {
          delegate = .newWorktreeNamed(name)
        } else {
          return .none
        }
        state.isPresented = false
        state.resetForDismiss()
        return .send(.delegate(delegate))

      case .moveSelection(let direction):
        let count = state.rowCount
        guard count > 0 else {
          state.selectedIndex = nil
          return .none
        }
        switch direction {
        case .upSelection:
          state.selectedIndex = ((state.selectedIndex ?? count) + count - 1) % count
        case .downSelection:
          state.selectedIndex = ((state.selectedIndex ?? -1) + 1) % count
        }
        return .none

      case .pruneRecency(let ids):
        let idSet = Set(ids)
        let pruned = state.recencyByItemID.filter { idSet.contains($0.key) }
        guard pruned != state.recencyByItemID else { return .none }
        state.recencyByItemID = pruned
        saveRecency(pruned)
        return .none

      case .delegate:
        return .none
      }
    }
  }

  private func activate(_ item: CommandPaletteItem, state: inout State) -> Effect<Action> {
    let worktreeID = item.isAboutApp ? nil : state.commands.worktreeID
    state.isPresented = false
    state.resetForDismiss()
    if item.care <= .remembered {
      state.recencyByItemID[item.id] = now.timeIntervalSince1970
      saveRecency(state.recencyByItemID)
    }
    // No `.dismissedWithoutSelection` here: every activation delegate
    // resolves to a destination that owns its own focus transition.
    return .send(.delegate(.run(item.kind, seenIn: worktreeID)))
  }

  /// The live part of the panel, for the mode in `State.mode`. Called again
  /// whenever what it reads changes, so each mode reads only its own.
  static func items(
    in mode: PaletteMode, from repositories: RepositoriesFeature.State, ghosttyCommands: [GhosttyCommand] = []
  ) -> PanelContent {
    switch mode {
    case .commands: .commands(ghosttyCommands)
    case .worktreeSwitcher: .worktrees(WorktreeSwitcher.activities(in: repositories))
    }
  }
}

extension CommandPaletteFeature.State {
  /// The rows to move over, and the one chosen at the start.
  fileprivate var rowCount: Int { mode == .commands ? commands.rows.count : switcher.count }
  fileprivate var firstChoice: Int? {
    mode == .commands ? commands.firstChoice : switcher.count == 0 ? nil : 0
  }

  /// Resets to the closed-palette invariant: no query, no selection, no rows, back to
  /// `.commands`. Callers own the `isPresented` transition.
  mutating func resetForDismiss() {
    query = ""
    selectedIndex = nil
    commands = CommandPalette()
    switcher = WorktreeSwitcher()
    mode = .commands
  }
}

private func loadRecency(into state: inout CommandPaletteFeature.State) {
  @Shared(.appStorage("commandPaletteItemRecency")) var recency: [String: Double] = [:]
  state.recencyByItemID = recency
}

private func saveRecency(_ recencyByItemID: [CommandPaletteItem.ID: TimeInterval]) {
  @Shared(.appStorage("commandPaletteItemRecency")) var recency: [String: Double] = [:]
  $recency.withLock {
    $0 = recencyByItemID
  }
}
