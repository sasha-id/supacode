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
    rows(overrides).filter { $0.matches(query) }.map(\.title)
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

  @Test func rangeRowChangesAllNine() throws {
    let tabs = try row(.selectTab(1))
    #expect(tabs.shortcutIDs.count == 9)
    #expect(tabs.keys == "⌘1 … ⌘9")

    let recorded = AppShortcutOverride(keyCode: UInt16(kVK_ANSI_7), modifiers: [.option, .command])
    var overrides: [AppShortcutID: AppShortcutOverride] = [:]
    for (id, keys) in tabs.overrides(for: recorded) { overrides[id] = keys }
    #expect(overrides.count == 9)
    #expect(overrides[.selectTab(2)]?.displayString == "⌥⌘2")
    let changed = try row(.selectTab(1), overrides)
    #expect(changed.keys == "⌥⌘1 … ⌥⌘9")
    #expect(changed.isChanged)

    #expect(try row(.selectTab(1), [.selectTab(4): commandK]).keys == "Several")
  }

  @Test func recordingTurnsOn() throws {
    #expect(try !row(.splitLeft).isOn)
    let recorded = try row(.splitLeft).overrides(for: commandK)
    #expect(recorded.map(\.id) == [.splitLeft])
    #expect(try row(.splitLeft, [.splitLeft: recorded[0].keys]).isOn)
  }

  // MARK: - Keys that are taken.

  private func conflict(
    _ keys: AppShortcutOverride, for id: AppShortcutID, hotkey: AppShortcutOverride? = nil,
    reserved: Set<String> = []
  ) throws -> ShortcutConflict? {
    let row = try row(id)
    return ShortcutConflict(
      row.overrides(for: keys).map { $0.keys }, for: row, overrides: [:], hotkey: hotkey, reserved: reserved)
  }

  @Test func takenKeyOffersUseHere() throws {
    let taken = try conflict(.init(keyCode: UInt16(kVK_ANSI_D), modifiers: .command), for: .splitLeft)
    #expect(taken?.keys == "⌘D")
    #expect(taken?.users == "“Split Right”")
    #expect(taken?.canTake == true)
    #expect(try conflict(commandK, for: .splitLeft) == nil)
    // Its own keys are free for it.
    #expect(try conflict(.init(keyCode: UInt16(kVK_ANSI_D), modifiers: .command), for: .splitRight) == nil)
  }

  @Test func aRangeIsNamedAsOne() throws {
    let recorded = AppShortcutOverride(keyCode: UInt16(kVK_ANSI_1), modifiers: .control)
    #expect(try conflict(recorded, for: .selectTab(1))?.users == "“Select Worktree 1 to 9”")
  }

  @Test func keysForAnyAppCountToo() throws {
    #expect(try conflict(commandK, for: .splitLeft, hotkey: commandK)?.users == "“Show Supacode”")
  }

  @Test func fixedKeysCannotBeTaken() throws {
    let close = try conflict(
      .init(keyCode: UInt16(kVK_ANSI_W), modifiers: .command), for: .splitLeft, reserved: ["⌘W"])
    #expect(close?.users == "“Close Tab”")
    #expect(close?.canTake == false)
    let system = try conflict(commandK, for: .splitLeft, reserved: ["⌘K"])
    #expect(system?.users == "macOS")
    #expect(system?.canTake == false)
  }
}
