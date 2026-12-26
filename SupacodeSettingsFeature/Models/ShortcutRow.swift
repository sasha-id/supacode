import Foundation
import SupacodeSettingsShared

/// One line of the Shortcuts page: a shortcut, or nine that differ only in their number.
public struct ShortcutRow: Equatable, Identifiable {
  public struct Group: Equatable, Identifiable {
    public let title: String
    public let rows: [ShortcutRow]

    public var id: String { title }

    /// Nil when nothing is left.
    public func filtered(_ isShown: (ShortcutRow) -> Bool) -> Group? {
      let rows = rows.filter(isShown)
      return rows.isEmpty ? nil : Group(title: title, rows: rows)
    }
  }

  public static let anyAppID = "globalToggleVisibilityHotkey"

  public let id: String
  public let title: String
  /// None for the keys that work in every app.
  public let shortcutIDs: [AppShortcutID]
  /// The keys now, also while they are off. Empty without any.
  public let keys: String
  public let defaultKeys: String
  public let isOn: Bool
  public let isChanged: Bool
  /// Every name and all keys it can be found by, also the default ones.
  private let names: [String]
  private let allKeys: [String]

  /// The keys that bring Supacode to the front from any app.
  public init(anyApp hotkey: AppShortcutOverride?) {
    id = Self.anyAppID
    title = "Show Supacode"
    shortcutIDs = []
    keys = hotkey?.displayString ?? ""
    defaultKeys = ""
    isOn = hotkey != nil
    isChanged = isOn
    names = [title, "From any app"]
    allKeys = isOn ? [keys] : []
  }

  private init(_ shortcuts: [AppShortcut], title: String, overrides: [AppShortcutID: AppShortcutOverride]) {
    let own: [[String]] = shortcuts.map { shortcut in
      guard let override = overrides[shortcut.id], override.hasKeys else { return shortcut.displaySymbols }
      return override.displaySymbols
    }
    let defaults = shortcuts.map(\.displaySymbols)
    let isActive = shortcuts.map { $0.effective(from: overrides) != nil }
    id = "shortcut.\(shortcuts.first?.id.codingKey.stringValue ?? "")"
    self.title = title
    shortcutIDs = shortcuts.map(\.id)
    keys = Self.text(for: own, defaults: defaults)
    defaultKeys = Self.text(for: defaults, defaults: defaults)
    isOn = isActive.contains(true)
    isChanged = own != defaults || isActive != shortcuts.map(\.isEnabledByDefault)
    names = [title] + shortcuts.map(\.displayName)
    allKeys = (own + defaults).map { $0.joined() }.filter { !$0.isEmpty }
  }

  /// Without the shortcuts that cannot be changed.
  public static func groups(from overrides: [AppShortcutID: AppShortcutOverride]) -> [Group] {
    AppShortcuts.groups.map { group in
      var lines: [(title: String, shortcuts: [AppShortcut])] = []
      for shortcut in group.shortcuts where shortcut.isCustomizable {
        let title =
          switch shortcut.id {
          case .selectWorktree: "Select Worktree 1 to 9"
          case .selectTab: "Select Tab 1 to 9"
          default: shortcut.displayName
          }
        if lines.last?.title == title {
          lines[lines.count - 1].shortcuts.append(shortcut)
        } else {
          lines.append((title: title, shortcuts: [shortcut]))
        }
      }
      let rows = lines.map { ShortcutRow($0.shortcuts, title: $0.title, overrides: overrides) }
      return Group(title: group.category.displayName, rows: rows)
    }
  }

  /// "⌃1 … ⌃9" while nine still have their own number and the same other keys.
  private static func text(for keys: [[String]], defaults: [[String]]) -> String {
    guard keys.count > 1, let first = keys.first, let last = keys.last else { return keys.first?.joined() ?? "" }
    let isRange = zip(keys, defaults).allSatisfy { $0.last == $1.last && $0.dropLast() == first.dropLast() }
    return isRange ? "\(first.joined()) … \(last.joined())" : "Several"
  }

  /// What every shortcut of the row gets from the recorded keys: nine keep their numbers.
  public func overrides(for recorded: AppShortcutOverride) -> [(id: AppShortcutID, keys: AppShortcutOverride)] {
    guard shortcutIDs.count > 1 else { return shortcutIDs.map { ($0, recorded) } }
    return shortcutIDs.compactMap { id in
      guard let number = AppShortcuts.all.first(where: { $0.id == id })?.enabledOverride else { return nil }
      return (id, AppShortcutOverride(keyCode: number.keyCode, modifiers: recorded.modifiers))
    }
  }

  // MARK: - Search.

  /// By name, or by its keys written as "⌘K" or "cmd k".
  public func matches(_ query: String) -> Bool {
    let words = SettingsSearch.words(in: query)
    if words.allSatisfy({ word in names.contains { $0.localizedStandardContains(word) } }) { return true }
    guard let wanted = Self.keys(in: query) else { return false }
    let isPrefix = wanted.allSatisfy { Self.modifiers.contains($0) }
    return allKeys.contains { isPrefix ? $0.hasPrefix(wanted) : $0.uppercased() == wanted }
  }

  private static let modifiers = "⌃⌥⇧⌘"
  private static let words = [
    "ctrl": "⌃", "control": "⌃", "opt": "⌥", "option": "⌥", "alt": "⌥", "shift": "⇧", "cmd": "⌘", "command": "⌘",
    "return": "↩", "enter": "↩", "delete": "⌫", "backspace": "⌫", "tab": "⇥", "esc": "⎋",
    "left": "←", "right": "→", "up": "↑", "down": "↓",
  ]

  /// Nil for anything that does not start with a modifier key.
  public static func keys(in query: String) -> String? {
    let parts = query.lowercased().split { $0.isWhitespace || $0 == "+" }.map(String.init)
    let text = parts.map { words[$0] ?? $0 }.joined().uppercased()
    guard let first = text.first, modifiers.contains(first) else { return nil }
    return modifiers.filter { text.contains($0) } + text.filter { !modifiers.contains($0) }
  }
}

/// Recorded keys that something else uses already.
public struct ShortcutConflict: Equatable {
  public let keys: String
  public let users: String
  /// False when one of the users cannot give them up.
  public let canTake: Bool

  /// Nil when they are free.
  public init?(
    _ wanted: [AppShortcutOverride], for row: ShortcutRow, overrides: [AppShortcutID: AppShortcutOverride],
    hotkey: AppShortcutOverride?, reserved: Set<String>
  ) {
    let wanted = wanted.map(\.displayString)
    let used = AppShortcuts.all.compactMap { shortcut -> AppShortcut? in
      guard !row.shortcutIDs.contains(shortcut.id), let now = shortcut.effective(from: overrides) else { return nil }
      return wanted.contains(now.display) ? now : nil
    }
    // Close Tab first: macOS counts its keys as its own too, which would not explain anything.
    if let fixed = used.first(where: { $0.id == .closeTab }) {
      keys = fixed.display
      users = "“\(fixed.displayName)”"
      canTake = false
      return
    }
    if let taken = wanted.first(where: { reserved.contains($0) }) {
      keys = taken
      users = "macOS"
      canTake = false
      return
    }
    let usedIDs = Set(used.map(\.id))
    var titles = ShortcutRow.groups(from: overrides).flatMap(\.rows)
      .filter { !usedIDs.isDisjoint(with: $0.shortcutIDs) }.map(\.title)
    let anyApp = ShortcutRow(anyApp: hotkey)
    if row.id != anyApp.id, wanted.contains(anyApp.keys) { titles.append(anyApp.title) }
    guard !titles.isEmpty else { return nil }
    keys = used.first?.display ?? anyApp.keys
    users = titles.map { "“\($0)”" }.joined(separator: " and ")
    canTake = true
  }
}

extension [AppShortcutID: AppShortcutOverride] {
  /// Keeps the user's own keys while they are off.
  mutating func setEnabled(_ isEnabled: Bool, for id: AppShortcutID) {
    if var own = self[id], own.hasKeys || !isEnabled {
      own.isEnabled = isEnabled
      self[id] = own
    } else {
      // Without own keys: off needs the sentinel, on needs the default ones where they are off by themselves.
      self[id] = isEnabled ? AppShortcuts.defaultEnabledOverride(for: id) : .disabled
    }
  }

  /// Switches off what uses `keys`, so that another shortcut can have them.
  mutating func release(_ keys: [AppShortcutOverride], except ids: Set<AppShortcutID> = []) {
    let keys = keys.map(\.displayString)
    for shortcut in AppShortcuts.all where shortcut.isCustomizable && !ids.contains(shortcut.id) {
      guard let used = shortcut.effective(from: self)?.display, keys.contains(used) else { continue }
      setEnabled(false, for: shortcut.id)
    }
  }
}
