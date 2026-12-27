import Carbon.HIToolbox
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct ShortcutSearchTests {
  private func rows(_ overrides: [AppShortcutID: AppShortcutOverride] = [:]) -> [ShortcutRow] {
    ShortcutRow.groups(from: overrides).flatMap(\.rows)
  }

  private func row(_ id: AppShortcutID, _ overrides: [AppShortcutID: AppShortcutOverride] = [:]) throws -> ShortcutRow {
    try #require(rows(overrides).first { $0.shortcutIDs.contains(id) })
  }

  private func titles(_ query: String, _ overrides: [AppShortcutID: AppShortcutOverride] = [:]) -> [String] {
    rows(overrides).filter { $0.matches(ShortcutRow.Query(query)) }.map(\.title)
  }

  private let commandK = AppShortcutOverride(keyCode: UInt16(kVK_ANSI_K), modifiers: .command)

  @Test func everyShortcutThatCanBeChangedHasOneRow() {
    let ids = rows().flatMap(\.shortcutIDs)
    #expect(Set(ids).count == ids.count)
    #expect(Set(ids) == Set(AppShortcuts.all.filter(\.isCustomizable).map(\.id)))
    #expect(Set(rows().map(\.id)).count == rows().count)
  }

  @Test func searchByKeys() {
    let own = [AppShortcutID.commandPalette: commandK]
    #expect(titles("⌘K").isEmpty)
    #expect(titles("⌘K", own) == ["Command Palette"])
    #expect(titles("cmd k", own) == ["Command Palette"])
    #expect(titles("shift+cmd+p", own) == ["Command Palette"])
    #expect(titles("⇧⌘P", own) == ["Command Palette"])
    #expect(titles("⌘3") == ["Select Tab 1 to 9"])
    #expect(titles("ctrl shift").contains("Rename Tab"))
  }

  @Test func searchByName() {
    #expect(titles("command palette") == ["Command Palette"])
    #expect(titles("previous agent") == ["Previous Agent That Needs You"])
    #expect(titles("tab 3") == ["Select Tab 1 to 9"])
  }

  @Test func changedOnly() throws {
    #expect(rows().allSatisfy { !$0.isChanged })
    #expect(try row(.commandPalette, [.commandPalette: commandK]).isChanged)
    let off = try row(.commandPalette, [.commandPalette: .disabled])
    #expect(off.isChanged)
    #expect(!off.isOn)
    #expect(off.keys == off.defaultKeys)
    // On and off again leaves an override that changes nothing.
    var clone = try #require(AppShortcuts.defaultEnabledOverride(for: .cloneRepository))
    clone.isEnabled = false
    #expect(try !row(.cloneRepository, [.cloneRepository: clone]).isChanged)
  }

  @Test func aRowOfNineChangesAllNine() throws {
    let tabs = try row(.selectTab(1))
    #expect(tabs.shortcutIDs.count == 9)
    #expect(tabs.keys == "⌘1 … ⌘9")
    #expect(tabs.exceptions == nil)

    let recorded = AppShortcutOverride(keyCode: UInt16(kVK_ANSI_7), modifiers: [.option, .command])
    let keys = ShortcutKeys().applying(try #require(tabs.change(recording: recorded)))
    #expect(keys.overrides.count == 9)
    #expect(keys.overrides[.selectTab(2)]?.displayString == "⌥⌘2")
    let changed = try row(.selectTab(1), keys.overrides)
    #expect(changed.keys == "⌥⌘1 … ⌥⌘9")
    #expect(changed.isChanged)
  }

  @Test func aRowOfNineTakesOnlyANumberKey() throws {
    let tabs = try row(.selectTab(1))
    #expect(tabs.change(recording: commandK) == nil)
    #expect(tabs.change(recording: .init(keyCode: UInt16(kVK_ANSI_0), modifiers: .control)) == nil)
  }

  @Test func aRowOfNineNamesItsExceptions() throws {
    let tabs = try row(.selectTab(1), [.selectTab(1): commandK, .selectTab(4): .disabled])
    #expect(tabs.isOn)
    #expect(tabs.keys == "⌘1 … ⌘9")
    #expect(tabs.exceptions == "Except 1 (⌘K), 4 (off).")

    var all: [AppShortcutID: AppShortcutOverride] = [:]
    for id in tabs.shortcutIDs { all[id] = .disabled }
    let off = try row(.selectTab(1), all)
    #expect(!off.isOn)
    #expect(off.exceptions == nil)
  }

  @Test func recordingTurnsOn() throws {
    #expect(try !row(.splitLeft).isOn)
    let change = try #require(try row(.splitLeft).change(recording: commandK))
    #expect(change == .record([.splitLeft: commandK]))
    #expect(try row(.splitLeft, ShortcutKeys().applying(change).overrides).isOn)
  }
}

@MainActor
struct ShortcutKeysTests {
  private let commandK = AppShortcutOverride(keyCode: UInt16(kVK_ANSI_K), modifiers: .command)
  private let commandD = AppShortcutOverride(keyCode: UInt16(kVK_ANSI_D), modifiers: .command)

  private func keys(_ keyCode: Int, _ modifiers: AppShortcutOverride.ModifierFlags) -> AppShortcutOverride {
    AppShortcutOverride(keyCode: UInt16(keyCode), modifiers: modifiers)
  }

  /// How many commands each of the keys starts.
  private func isUnique(_ keys: ShortcutKeys) -> Bool {
    var used = AppShortcuts.all.compactMap { $0.effective(from: keys.overrides)?.display }
    if let hotkey = keys.hotkey { used.append(hotkey.displayString) }
    return Set(used).count == used.count
  }

  /// Split Left took ⌘D, so Split Right is off.
  private var taken: ShortcutKeys { ShortcutKeys().applying(.record([.splitLeft: commandD])) }

  @Test func recordedKeysAreTaken() {
    let conflict = ShortcutKeys().conflict(with: .record([.splitLeft: commandD]), system: [])
    #expect(conflict == ShortcutConflict(keys: "⌘D", users: "“Split Right”", canTake: true))
    #expect(taken.overrides == [.splitLeft: commandD, .splitRight: .disabled])
    #expect(ShortcutKeys().conflict(with: .record([.splitLeft: commandK]), system: []) == nil)
    // Its own keys are free for it.
    #expect(ShortcutKeys().conflict(with: .record([.splitRight: commandD]), system: []) == nil)
  }

  @Test func turningOnAndResetAskToo() {
    for change in [ShortcutKeys.Change.setEnabled([.splitRight], true), .reset([.splitRight])] {
      #expect(taken.conflict(with: change, system: [])?.users == "“Split Left”")
      let after = taken.applying(change)
      #expect(after.overrides[.splitLeft]?.isEnabled == false)
      #expect(after.overrides[.splitRight] == nil)
      #expect(isUnique(after))
    }
    #expect(taken.conflict(with: .setEnabled([.splitLeft], false), system: []) == nil)
  }

  @Test func restoringDefaultsTakesTheKeysForAnyApp() {
    let own = ShortcutKeys(overrides: [.splitRight: commandK]).applying(.anyApp(commandD))
    #expect(own.hotkey == commandD)
    #expect(own.conflict(with: .resetAll, system: [])?.users == "“Show Supacode”")
    #expect(own.applying(.resetAll) == ShortcutKeys())
    #expect(own.applying(.reset([.splitRight])) == ShortcutKeys())

    let free = ShortcutKeys(overrides: [.splitRight: commandK], hotkey: keys(kVK_Space, [.control, .option]))
    #expect(free.conflict(with: .resetAll, system: []) == nil)
    #expect(free.applying(.resetAll).hotkey == free.hotkey)
  }

  @Test func theKeysForAnyAppCountBothWays() {
    let hotkey = ShortcutKeys(hotkey: commandK)
    #expect(hotkey.conflict(with: .record([.splitLeft: commandK]), system: [])?.users == "“Show Supacode”")
    #expect(hotkey.applying(.record([.splitLeft: commandK])).hotkey == nil)
    #expect(ShortcutKeys().conflict(with: .anyApp(commandD), system: [])?.users == "“Split Right”")
    #expect(ShortcutKeys().applying(.anyApp(commandD)).overrides == [.splitRight: .disabled])
  }

  @Test func aRowOfNineIsNamedAsOne() throws {
    let tabs = try #require(
      ShortcutRow.groups(from: [:]).flatMap(\.rows).first { $0.shortcutIDs.contains(.selectTab(1)) })
    let change = try #require(tabs.change(recording: keys(kVK_ANSI_1, .control)))
    #expect(ShortcutKeys().conflict(with: change, system: [])?.users == "“Select Worktree 1 to 9”")
    #expect(isUnique(ShortcutKeys().applying(change)))
  }

  @Test func fixedKeysCannotBeTaken() {
    let close = keys(kVK_ANSI_W, .command)
    let change = ShortcutKeys.Change.record([.splitLeft: close])
    let conflict = ShortcutKeys().conflict(with: change, system: ["⌘W"])
    #expect(conflict == ShortcutConflict(keys: "⌘W", users: "“Close Tab”", canTake: false))
    #expect(ShortcutKeys().applying(change) == ShortcutKeys())
    #expect(ShortcutKeys().applying(.anyApp(close)) == ShortcutKeys())
  }

  @Test func keysThatNeverArriveAreRefusedWithAReason() {
    func user(_ keys: AppShortcutOverride, system: Set<String> = []) -> String? {
      let conflict = ShortcutKeys().conflict(with: .record([.splitLeft: keys]), system: system)
      return conflict?.canTake == false ? conflict?.users : nil
    }
    #expect(user(commandK, system: ["⌘K"]) == "macOS")
    #expect(user(keys(kVK_ANSI_V, .command)) == "the Edit menu")
    #expect(user(keys(kVK_Return, [.control, .shift])) == "the terminal")
    #expect(user(keys(kVK_ANSI_Slash, .control)) == "the terminal")
    #expect(user(keys(kVK_ANSI_Slash, [.control, .shift])) == nil)
  }

  @Test func savedDoubleKeysAreShownOnBothRows() {
    let list = ShortcutList(ShortcutKeys(overrides: [.splitLeft: commandD]), system: ["⌘T"])
    #expect(list.warnings["shortcut.splitLeft"] == "⌘D is also used by “Split Right”.")
    #expect(list.warnings["shortcut.splitRight"] == "⌘D is also used by “Split Left”.")
    #expect(list.warnings["shortcut.newTerminalTab"] == "⌘T is also used by macOS.")
    #expect(list.warnings.count == 3)
  }
}
