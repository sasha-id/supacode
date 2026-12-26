import ComposableArchitecture
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

struct KeyboardShortcutsSettingsView: View {
  /// The search finds every other shortcut by itself.
  static let searchEntries: [SettingsSearchEntry] = [
    SettingsSearchEntry(
      id: ShortcutRow.anyAppID, title: ShortcutRow.anyAppTitle,
      words: ["from any app", "global hotkey", "shortcut", "keys", "toggle"], section: .shortcuts)
  ]

  @Environment(\.kitMetrics) private var metrics
  @Environment(\.markedSettingID) private var markedSettingID
  let store: StoreOf<SettingsFeature>
  let shortcuts: ShortcutList
  @State private var query = ""
  @State private var showsChangedOnly = false
  @State private var recording: ShortcutRecording?
  @State private var asksToRestore = false

  var body: some View {
    let typed = ShortcutRow.Query(query)
    let isShown = { (row: ShortcutRow) in (!showsChangedOnly || row.isChanged) && row.matches(typed) }
    let anyApp = [shortcuts.anyApp].filter(isShown)
    let shown = shortcuts.groups.compactMap { $0.filtered(isShown) }
    SettingsPage {
      filterBar
      if anyApp.isEmpty, shown.isEmpty {
        nothingFound(typed).frame(minHeight: metrics.scaled(200))
      }
      if !anyApp.isEmpty {
        KitSettingsSection("From any app") { ForEach(anyApp) { line($0) } }
      }
      ForEach(shown) { group in
        KitSettingsSection(group.title) { ForEach(group.rows) { line($0) } }
      }
    }
    .onChange(of: markedSettingID) {
      guard markedSettingID != nil else { return }
      query = ""
      showsChangedOnly = false
    }
    .sheet(isPresented: $asksToRestore) { restoreQuestion }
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

  @ViewBuilder private func nothingFound(_ typed: ShortcutRow.Query) -> some View {
    if let keys = typed.keys {
      KitEmptyState("No shortcut uses \(keys.prefix(30))", text: "Clear the search and click any key to change it.")
    } else if typed.words.isEmpty {
      KitEmptyState("No changed shortcuts")
    } else {
      KitEmptyState("No results for “\(query.prefix(30))”", text: "Try another word, or keys such as cmd k.")
    }
  }

  private var restoreQuestion: some View {
    let taken = store.state.shortcutKeys.conflict(with: .resetAll, system: [])
    let anyApp = taken.map { "loses \($0.keys), which another shortcut has by default." } ?? "keeps its keys."
    return KitDialog(
      "Restore the default shortcuts?",
      text: "Every shortcut gets its default keys, and your own keys are lost. “Show Supacode” \(anyApp)",
      actions: [
        .cancel { asksToRestore = false },
        .destructive("Restore Defaults") {
          asksToRestore = false
          store.send(.changeShortcuts(.resetAll))
        },
      ])
  }

  private func line(_ row: ShortcutRow) -> some View {
    ShortcutRowView(
      row: row, warning: warning(for: row), recording: $recording, onChange: { change($0, for: row) },
      onUseHere: { change($0, for: row, accepted: $1) })
  }

  private func warning(for row: ShortcutRow) -> String? {
    guard row.id == ShortcutRow.anyAppID else { return shortcuts.warnings[row.id] }
    return store.globalHotkeyRegistrationFailed ? "These keys do not work. Another app may already use them." : nil
  }

  /// Asks when something else has the keys, and again when that is no longer what the question said.
  private func change(_ change: ShortcutKeys.Change, for row: ShortcutRow, accepted: ShortcutConflict? = nil) {
    let conflict = store.state.shortcutKeys.conflict(
      with: change, system: AppShortcutOverride.allReservedDisplayStrings())
    if let conflict, conflict != accepted {
      recording = .taken(row.id, change, conflict)
    } else {
      recording = nil
      store.send(.changeShortcuts(change))
    }
  }
}
