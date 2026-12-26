import ComposableArchitecture
import Sharing
import SupacodeSettingsShared
import SwiftUI

struct TerminalCommands: Commands {
  @Shared(.settingsFile) private var settingsFile
  @FocusedValue(\.newTerminalAction) private var newTerminalAction
  @FocusedValue(\.renameTabAction) private var renameTabAction
  @FocusedValue(\.startSearchAction) private var startSearchAction
  @FocusedValue(\.searchSelectionAction) private var searchSelectionAction
  @FocusedValue(\.navigateSearchNextAction) private var navigateSearchNextAction
  @FocusedValue(\.navigateSearchPreviousAction) private var navigateSearchPreviousAction

  var body: some Commands {
    let overrides = settingsFile.global.shortcutOverrides
    let renameTab = AppShortcuts.renameTab.effective(from: overrides)
    CommandGroup(after: .newItem) {
      Divider()
      Button("New Terminal Tab") {
        newTerminalAction?()
      }
      .appKeyboardShortcut(AppShortcuts.newTerminalTab.effective(from: overrides))
      .disabled(newTerminalAction?.isEnabled != true)

      Button("Rename Tab") {
        renameTabAction?()
      }
      .appKeyboardShortcut(renameTab)
      .disabled(renameTabAction?.isEnabled != true)
      .help("Rename Tab (\(renameTab?.display ?? "none"))")
    }
    CommandGroup(after: .textEditing) {
      Menu {
        Button("Find...") {
          startSearchAction?()
        }
        .appKeyboardShortcut(AppShortcuts.startSearch.effective(from: overrides))
        .disabled(startSearchAction?.isEnabled != true)

        Button("Find Next") {
          navigateSearchNextAction?()
        }
        .appKeyboardShortcut(AppShortcuts.findNext.effective(from: overrides))
        .disabled(navigateSearchNextAction?.isEnabled != true)

        Button("Find Previous") {
          navigateSearchPreviousAction?()
        }
        .appKeyboardShortcut(AppShortcuts.findPrevious.effective(from: overrides))
        .disabled(navigateSearchPreviousAction?.isEnabled != true)

        Divider()

        Button("Use Selection for Find") {
          searchSelectionAction?()
        }
        .appKeyboardShortcut(AppShortcuts.useSelectionForFind.effective(from: overrides))
        .disabled(searchSelectionAction?.isEnabled != true)
      } label: {
        Label("Find", systemImage: "text.page.badge.magnifyingglass")
      }
    }
  }
}

/// Static ⌘1..⌘9 submenu switching the selected worktree's terminal tab. Uses
/// the store (not a `FocusedAction`) so the menu key-equivalent fires regardless
/// of which pane holds first responder; out-of-range tabs clamp in the reducer.
struct TerminalTabSelectionCommands: Commands {
  @Bindable var store: StoreOf<AppFeature>
  @Shared(.settingsFile) private var settingsFile

  var body: some Commands {
    CommandGroup(after: .newItem) {
      Menu("Select Tab") {
        TerminalTabSelectionItems(store: store, overrides: settingsFile.global.shortcutOverrides)
      }
    }
  }
}

private struct TerminalTabSelectionItems: View {
  let store: StoreOf<AppFeature>
  let overrides: [AppShortcutID: AppShortcutOverride]

  var body: some View {
    ForEach(0..<AppShortcuts.tabSelection.count, id: \.self) { index in
      let shortcut = AppShortcuts.tabSelection[index].effective(from: overrides)
      Button("Select Tab \(index + 1)") {
        store.send(.selectTerminalTabAtIndex(index + 1))
      }
      .appKeyboardShortcut(shortcut)
      .help("Select Tab \(index + 1) (\(shortcut?.display ?? "no shortcut"))")
    }
    Divider()
    RelativeTabSelectionButton(
      title: "Select Previous Tab", shortcut: AppShortcuts.selectPreviousTab, overrides: overrides
    ) {
      store.send(.selectPreviousTerminalTab)
    }
    RelativeTabSelectionButton(
      title: "Select Next Tab", shortcut: AppShortcuts.selectNextTab, overrides: overrides
    ) {
      store.send(.selectNextTerminalTab)
    }
  }
}

private struct RelativeTabSelectionButton: View {
  let title: String
  let shortcut: AppShortcut
  let overrides: [AppShortcutID: AppShortcutOverride]
  let action: () -> Void

  var body: some View {
    let effective = shortcut.effective(from: overrides)
    Button(title) {
      // Holding the chord would otherwise cycle past the intended tab.
      guard NSApp.currentEvent?.isAutoRepeatKeyDown != true else { return }
      action()
    }
    .appKeyboardShortcut(effective)
    .help("\(title) (\(effective?.display ?? "no shortcut"))")
  }
}

private struct NewTerminalActionKey: FocusedValueKey {
  typealias Value = FocusedAction<Void>
}

extension FocusedValues {
  var newTerminalAction: FocusedAction<Void>? {
    get { self[NewTerminalActionKey.self] }
    set { self[NewTerminalActionKey.self] = newValue }
  }
}

private struct RenameTabActionKey: FocusedValueKey {
  typealias Value = FocusedAction<Void>
}

extension FocusedValues {
  var renameTabAction: FocusedAction<Void>? {
    get { self[RenameTabActionKey.self] }
    set { self[RenameTabActionKey.self] = newValue }
  }
}

private struct CloseSurfaceActionKey: FocusedValueKey {
  typealias Value = FocusedAction<Void>
}

extension FocusedValues {
  var closeSurfaceAction: FocusedAction<Void>? {
    get { self[CloseSurfaceActionKey.self] }
    set { self[CloseSurfaceActionKey.self] = newValue }
  }
}

private struct CloseTabActionKey: FocusedValueKey {
  typealias Value = FocusedAction<Void>
}

extension FocusedValues {
  var closeTabAction: FocusedAction<Void>? {
    get { self[CloseTabActionKey.self] }
    set { self[CloseTabActionKey.self] = newValue }
  }
}

private struct StartSearchActionKey: FocusedValueKey {
  typealias Value = FocusedAction<Void>
}

extension FocusedValues {
  var startSearchAction: FocusedAction<Void>? {
    get { self[StartSearchActionKey.self] }
    set { self[StartSearchActionKey.self] = newValue }
  }
}

private struct SearchSelectionActionKey: FocusedValueKey {
  typealias Value = FocusedAction<Void>
}

extension FocusedValues {
  var searchSelectionAction: FocusedAction<Void>? {
    get { self[SearchSelectionActionKey.self] }
    set { self[SearchSelectionActionKey.self] = newValue }
  }
}

private struct NavigateSearchNextActionKey: FocusedValueKey {
  typealias Value = FocusedAction<Void>
}

extension FocusedValues {
  var navigateSearchNextAction: FocusedAction<Void>? {
    get { self[NavigateSearchNextActionKey.self] }
    set { self[NavigateSearchNextActionKey.self] = newValue }
  }
}

private struct NavigateSearchPreviousActionKey: FocusedValueKey {
  typealias Value = FocusedAction<Void>
}

extension FocusedValues {
  var navigateSearchPreviousAction: FocusedAction<Void>? {
    get { self[NavigateSearchPreviousActionKey.self] }
    set { self[NavigateSearchPreviousActionKey.self] = newValue }
  }
}
