import Sharing
import SupacodeSettingsShared
import SwiftUI

/// Everything about splits. A pane in its own window switches all of it off but the way back.
struct PaneCommands: Commands {
  @Shared(.settingsFile) private var settingsFile
  @FocusedValue(\.splitTerminalAction) private var splitTerminalAction
  @FocusedValue(\.focusSplitAction) private var focusSplitAction
  @FocusedValue(\.toggleSplitZoomAction) private var toggleSplitZoomAction
  @FocusedValue(\.equalizeSplitsAction) private var equalizeSplitsAction
  @FocusedValue(\.toggleWindowModeAction) private var toggleWindowModeAction

  var body: some Commands {
    let overrides = settingsFile.global.shortcutOverrides
    let zoom = AppShortcuts.toggleSplitZoom.effective(from: overrides)
    let equalize = AppShortcuts.equalizeSplits.effective(from: overrides)
    let windowMode = AppShortcuts.toggleWindowMode.effective(from: overrides)
    // Only a pane's own window names its pane in the token.
    let isPaneWindow = toggleWindowModeAction?.token != nil
    CommandMenu("Pane") {
      ForEach(TerminalSplitMenuDirection.allCases, id: \.self) { direction in
        let shortcut = direction.appShortcut.effective(from: overrides)
        Button(direction.title) { splitTerminalAction?(direction) }
          .appKeyboardShortcut(shortcut)
          .help("\(direction.title) (\(shortcut?.display ?? "none"))")
          .disabled(splitTerminalAction?.isEnabled != true)
      }
      Divider()
      ForEach(TerminalSplitMenuDirection.allCases, id: \.self) { direction in
        let shortcut = direction.focusAppShortcut.effective(from: overrides)
        Button(direction.focusMenuBarTitle) { focusSplitAction?(direction) }
          .appKeyboardShortcut(shortcut)
          .help("\(direction.focusMenuBarTitle) (\(shortcut?.display ?? "none"))")
          .disabled(focusSplitAction?.isEnabled != true)
      }
      Divider()
      Button("Zoom Pane") { toggleSplitZoomAction?() }
        .appKeyboardShortcut(zoom)
        .help("Show only this pane, or all again (\(zoom?.display ?? "none"))")
        .disabled(toggleSplitZoomAction?.isEnabled != true)
      Button("Make Panes Equal") { equalizeSplitsAction?() }
        .appKeyboardShortcut(equalize)
        .help("Give every pane the same room (\(equalize?.display ?? "none"))")
        .disabled(equalizeSplitsAction?.isEnabled != true)
      Divider()
      Button(isPaneWindow ? "Return to Main Window" : "Move to New Window") { toggleWindowModeAction?() }
        .appKeyboardShortcut(windowMode)
        .help("Move the pane to its own window, or back (\(windowMode?.display ?? "none"))")
        .disabled(toggleWindowModeAction?.isEnabled != true)
    }
  }
}

private struct SplitTerminalActionKey: FocusedValueKey {
  typealias Value = FocusedAction<TerminalSplitMenuDirection>
}

extension FocusedValues {
  var splitTerminalAction: FocusedAction<TerminalSplitMenuDirection>? {
    get { self[SplitTerminalActionKey.self] }
    set { self[SplitTerminalActionKey.self] = newValue }
  }
}

private struct ToggleWindowModeActionKey: FocusedValueKey {
  typealias Value = FocusedAction<Void>
}

private struct ToggleSplitZoomActionKey: FocusedValueKey {
  typealias Value = FocusedAction<Void>
}

private struct EqualizeSplitsActionKey: FocusedValueKey {
  typealias Value = FocusedAction<Void>
}

private struct FocusSplitActionKey: FocusedValueKey {
  typealias Value = FocusedAction<TerminalSplitMenuDirection>
}

extension FocusedValues {
  var toggleWindowModeAction: FocusedAction<Void>? {
    get { self[ToggleWindowModeActionKey.self] }
    set { self[ToggleWindowModeActionKey.self] = newValue }
  }

  var toggleSplitZoomAction: FocusedAction<Void>? {
    get { self[ToggleSplitZoomActionKey.self] }
    set { self[ToggleSplitZoomActionKey.self] = newValue }
  }

  var equalizeSplitsAction: FocusedAction<Void>? {
    get { self[EqualizeSplitsActionKey.self] }
    set { self[EqualizeSplitsActionKey.self] = newValue }
  }

  var focusSplitAction: FocusedAction<TerminalSplitMenuDirection>? {
    get { self[FocusSplitActionKey.self] }
    set { self[FocusSplitActionKey.self] = newValue }
  }
}
