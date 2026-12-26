import SupacodeSettingsShared

/// Which keys belong to what. Every change goes through here, so that two commands never get the same ones.
public struct ShortcutKeys: Equatable {
  public enum Change: Equatable {
    /// New keys, which also turn the shortcuts on.
    case record([AppShortcutID: AppShortcutOverride])
    case setEnabled([AppShortcutID], Bool)
    case reset([AppShortcutID])
    case resetAll
    /// The keys that show Supacode from any app.
    case anyApp(AppShortcutOverride?)
  }

  private enum User: Hashable {
    case anyApp
    case shortcut(AppShortcutID)

    var title: String {
      switch self {
      case .anyApp: ShortcutRow.anyAppTitle
      case .shortcut(let id): ShortcutRow.title(of: id)
      }
    }

    /// Cannot give its keys up.
    var isFixed: Bool {
      guard case .shortcut(let id) = self else { return false }
      return !ShortcutKeys.isCustomizable(id)
    }
  }

  public private(set) var overrides: [AppShortcutID: AppShortcutOverride]
  public private(set) var hotkey: AppShortcutOverride?

  public init(overrides: [AppShortcutID: AppShortcutOverride] = [:], hotkey: AppShortcutOverride? = nil) {
    self.overrides = overrides
    self.hotkey = hotkey
  }

  /// Whatever uses the keys now gives them up. Nothing changes when it cannot.
  public func applying(_ change: Change) -> ShortcutKeys {
    let result = write(change)
    var after = result.after
    for user in Self.taken(by: result.changed, in: after.users()).flatMap(\.others) {
      switch user {
      case .anyApp: after.hotkey = nil
      case .shortcut(let id):
        guard !user.isFixed else { return self }
        after.setEnabled(false, for: id)
      }
    }
    return after
  }

  /// What would have to give up its keys, `nil` when they are free. `system` are the keys of macOS.
  public func conflict(with change: Change, system: Set<String>) -> ShortcutConflict? {
    let (after, changed) = write(change)
    let recorded: [AppShortcutOverride] =
      switch change {
      case .record(let keys): Array(keys.values)
      case .anyApp(let keys): keys.map { [$0] } ?? []
      case .setEnabled, .reset, .resetAll: []
      }
    let taken = Self.taken(by: changed, in: after.users())
    let isFixed = taken.flatMap(\.others).contains(where: \.isFixed)
    if !isFixed {
      for keys in recorded.map(\.displayString).sorted() {
        let user = system.contains(keys) ? "macOS" : AppShortcutOverride.earlierUser(of: keys)
        if let user { return ShortcutConflict(keys: keys, users: user, canTake: false) }
      }
    }
    return Self.conflict(over: taken, canTake: !isFixed)
  }

  /// What is wrong with the keys as they are saved, for each row.
  func warnings(for rows: [ShortcutRow], system: Set<String>) -> [ShortcutRow.ID: String] {
    let all = users()
    var warnings: [ShortcutRow.ID: String] = [:]
    for row in rows {
      let own = Set(row.shortcutIDs.map(User.shortcut))
      let conflict = Self.conflict(over: Self.taken(by: own, in: all), canTake: true)
      if let conflict {
        warnings[row.id] = "\(conflict.keys) is also used by \(conflict.users)."
      } else if let keys = all.filter({ system.contains($0.key) && !own.isDisjoint(with: $0.value) }).keys.min() {
        warnings[row.id] = "\(keys) is also used by macOS."
      }
    }
    return warnings
  }

  // MARK: - Who has what.

  /// Everything that is on, by its keys. The only place that compares keys.
  private func users() -> [String: [User]] {
    var users: [String: [User]] = [:]
    if let hotkey, hotkey.isEnabled { users[hotkey.displayString] = [.anyApp] }
    for shortcut in AppShortcuts.all {
      guard let now = shortcut.effective(from: overrides) else { continue }
      users[now.display, default: []].append(.shortcut(shortcut.id))
    }
    return users
  }

  private static func taken(
    by own: Set<User>, in users: [String: [User]]
  ) -> [(keys: String, others: [User])] {
    var taken: [(keys: String, others: [User])] = []
    for (keys, all) in users where !own.isDisjoint(with: all) {
      let others = all.filter { !own.contains($0) }
      if !others.isEmpty { taken.append((keys: keys, others: others)) }
    }
    return taken.sorted { $0.keys < $1.keys }
  }

  private static func conflict(over taken: [(keys: String, others: [User])], canTake: Bool) -> ShortcutConflict? {
    guard let first = taken.first else { return nil }
    var titles: [String] = []
    for title in taken.flatMap(\.others).map(\.title) where !titles.contains(title) { titles.append(title) }
    let users = titles.map { "“\($0)”" }.joined(separator: " and ")
    return ShortcutConflict(keys: first.keys, users: users, canTake: canTake)
  }

  // MARK: - Writing.

  /// The change alone, and what it is about. A shortcut that cannot be changed is left out.
  private func write(_ change: Change) -> (after: ShortcutKeys, changed: Set<User>) {
    var after = self
    let changed: [AppShortcutID]
    switch change {
    case .record(let keys):
      changed = keys.keys.filter { Self.isCustomizable($0) }
      for id in changed { after.overrides[id] = keys[id] }
    case .setEnabled(let ids, let isEnabled):
      changed = ids.filter { Self.isCustomizable($0) }
      for id in changed { after.setEnabled(isEnabled, for: id) }
    case .reset(let ids):
      changed = ids.filter { Self.isCustomizable($0) }
      for id in changed { after.overrides[id] = nil }
    case .resetAll:
      changed = AppShortcuts.all.map(\.id)
      after.overrides = [:]
    case .anyApp(let keys):
      after.hotkey = keys?.isEnabled == true ? keys : nil
      return (after, [.anyApp])
    }
    return (after, Set(changed.map(User.shortcut)))
  }

  /// Keeps the user's own keys while they are off.
  private mutating func setEnabled(_ isEnabled: Bool, for id: AppShortcutID) {
    if var own = overrides[id], own.hasKeys || !isEnabled {
      own.isEnabled = isEnabled
      overrides[id] = own
    } else {
      // Without own keys: off needs the sentinel, on needs the default ones where they are off by themselves.
      overrides[id] = isEnabled ? AppShortcuts.defaultEnabledOverride(for: id) : .disabled
    }
  }

  private static func isCustomizable(_ id: AppShortcutID) -> Bool {
    AppShortcuts.all.first { $0.id == id }?.isCustomizable != false
  }
}

/// Keys that something else uses already.
public struct ShortcutConflict: Equatable {
  public let keys: String
  public let users: String
  /// False when one of the users cannot give them up.
  public let canTake: Bool
}

extension SettingsFeature.State {
  public var shortcutKeys: ShortcutKeys {
    ShortcutKeys(overrides: shortcutOverrides, hotkey: globalToggleVisibilityHotkey)
  }
}
