import ComposableArchitecture
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

struct KeyboardShortcutsSettingsView: View {
  /// The search finds every other shortcut by itself.
  static let searchEntries: [SettingsSearchEntry] = [
    SettingsSearchEntry(
      id: ShortcutRow.anyAppID, title: "Show Supacode",
      words: ["from any app", "global hotkey", "shortcut", "keys", "toggle"], section: .shortcuts)
  ]

  @Environment(\.kitMetrics) private var metrics
  @Environment(\.markedSettingID) private var markedSettingID
  let store: StoreOf<SettingsFeature>
  @State private var query = ""
  @State private var showsChangedOnly = false
  @State private var recording: ShortcutRecording?
  @State private var asksToRestore = false
  /// Kept, so that typing does not ask the keyboard layout for every key again.
  @State private var groups: [ShortcutRow.Group]
  @State private var warnings: [AppShortcutID: String]

  init(store: StoreOf<SettingsFeature>) {
    self.store = store
    _groups = State(initialValue: ShortcutRow.groups(from: store.shortcutOverrides))
    _warnings = State(initialValue: AppShortcuts.conflictWarnings(from: store.shortcutOverrides))
  }

  var body: some View {
    let anyApp = [ShortcutRow(anyApp: store.globalToggleVisibilityHotkey)].filter { isShown($0) }
    let shown = groups.compactMap { $0.filtered { isShown($0) } }
    SettingsPage {
      filterBar
      if anyApp.isEmpty, shown.isEmpty {
        nothingFound.frame(minHeight: metrics.scaled(200))
      }
      if !anyApp.isEmpty {
        KitSettingsSection("From any app") { ForEach(anyApp) { line($0) } }
      }
      ForEach(shown) { group in
        KitSettingsSection(group.title) { ForEach(group.rows) { line($0) } }
      }
    }
    .onChange(of: store.shortcutOverrides) { _, overrides in
      groups = ShortcutRow.groups(from: overrides)
      warnings = AppShortcuts.conflictWarnings(from: overrides)
    }
    .onChange(of: markedSettingID) {
      guard markedSettingID != nil else { return }
      query = ""
      showsChangedOnly = false
    }
    .sheet(isPresented: $asksToRestore) { restoreQuestion }
  }

  private func isShown(_ row: ShortcutRow) -> Bool {
    (!showsChangedOnly || row.isChanged) && row.matches(query)
  }

  private var filterBar: some View {
    HStack(spacing: metrics.scaled(10)) {
      KitSearchField("Search by name or keys", text: $query).frame(width: metrics.scaled(230))
      Toggle("Changed only", isOn: $showsChangedOnly).toggleStyle(.kitCheckbox)
      Spacer(minLength: 0)
      KitButton("Restore Defaults…") { asksToRestore = true }.disabled(store.shortcutOverrides.isEmpty)
    }
    .padding(.top, metrics.space3)
  }

  @ViewBuilder private var nothingFound: some View {
    if let keys = ShortcutRow.keys(in: query) {
      KitEmptyState("No shortcut uses \(keys.prefix(30))", text: "Clear the search and click any key to change it.")
    } else if SettingsSearch.words(in: query).isEmpty {
      KitEmptyState("No changed shortcuts")
    } else {
      KitEmptyState("No results for “\(query.prefix(30))”", text: "Try another word, or keys such as cmd k.")
    }
  }

  private var restoreQuestion: some View {
    KitDialog(
      "Restore the default shortcuts?",
      text: "Every shortcut gets its default keys, and your own keys are lost. “Show Supacode” keeps its keys.",
      actions: [
        .cancel { asksToRestore = false },
        .destructive("Restore Defaults") {
          asksToRestore = false
          store.send(.resetAllShortcuts)
        },
      ])
  }

  private func line(_ row: ShortcutRow) -> some View {
    ShortcutRowView(
      row: row, warning: warning(for: row), recording: $recording,
      onRecorded: { record($0, for: row) },
      onUseHere: { save($0, for: row) },
      onReset: {
        recording = nil
        store.send(isAnyApp(row) ? .setGlobalToggleHotkey(nil) : .resetShortcuts(row.shortcutIDs))
      },
      onToggle: { isOn in
        recording = nil
        store.send(isAnyApp(row) ? .setGlobalToggleHotkey(nil) : .setShortcutsEnabled(row.shortcutIDs, isOn))
      })
  }

  private func isAnyApp(_ row: ShortcutRow) -> Bool { row.id == ShortcutRow.anyAppID }

  private func warning(for row: ShortcutRow) -> String? {
    if isAnyApp(row) {
      return store.globalHotkeyRegistrationFailed ? "These keys do not work. Another app may already use them." : nil
    }
    return row.shortcutIDs.lazy.compactMap { warnings[$0] }.first
  }

  private func record(_ keys: AppShortcutOverride, for row: ShortcutRow) {
    let wanted = isAnyApp(row) ? [keys] : row.overrides(for: keys).map { $0.keys }
    let conflict = ShortcutConflict(
      wanted, for: row, overrides: store.shortcutOverrides, hotkey: store.globalToggleVisibilityHotkey,
      reserved: AppShortcutOverride.allReservedDisplayStrings())
    if let conflict {
      recording = .taken(row.id, keys, conflict)
    } else {
      save(keys, for: row)
    }
  }

  private func save(_ keys: AppShortcutOverride, for row: ShortcutRow) {
    recording = nil
    if isAnyApp(row) {
      store.send(.setGlobalToggleHotkey(keys))
    } else {
      let overrides = row.overrides(for: keys).map { ($0.id, $0.keys) }
      store.send(.updateShortcuts(Dictionary(uniqueKeysWithValues: overrides)))
    }
  }
}
