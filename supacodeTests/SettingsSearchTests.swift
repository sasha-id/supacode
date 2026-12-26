import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct SettingsSearchTests {
  private let quitting = SettingsSearchEntry(
    id: "terminateSessionsOnQuit", title: "When quitting", words: ["kill", "exit"], section: .terminal)
  private let archived = SettingsSearchEntry(
    id: "autoDelete", title: "Delete archived worktrees", section: .worktree)
  private let atlas = SettingsRepositorySummary(id: "/tmp/atlas-web", name: "atlas-web")
  private let ledger = SettingsRepositorySummary(id: "/tmp/ledger-api", name: "ledger-api")

  private func search(
    _ query: String, entries: [SettingsSearchEntry]? = nil,
    overrides: [AppShortcutID: AppShortcutOverride] = [:],
    settings: [String: RepositorySettings] = [:]
  ) -> [SettingsSearch.Group] {
    SettingsSearch.groups(
      for: query, entries: entries ?? [quitting, archived], shortcutOverrides: overrides,
      repositories: [atlas, ledger], repositorySettings: settings)
  }

  @Test func findsByWord() {
    let groups = search("kill")
    #expect(groups.map(\.place) == [.page(.terminal)])
    #expect(groups.first?.results.map(\.title) == ["When quitting"])
  }

  @Test func everyWordHasToBeThere() {
    #expect(search("archived delete").first?.results.map(\.title) == ["Delete archived worktrees"])
    #expect(search("archived kill").isEmpty)
  }

  @Test func shortcutIsFoundWithItsOwnKey() {
    let own = AppShortcutOverride(keyCode: 49, modifiers: [.command, .shift])
    let result = search("delete worktree", overrides: [.deleteWorktree: own])
      .first { $0.place == .page(.shortcuts) }?.results.first
    #expect(result?.section == .shortcuts)
    #expect(result?.key == own.displayString)
  }

  @Test func repositoryFound() {
    let groups = search("ledger")
    #expect(groups.map(\.place) == [.repositories])
    #expect(groups.first?.results.map(\.section) == [.repository(ledger.id)])
  }

  @Test func pageFoundByItsName() {
    #expect(search("git hosting").first?.results.map(\.section) == [.forges])
  }

  /// A setting of its own in one repository is not listed for all the others.
  @Test func repositorySettingOnlyWhereItDiffers() {
    let entry = SettingsSearchEntry(
      id: "deleteScript", title: "Before deleting", section: .repositoryScripts(""))
    var settings = RepositorySettings.default
    settings.deleteScript = "docker compose down"
    let groups = search("before", entries: [entry], settings: [atlas.id: settings, ledger.id: .default])
    #expect(groups.map(\.place) == [.repository(atlas)])
    #expect(groups.first?.results.map(\.section) == [.repositoryScripts(atlas.id)])
  }

  @Test func nothingFound() {
    #expect(search("tiels").isEmpty)
    #expect(search("  ").isEmpty)
  }

  /// Both pages built with the index list what they show.
  @Test func pagesNameTheirSettings() {
    let entries = AppearanceSettingsView.searchEntries + WorktreeSettingsView.searchEntries
    #expect(Set(entries.map(\.id)).count == entries.count)
    #expect(search("dark mode", entries: entries).first?.results.map(\.title) == ["Appearance"])
  }

  @Test(.dependencies) func resultOpensPageAndMarksRow() async throws {
    let store = TestStore(initialState: SettingsFeature.State()) { SettingsFeature() }
    let result = try #require(search("archived").first?.results.first)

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
