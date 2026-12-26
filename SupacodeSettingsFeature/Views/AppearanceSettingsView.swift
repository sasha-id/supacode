import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

public struct AppearanceSettingsView: View {
  public static let searchEntries: [SettingsSearchEntry] = [
    entry("appearanceMode", "Appearance", ["theme", "light", "dark mode", "system", "colours", "colors"]),
    entry("chromeTextSize", "Text size", ["font", "bigger", "larger", "zoom", "accessibility"]),
    entry("animationsEnabled", "Animations", ["motion", "movement", "accessibility"]),
    entry("appVisibility", "Show Supacode in", ["dock", "menu bar", "icon", "hide"]),
    entry(
      "globalToggleVisibilityHotkey", "Show Supacode from any app", ["global hotkey", "shortcut", "keys", "toggle"]),
    entry("defaultEditorID", "Open worktrees with", ["editor", "app", "ide", "xcode", "vs code", "zed"]),
    entry("openFileScript", "Open files with", ["editor", "default app", "script", "click"]),
  ]

  private static func entry(_ id: String, _ title: String, _ words: [String]) -> SettingsSearchEntry {
    SettingsSearchEntry(id: id, title: title, words: words, section: .general)
  }

  @Bindable var store: StoreOf<SettingsFeature>

  public init(store: StoreOf<SettingsFeature>) {
    self.store = store
  }

  public var body: some View {
    SettingsPage {
      look
      app
      OpeningFilesSection(store: store)
    }
    .task { store.send(.readRepositorySettings) }
  }

  private var look: some View {
    KitSettingsSection("Look") {
      SettingsRow("Appearance", id: "appearanceMode") {
        KitSegmented(
          "Appearance", selection: $store.appearanceMode, options: AppearanceMode.allCases, title: \.title)
      }
      SettingsRow("Text size", id: "chromeTextSize") {
        KitSegmented(
          "Text size", selection: $store.chromeTextSize, options: ChromeTextSize.allCases, title: \.label)
      }
      SettingsSwitchRow(label: "Animations", id: "animationsEnabled", isOn: $store.animationsEnabled)
    }
  }

  private var app: some View {
    KitSettingsSection("App") {
      let hasNoDockIcon = store.appVisibility.hidesDockIcon
      SettingsRow(
        "Show Supacode in", id: "appVisibility",
        note: hasNoDockIcon ? "Without the Dock icon there is no number for agents that need you." : nil
      ) {
        KitSegmented(
          "Show Supacode in", selection: $store.appVisibility.sending(\.setAppVisibility),
          options: AppVisibility.allCases, title: \.title)
      }
      SettingsRow(
        "Show Supacode from any app", id: "globalToggleVisibilityHotkey",
        error: store.globalHotkeyRegistrationFailed ? "These keys do not work. Another app may already use them." : nil
      ) {
        GlobalHotkeyControl(store: store)
      }
    }
  }
}

/// Records here, because the Shortcuts page has no row for these keys.
private struct GlobalHotkeyControl: View {
  let store: StoreOf<SettingsFeature>
  @State private var isRecording = false

  var body: some View {
    let isSet = store.globalToggleVisibilityHotkey != nil
    KitKeyHint(store.globalToggleVisibilityHotkey?.displayString ?? "Not set")
    KitButton(
      "Change…", help: isSet ? "Record other keys, or right-click to remove them" : "Record the keys"
    ) { isRecording = true }
    .contextMenu {
      Button("Remove Keys") { store.send(.setGlobalToggleHotkey(nil)) }.disabled(!isSet)
    }
    .popover(isPresented: $isRecording) {
      HotkeyRecorderPopover(
        onRecorded: { store.send(.setGlobalToggleHotkey($0)) }, onCancelled: { isRecording = false },
        conflictChecker: conflictName)
    }
  }

  /// These keys work in every app, so they would also take a shortcut away from Supacode.
  private func conflictName(for override: AppShortcutOverride) -> String? {
    let display = override.displayString
    if AppShortcutOverride.allReservedDisplayStrings().contains(display) { return "the system" }
    return AppShortcuts.all.first {
      $0.effective(from: store.shortcutOverrides)?.display == display
    }?.displayName
  }
}

struct OpeningFilesSection: View {
  @Bindable var store: StoreOf<SettingsFeature>

  var body: some View {
    KitSettingsSection("Opening files") {
      let installed = store.installedOpenActions
      // The stored ID may name an app that is not installed now; it is kept for the day it is back.
      let selection = $store.defaultEditorID
      let shown = Binding(
        get: { OpenWorktreeAction.normalizedDefaultEditorID(selection.wrappedValue, installed: installed) },
        set: { selection.wrappedValue = $0 })
      SettingsRow("Open worktrees with", id: "defaultEditorID") {
        RepositoriesDifferView(
          label: "Open worktrees with",
          rows: Self.repositories(in: store.state)
        ) { store.send(.setSelection($0)) }
        KitPicker(
          "Open worktrees with", selection: shown,
          options: [OpenWorktreeAction.automaticSettingsID] + installed.map(\.settingsID)
        ) { Self.title(of: $0, installed: installed) }
      }
      SettingsRow(
        "Open files with", id: "openFileScript", note: "For files you click in the file tree."
      ) {
        let isDefault = store.openFileScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        KitPopup("Open files with", value: isDefault ? "Default app" : "Your script") {
          Button(isDefault ? "Use a Script…" : "Edit Script…") { store.send(.setSelection(.scripts)) }
        }
      }
    }
  }

  static func repositories(in state: SettingsFeature.State) -> [RepositoriesDifferView.Row] {
    let installed = state.installedOpenActions
    return RepositoriesDifferView.rows(
      state.repositorySummaries, settings: state.repositorySettingsByID,
      global: OpenWorktreeAction.normalizedDefaultEditorID(state.defaultEditorID, installed: installed),
      title: { title(of: $0, installed: installed) },
      own: { settings in
        OpenWorktreeAction.allCases.first { $0.settingsID == settings.openActionID }?.settingsID
      })
  }

  private static func title(of settingsID: String, installed: [OpenWorktreeAction]) -> String {
    OpenWorktreeAction.allCases.first { $0.settingsID == settingsID }?.labelTitle
      ?? "Automatic (\(OpenWorktreeAction.preferredDefault(installed: installed).labelTitle))"
  }
}
