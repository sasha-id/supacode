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

  @Test func findsTheGroupsAtTheTop() {
    func found(_ query: String) -> [String] {
      SettingsSearch.groups(
        for: query, entries: AgentsSettingsView.searchEntries, shortcuts: ShortcutList(ShortcutKeys(), system: []),
        repositories: []
      )
      .filter { $0.place == .page(.developer) }.flatMap(\.results).map(\.title)
    }
    let titles = ["Pinned", "Needs you", "Failed", "Finished", "Working"].map { "\($0) at the top of the sidebar" }
    #expect(found("top") == titles)
    #expect(found("pin") == titles)
    for (query, title) in zip(["pinned", "question", "failed", "finished", "working"], titles) {
      #expect(found(query) == [title])
    }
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

  /// Only what a repository has of its own, also by its value; everything else is on the global page.
  @Test func whatARepositoryHasOfItsOwnIsFound() {
    let notes = SettingsRepositorySummary(id: "/tmp/notes", name: "notes", isGitRepository: false)
    var atlasSettings = RepositorySettings.default
    atlasSettings.deleteScript = "make clean"
    atlasSettings.archiveScript = "  "
    var ledgerSettings = RepositorySettings.default
    ledgerSettings.mergedWorktreeAction = .delete
    var notesSettings = RepositorySettings.default
    notesSettings.deleteScript = "make clean"
    notesSettings.mergedWorktreeAction = .delete
    func found(_ query: String) -> [SettingsSearch.Group] {
      SettingsSearch.groups(
        for: query, entries: Self.entries, shortcuts: .defaults, repositories: [atlas, ledger, notes],
        repositorySettings: [atlas.id: atlasSettings, ledger.id: ledgerSettings, notes.id: notesSettings]
      ).filter { if case .repository = $0.place { true } else { false } }
    }

    let groups = found("delete")
    #expect(groups.map(\.place) == [.repository(atlas), .repository(ledger), .repository(notes)])
    #expect(
      groups.flatMap(\.results).map(\.title) == [
        "Before deleting", "When a pull request is merged", "Before deleting",
      ])
    #expect(
      groups.flatMap(\.results).map(\.section) == [
        .repositoryScripts(atlas.id), .repository(ledger.id), .repositoryScripts(notes.id),
      ])
    #expect(found("archive").isEmpty)
    #expect(found("remove").map(\.place) == [.repository(notes)])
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
