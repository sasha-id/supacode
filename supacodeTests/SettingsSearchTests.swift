import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct SettingsSearchTests {
  private static let entries =
    AppearanceSettingsView.searchEntries + WorktreeSettingsView.searchEntries + TerminalSettingsView.searchEntries
    + ForgesSettingsView.searchEntries + NotificationsSettingsView.searchEntries
    + KeyboardShortcutsSettingsView.searchEntries
  private let atlas = SettingsRepositorySummary(id: "/tmp/atlas-web", name: "atlas-web")
  private let ledger = SettingsRepositorySummary(id: "/tmp/ledger-api", name: "ledger-api")

  private func search(
    _ query: String, overrides: [AppShortcutID: AppShortcutOverride] = [:]
  ) -> [SettingsSearch.Group] {
    SettingsSearch.groups(
      for: query, entries: Self.entries, shortcuts: ShortcutList(ShortcutKeys(overrides: overrides), system: []),
      repositories: [atlas, ledger])
  }

  /// Without shortcuts, pages and repositories.
  private func settings(_ query: String) -> [String] {
    search(query).filter { ![.pages, .repositories, .page(.shortcuts)].contains($0.place) }
      .flatMap(\.results).map(\.title)
  }

  @Test func findsByWord() {
    #expect(settings("exit") == ["Ask before quitting"])
    #expect(settings("dark mode") == ["Appearance"])
    #expect(settings("kill sessions") == ["When quitting"])
    #expect(settings("rate refresh").isEmpty)
    #expect(settings("refresh background") == ["Check for changes in the background"])
  }

  @Test func everyWordHasToBeThere() {
    #expect(settings("archived delete") == ["Delete archived worktrees"])
    #expect(settings("archived exit").isEmpty)
  }

  @Test func shortcutIsFoundWithItsOwnKey() {
    let own = AppShortcutOverride(keyCode: 49, modifiers: [.command, .shift])
    let result = search("delete worktree", overrides: [.deleteWorktree: own])
      .first { $0.place == .page(.shortcuts) }?.results.first
    #expect(result?.section == .shortcuts)
    #expect(result?.key == own.displayString)
  }

  @Test func nineShortcutsAreOneResult() {
    let results = search("select tab 4").first { $0.place == .page(.shortcuts) }?.results ?? []
    #expect(results.map(\.title) == ["Select Tab 1 to 9"])
    #expect(results.map(\.settingID) == ["shortcut.selectTab1"])
  }

  @Test func repositoryFound() {
    let groups = search("ledger")
    #expect(groups.map(\.place) == [.repositories])
    #expect(groups.first?.results.map(\.section) == [.repository(ledger.id)])
  }

  @Test func pageFoundByItsName() {
    #expect(search("git hosting").first?.results.map(\.section) == [.forges])
  }

  @Test func nothingFound() {
    #expect(search("tiels").isEmpty)
    #expect(search("  ").isEmpty)
  }

  @Test func everyRowHasItsOwnID() {
    #expect(Set(Self.entries.map(\.id)).count == Self.entries.count)
  }

  @Test(.dependencies) func resultOpensPageAndMarksRow() async throws {
    let store = TestStore(initialState: SettingsFeature.State()) { SettingsFeature() }
    let result = try #require(search("archived delete").first?.results.first)

    await store.send(.searchResultSelected(result)) {
      $0.selection = .worktree
      $0.markedSettingID = "autoDelete"
    }
    await store.send(.setSelection(.general)) {
      $0.selection = .general
      $0.markedSettingID = nil
    }
  }
}
