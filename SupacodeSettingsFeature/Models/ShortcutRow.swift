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
  public static let anyAppTitle = "Show Supacode"

  public let id: String
  public let title: String
  /// None for the keys that work in every app.
  public let shortcutIDs: [AppShortcutID]
  /// The keys now, also while they are off. Empty without any.
  public let keys: String
  public let defaultKeys: String
  public let isOn: Bool
  public let isChanged: Bool
  /// The numbers of a row of nine that are off or have other keys.
  public let exceptions: String?
  /// Every name and all keys it can be found by, also the default ones.
  private let names: [String]
  private let allKeys: [String]

  /// The keys that bring Supacode to the front from any app.
  public init(anyApp hotkey: AppShortcutOverride?) {
    id = Self.anyAppID
    title = Self.anyAppTitle
    shortcutIDs = []
    keys = hotkey?.displayString ?? ""
    defaultKeys = ""
    isOn = hotkey != nil
    isChanged = isOn
    exceptions = nil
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
    let isOn = isActive.contains(true)
    let modifiers = Self.commonModifiers(of: own)
    keys = Self.text(for: own, modifiers: modifiers)
    defaultKeys = Self.text(for: defaults, modifiers: Self.commonModifiers(of: defaults))
    self.isOn = isOn
    let other = defaults.indices.compactMap { index -> String? in
      guard shortcuts.count > 1, let number = defaults[index].last else { return nil }
      if isOn, !isActive[index] { return "\(number) (off)" }
      return own[index] == modifiers + [number] ? nil : "\(number) (\(own[index].joined()))"
    }
    exceptions = other.isEmpty ? nil : "Except \(other.joined(separator: ", "))."
    isChanged = own != defaults || isActive != shortcuts.map(\.isEnabledByDefault)
    names = [title] + shortcuts.map(\.displayName)
    allKeys = (own + defaults).map { $0.joined() }.filter { !$0.isEmpty }
  }

  /// Without the shortcuts that cannot be changed.
  public static func groups(from overrides: [AppShortcutID: AppShortcutOverride]) -> [Group] {
    AppShortcuts.groups.map { group in
      var lines: [(title: String, shortcuts: [AppShortcut])] = []
      for shortcut in group.shortcuts where shortcut.isCustomizable {
        let title = Self.title(of: shortcut.id)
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

  /// Nine that differ only in their number have one title.
  static func title(of id: AppShortcutID) -> String {
    switch id {
    case .selectWorktree: "Select Worktree 1 to 9"
    case .selectTab: "Select Tab 1 to 9"
    default: id.displayName
    }
  }

  private static func commonModifiers(of keys: [[String]]) -> [String] {
    let all = keys.map { Array($0.dropLast()) }
    let counts = Dictionary(all.map { ($0, 1) }, uniquingKeysWith: +)
    return all.max { counts[$0, default: 0] < counts[$1, default: 0] } ?? []
  }

  /// "⌃1 … ⌃9" for nine.
  private static func text(for keys: [[String]], modifiers: [String]) -> String {
    guard keys.count > 1 else { return keys.first?.joined() ?? "" }
    return "\(modifiers.joined())1 … \(modifiers.joined())9"
  }

  // MARK: - Changes.

  /// Nine take only a number key, and each keeps its own number. Nil for any other key.
  public func change(recording pressed: AppShortcutOverride) -> ShortcutKeys.Change? {
    guard id != Self.anyAppID else { return .anyApp(pressed) }
    guard shortcutIDs.count > 1 else { return .record([shortcutIDs[0]: pressed]) }
    var keys: [AppShortcutID: AppShortcutOverride] = [:]
    for shortcut in AppShortcuts.all where shortcutIDs.contains(shortcut.id) {
      guard let number = shortcut.enabledOverride?.keyCode else { continue }
      keys[shortcut.id] = AppShortcutOverride(keyCode: number, modifiers: pressed.modifiers)
    }
    return keys.values.contains { $0.keyCode == pressed.keyCode } ? .record(keys) : nil
  }

  public var resetChange: ShortcutKeys.Change { id == Self.anyAppID ? .anyApp(nil) : .reset(shortcutIDs) }

  /// The keys for any app are only kept while they are on.
  public func change(isOn: Bool) -> ShortcutKeys.Change {
    id == Self.anyAppID ? .anyApp(nil) : .setEnabled(shortcutIDs, isOn)
  }

  // MARK: - Search.

  /// What he typed, split once for all rows.
  public struct Query {
    public let words: [String]
    /// The keys it stands for; nil for anything that does not start with a modifier key.
    public let keys: String?

    public init(_ text: String) {
      words = SettingsSearch.words(in: text)
      keys = ShortcutRow.keys(in: text)
    }
  }

  /// By name, or by its keys written as "⌘K" or "cmd k".
  public func matches(_ query: Query) -> Bool {
    if query.words.allSatisfy({ word in names.contains { $0.localizedStandardContains(word) } }) { return true }
    guard let wanted = query.keys else { return false }
    let isPrefix = wanted.allSatisfy { Self.modifiers.contains($0) }
    return allKeys.contains { isPrefix ? $0.hasPrefix(wanted) : $0.uppercased() == wanted }
  }

  private static let modifiers = "⌃⌥⇧⌘"
  private static let words = [
    "ctrl": "⌃", "control": "⌃", "opt": "⌥", "option": "⌥", "alt": "⌥", "shift": "⇧", "cmd": "⌘", "command": "⌘",
    "return": "↩", "enter": "↩", "delete": "⌫", "backspace": "⌫", "tab": "⇥", "esc": "⎋",
    "left": "←", "right": "→", "up": "↑", "down": "↓",
  ]

  private static func keys(in query: String) -> String? {
    let parts = query.lowercased().split { $0.isWhitespace || $0 == "+" }.map(String.init)
    let text = parts.map { words[$0] ?? $0 }.joined().uppercased()
    guard let first = text.first, modifiers.contains(first) else { return nil }
    return modifiers.filter { text.contains($0) } + text.filter { !modifiers.contains($0) }
  }
}

/// All rows, prepared once for the page and for both searches.
public struct ShortcutList: Equatable {
  public static let defaults = ShortcutList(ShortcutKeys(), system: [])

  public let anyApp: ShortcutRow
  public let groups: [ShortcutRow.Group]
  public let warnings: [ShortcutRow.ID: String]

  /// `system` are the keys of macOS.
  public init(_ keys: ShortcutKeys, system: Set<String> = AppShortcutOverride.allReservedDisplayStrings()) {
    anyApp = ShortcutRow(anyApp: keys.hotkey)
    groups = ShortcutRow.groups(from: keys.overrides)
    warnings = keys.warnings(for: groups.flatMap(\.rows), system: system)
  }
}
