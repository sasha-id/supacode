import ComposableArchitecture
import CustomDump
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import Sharing
import SupacodeSettingsShared
import Testing

@testable import SupacodeSettingsFeature
@testable import supacode

@MainActor
struct CommandPaletteFeatureTests {
  // MARK: - Opening list

  @Test(.dependencies) func openingListFollowsTheDrawing() {
    var palette = CommandPalette(makeState(pullRequest: makePullRequest()))
    palette.open(recency: ["worktree.toggle-files": 2, "worktree.layout.split-right": 1])

    expectNoDifference(
      palette.rows.filter { !$0.item.title.hasPrefix("Open in ") }.map(\.item.title),
      [
        "Show Files", "Split Right",
        "Open Pull Request", "Rename Branch…", "Reveal in Finder", "Archive Worktree…",
        "New Worktree…", "Go to Worktree…", "Open Repository or Folder…", "Show Notifications", "Settings…",
      ])
    #expect(palette.place == "Repo / feature/tiles")
    #expect(palette.firstChoice == 0)
    #expect(
      palette.rows.indices.filter(palette.startsGroup(at:)).map { palette.rows[$0].group } == [
        .recent, .worktree, .app,
      ])
  }

  @Test(.dependencies) func openHasNoDanger() {
    let palette = CommandPalette(makeState(pullRequest: makePullRequest()))

    #expect(!palette.rows.contains { $0.item.care == .dangerous })
    #expect(!palette.rows.contains { $0.item.title.contains("Delete") || $0.item.title.contains("Merge") })
  }

  @Test(.dependencies) func settingsPagesAreFoundByTyping() {
    var state = makeState()
    state.settings.repositorySummaries = [
      SettingsRepositorySummary(id: "/tmp/other", name: "Other"),
      SettingsRepositorySummary(id: "/tmp/repo", name: "Repo"),
    ]
    var palette = CommandPalette(state)
    #expect(palette.rows.filter { $0.item.title.hasPrefix("Settings") }.map(\.item.title) == ["Settings…"])

    palette.search("settings")
    #expect(
      palette.rows.map(\.item.title) == [
        "Settings…", "Settings for Repo", "Settings: Agents", "Settings: Notifications", "Settings: Terminal",
        "Settings: Worktrees", "Settings: Git Hosting", "Settings: Scripts", "Settings: Shortcuts",
      ])
    #expect(palette.rows[1].item.kind == .openSettingsPage(.repository("/tmp/repo")))
    #expect(palette.firstChoice == 0)
  }

  @Test(.dependencies) func noWorktreeKeepsAppCommands() {
    var palette = CommandPalette(AppFeature.State())
    palette.add([makeGhosttyCommand("Reload Configuration", action: "reload_config")])

    #expect(palette.worktreeID == nil)
    #expect(palette.rows.count == 5)
    #expect(palette.rows.allSatisfy { $0.group == .app })
    #expect(palette.firstChoice == 0)
    palette.search("reload")
    #expect(palette.rows.isEmpty)
  }

  @Test(.dependencies) func recentSkipsDanger() {
    var palette = CommandPalette(makeState(pullRequest: makePullRequest()))
    let careful = ["merge", "close", "archive worktree…"].flatMap { query -> [String] in
      palette.search(query)
      return palette.rows.map(\.id)
    }
    #expect(careful.count == 4)
    var recency = Dictionary(uniqueKeysWithValues: careful.map { ($0, TimeInterval(9)) })
    recency["global.open-settings"] = 5
    palette.search("")
    palette.open(recency: recency)

    #expect(palette.rows.filter { $0.group == .recent }.map(\.id) == ["global.open-settings"])
    // Listed once.
    #expect(palette.rows.filter { $0.id == "global.open-settings" }.count == 1)
  }

  @Test(.dependencies) func aRecentScriptIsNotChosenAtOpening() {
    let script = ScriptDefinition(kind: .deploy, command: "make deploy")
    var state = makeState()
    state.setRepoScriptsForTesting([script])
    var palette = CommandPalette(state)
    palette.open(recency: ["script.\(script.id).run": 2, "global.open-settings": 1])

    #expect(palette.rows[0].item.title == "Run Script: Deploy")
    #expect(palette.firstChoice == 1)
  }

  @Test(.dependencies, arguments: ["toggle window mode", "move to new window"])
  func windowModeIsFoundByBothNames(query: String) {
    var palette = CommandPalette(makeState())
    palette.search(query)

    #expect(palette.rows.first?.item.kind == .toggleWindowMode)
  }

  @Test(.dependencies) func shortcutsFollowTheSettings() throws {
    var state = makeState()
    state.settings.shortcutOverrides[.openSettings] = .disabled
    let palette = CommandPalette(state)

    #expect(palette.rows.first { $0.item.kind == .openSettings }?.key == nil)
    #expect(palette.rows.first { $0.item.kind == .openRepository }?.key == "⇧⌘O")
  }

  // MARK: - Commands of the worktree

  @Test(.dependencies) func scripts() {
    let run = ScriptDefinition(kind: .run, command: "make run")
    let test = ScriptDefinition(kind: .test, command: "make test")
    let empty = ScriptDefinition(kind: .lint, command: "  ")
    var state = makeState()
    state.setRepoScriptsForTesting([run, test, empty])

    var palette = CommandPalette(state)
    let listed = palette.rows.filter { $0.item.title.contains("Script") }
    #expect(listed.map(\.item.title) == ["Run Script", "Run Script: Test"])
    #expect(listed.map(\.key) == ["⌘R", nil])
    palette.search("configure")
    #expect(palette.rows.map(\.item.title) == ["Configure Script: Lint"])
  }

  @Test(.dependencies) func scriptsWaitUntilTheRepositorysOwnAreRead() {
    var state = makeState()
    state.globalScripts = [ScriptDefinition(kind: .run, command: "make run")]

    #expect(!CommandPalette(state).rows.contains { $0.item.title.contains("Script") })
  }

  @Test(.dependencies) func mainWorktreeIsNeitherArchivedNorRenamedInTheSidebar() {
    var palette = CommandPalette(makeState(selecting: "main"))

    #expect(!palette.rows.contains { $0.item.title == "Archive Worktree…" })
    #expect(palette.rows.contains { $0.item.title == "Rename Branch…" })
    palette.search("rename")
    #expect(palette.rows.map(\.item.title) == ["Rename Branch…", "Rename Repository in Sidebar"])
  }

  @Test(.dependencies) func detachedHeadHasNoBranchToRename() {
    let root = "/tmp/repo"
    let detached = Worktree(
      id: WorktreeID("\(root)/detached"), name: "detached", detail: "",
      workingDirectory: URL(fileURLWithPath: "\(root)/detached"), repositoryRootURL: URL(fileURLWithPath: root),
      isAttached: false)
    let palette = CommandPalette(makeState([detached], selecting: "detached"))

    #expect(palette.worktreeID == detached.id)
    #expect(!palette.rows.contains { $0.item.title == "Rename Branch…" })
  }

  @Test(.dependencies) func aFolderHasNoBranchAndNoPullRequest() {
    let root = URL(fileURLWithPath: "/tmp/notes")
    let folder = Worktree(
      id: Repository.folderWorktreeID(for: root), name: "notes", detail: "", workingDirectory: root,
      repositoryRootURL: root)
    let repository = Repository(
      id: RepositoryID(root.path(percentEncoded: false)), rootURL: root, name: "notes",
      worktrees: IdentifiedArray(uniqueElements: [folder]), isGitRepository: false)
    var repositories = RepositoriesFeature.State(reconciledRepositories: [repository])
    repositories.selection = .worktree(folder.id)
    repositories.applyPostReduceCacheRecomputes()
    var palette = CommandPalette(AppFeature.State(repositories: repositories))

    #expect(palette.place == "notes")
    let titles = palette.rows.map(\.item.title)
    #expect(titles.contains("Reveal in Finder"))
    #expect(Set(titles).isDisjoint(with: ["Open Pull Request", "Rename Branch…", "Archive Worktree…"]))
    palette.search("rename")
    #expect(palette.rows.map(\.item.title) == ["Rename in Sidebar"])
  }

  // MARK: - Pull request

  @Test(.dependencies) func runningChecksText() {
    let passed = ForgePullRequestStatusCheck(status: "COMPLETED", conclusion: "SUCCESS", state: nil)
    let running = ForgePullRequestStatusCheck(status: "IN_PROGRESS", conclusion: nil, state: nil)

    #expect(mergeRow(checks: [passed])?.item.note == "Checks passed")
    #expect(mergeRow(checks: [passed, running])?.item.note == "Checks still running")
    // Nothing is known, so nothing is said.
    #expect(mergeRow(checks: [])?.item.note == nil)
    #expect(mergeRow(checks: [])?.item.title == "Merge Pull Request #315…")
    #expect(mergeRow(checks: [])?.item.subtitle == "Upgrade the build tools")
  }

  @Test(.dependencies) func mergeIsNotOfferedWhileBlockedOrDraft() {
    let failed = ForgePullRequestStatusCheck(
      detailsUrl: "https://example.com/check/1", status: "COMPLETED", conclusion: "FAILURE", state: nil)

    #expect(mergeRow(checks: [failed]) == nil)
    var palette = CommandPalette(makeState(pullRequest: makePullRequest(isDraft: true)))
    palette.search("merge")
    #expect(!palette.rows.contains { $0.item.care == .dangerous })
    // Not known yet is no block.
    palette = CommandPalette(makeState(pullRequest: makePullRequest(mergeable: "UNKNOWN")))
    palette.search("merge")
    #expect(palette.rows.map(\.item.title) == ["Merge Pull Request #315…"])
  }

  @Test(.dependencies) func failedChecksAreFoundByTyping() {
    let failed = ForgePullRequestStatusCheck(
      detailsUrl: "https://example.com/check/1", status: "COMPLETED", conclusion: "FAILURE", state: nil)
    var palette = CommandPalette(makeState(pullRequest: makePullRequest(checks: [failed])))

    palette.search("fail")
    #expect(
      palette.rows.map(\.item.title) == [
        "Copy Failing Job URL", "Copy CI Failure Logs", "Re-run Failed Jobs", "Open Failing Check Details",
      ])
  }

  @Test(.dependencies) func aMergedPullRequestCannotBeClosed() {
    var palette = CommandPalette(makeState(pullRequest: makePullRequest(state: .merged)))

    #expect(palette.rows.contains { $0.item.title == "Open Pull Request" })
    palette.search("pull request #")
    #expect(palette.rows.isEmpty)
  }

  // MARK: - Typing

  @Test(.dependencies) func ghosttyCommandsLast() {
    var palette = CommandPalette(makeState(pullRequest: makePullRequest()))
    palette.add([
      makeGhosttyCommand("Open Configuration", action: "open_config"),
      // The app has its own.
      makeGhosttyCommand("Open Split", action: "new_split:right"),
    ])
    #expect(!palette.rows.contains { $0.group == .terminal })

    palette.search("open")
    #expect(palette.rows.last?.item.title == "Open Configuration")
    #expect(palette.rows.last?.group == .terminal)
    #expect(palette.rows.filter { $0.group == .terminal }.count == 1)
    #expect(palette.rows.contains { $0.item.title == "Open Pull Request" })
    #expect(palette.firstChoice == 0)
  }

  @Test(.dependencies) func titlesThatBeginWithTheWordComeFirstInTheirGroup() {
    var palette = CommandPalette(makeState())

    palette.search("split")
    let titles = palette.rows.map(\.item.title)
    #expect(titles.prefix(4) == ["Split Right", "Split Left", "Split Down", "Split Up"])
    #expect(titles.contains("Focus Split Right"))
  }

  @Test(.dependencies) func everyWordHasToOccur() {
    var palette = CommandPalette(makeState())

    palette.search("  right FOCUS ")
    #expect(palette.rows.map(\.item.title) == ["Focus Split Right"])
    palette.search("no such command")
    #expect(palette.rows.isEmpty)
    #expect(palette.firstChoice == nil)
    palette.search(" ")
    #expect(palette.rows.first?.group == .worktree)
  }

  @Test(.dependencies) func scatteredLettersNeverBringUpMerging() {
    var palette = CommandPalette(makeState(pullRequest: makePullRequest()))

    palette.search("splrgt")
    #expect(palette.rows.map(\.item.title).contains("Split Right"))
    palette.search("mrgpll")
    #expect(palette.rows.isEmpty)
  }

  @Test(.dependencies) func whatEndsSomethingIsNeverChosen() {
    let script = ScriptDefinition(kind: .run, command: "make run")
    var state = makeState(pullRequest: makePullRequest(isDraft: true))
    state.setRepoScriptsForTesting([script])
    state.repositories.sidebarItems[id: Self.featureID]?.runningScripts = [
      .init(id: script.id, tint: .green)
    ]
    state.repositories.applyPostReduceCacheRecomputes()
    var palette = CommandPalette(state)
    palette.add([
      makeGhosttyCommand("Close Terminal", action: "close_surface"), makeGhosttyCommand("Quit", action: "quit"),
    ])

    let best = [
      "close": "Close Tab", "close terminal": "Close Terminal", "close pull": "Close Pull Request #315…",
      "stop": "Stop Script", "archive worktree…": "Archive Worktree…", "quit": "Quit",
    ]
    for (query, title) in best {
      palette.search(query)
      #expect(palette.rows.first?.item.title == title)
      #expect(palette.firstChoice == nil, "\(query)")
    }
    // These end nothing.
    palette.search("mark")
    #expect(palette.firstChoice == 0)
  }

  @Test(.dependencies) func noShellStartsInAMissingFolder() {
    let root = "/tmp/repo"
    let missing = Worktree(
      id: WorktreeID("\(root)/missing"), name: "missing", detail: "",
      workingDirectory: URL(fileURLWithPath: "\(root)/missing"), repositoryRootURL: URL(fileURLWithPath: root),
      isMissing: true)
    var palette = CommandPalette(makeState([missing], selecting: "missing"))
    palette.add([makeGhosttyCommand("Reload Configuration", action: "reload_config")])
    #expect(palette.worktreeID == missing.id)

    for query in ["new terminal tab", "split right", "split down", "reload configuration"] {
      palette.search(query)
      #expect(!palette.rows.contains { $0.item.title.lowercased() == query })
    }
    // Its open tabs can still be closed.
    palette.search("close tab")
    #expect(palette.rows.map(\.item.title) == ["Close Tab"])
  }

  // MARK: - Reducer

  @Test(.dependencies) func mergeTypedNotChosen() async {
    let store = makeStore(pullRequest: makePullRequest())

    await store.send(.binding(.set(\.query, "merge")))
    #expect(store.state.commands.rows.count == 1)
    #expect(store.state.selectedIndex == nil)
    await store.send(.moveSelection(.downSelection))
    #expect(store.state.selectedIndex == 0)
    await store.send(.activateSelectedCommand)
    await store.receive(.delegate(.run(.pullRequest(Self.featureID, .merge), seenIn: Self.featureID)))
    // Its use is not remembered.
    #expect(store.state.recencyByItemID.isEmpty)
    #expect(!store.state.isPresented)
  }

  /// Return can come before a view has drawn the new rows.
  @Test(.dependencies) func returnRightAfterTypingRunsWhatIsListedNow() async {
    let store = makeStore()

    await store.send(.binding(.set(\.query, "split down")))
    await store.send(.activateSelectedCommand)
    await store.receive(.delegate(.run(.layoutCommand(.splitDown), seenIn: Self.featureID)))
  }

  @Test(.dependencies) func aClickOnARowThatIsGoneDoesNothing() async {
    let store = makeStore()

    await store.send(.binding(.set(\.query, "split down")))
    await store.send(.activateCommand("global.open-settings"))
    #expect(store.state.isPresented)
    #expect(store.state.recencyByItemID.isEmpty)
    await store.finish()
  }

  @Test(.dependencies) func activatingRemembersAndCloses() async {
    let store = makeStore()

    await store.send(.activateCommand("global.open-settings"))
    await store.receive(.delegate(.run(.openSettings, seenIn: nil)))
    #expect(store.state.recencyByItemID == ["global.open-settings": 1_000])
    #expect(store.state.commands == CommandPalette())
    // What was used is on top the next time.
    @Shared(.appStorage("commandPaletteItemRecency")) var recency: [String: Double] = [:]
    #expect(recency == ["global.open-settings": 1_000])
  }

  @Test(.dependencies) func movingWrapsAround() async {
    let store = makeStore()
    let last = store.state.commands.rows.count - 1

    await store.send(.binding(.set(\.query, "")))
    #expect(store.state.selectedIndex == 0)
    await store.send(.moveSelection(.upSelection))
    #expect(store.state.selectedIndex == last)
    await store.send(.moveSelection(.downSelection))
    #expect(store.state.selectedIndex == 0)
  }

  @Test(.dependencies) func terminalCommandsJoinWhatIsTyped() async {
    let store = makeStore()

    await store.send(.binding(.set(\.query, "reload")))
    #expect(store.state.selectedIndex == nil)
    await store.send(.terminalCommandsLoaded([makeGhosttyCommand("Reload Configuration", action: "reload_config")]))
    #expect(store.state.commands.rows.map(\.item.title) == ["Reload Configuration"])
    #expect(store.state.selectedIndex == 0)
  }

  @Test(.dependencies) func everythingThatCanBeRecentIsRetained() {
    let script = ScriptDefinition(kind: .run, command: "make run")
    let failed = ForgePullRequestStatusCheck(
      detailsUrl: "https://example.com/check/1", status: "COMPLETED", conclusion: "FAILURE", state: nil)
    var state = makeState(pullRequest: makePullRequest(checks: [failed]))
    state.setRepoScriptsForTesting([script])
    state.settings.repositorySummaries = [SettingsRepositorySummary(id: "/tmp/repo", name: "Repo")]
    var palette = CommandPalette(state)
    // Every title has a vowel.
    let listed = ["a", "e", "i", "o"].flatMap { letter -> [String] in
      palette.search(letter)
      return palette.rows.filter { $0.item.care <= .remembered && !$0.id.hasPrefix("debug") }.map(\.id)
    }
    let retained = CommandPaletteFeature.recencyRetentionIDs(from: state.repositories.repositories, scripts: [script])

    #expect(Set(listed).isSubset(of: retained))
  }

  // MARK: - Panel

  @Test func itemsByMode() {
    let state = RepositoriesFeature.State(
      reconciledRepositories: [
        makeRepository(
          rootPath: "/tmp/repo", name: "Repo",
          worktrees: [makeWorktree(id: "/tmp/repo/main", name: "main", repoRoot: "/tmp/repo")])
      ])

    #expect(CommandPaletteFeature.items(in: .commands, from: state) == .commands([]))
    // Only the states: the rows are fixed while the switcher is open.
    #expect(
      CommandPaletteFeature.items(in: .worktreeSwitcher, from: state)
        == .worktrees([WorktreeID("/tmp/repo/main"): .idle]))
  }

  @Test func togglePresentInMode_sameModeWhilePresentedDismisses() async {
    let store = TestStore(
      initialState: CommandPaletteFeature.State(
        isPresented: true, mode: .worktreeSwitcher, query: "feat", selectedIndex: 2
      )
    ) {
      CommandPaletteFeature()
    }
    // Re-pressing the shortcut that opened the palette closes it, and the dismiss
    // delegate hands focus back to the terminal.
    await store.send(.togglePresentInMode(.worktreeSwitcher))
    await store.receive(\.setPresented) {
      $0.isPresented = false
      $0.mode = .commands
      $0.query = ""
      $0.selectedIndex = nil
    }
    await store.receive(\.delegate.dismissedWithoutSelection)
  }

  @Test func togglePresentInMode_switchingModeWhilePresentedResets() async {
    let store = TestStore(
      initialState: CommandPaletteFeature.State(
        isPresented: true, mode: .commands, query: "x", selectedIndex: 3
      )
    ) {
      CommandPaletteFeature()
    }
    // Switching mode while open clears the query and selection and swaps the surface.
    // No dismiss delegate: the panel stays key, so the terminal must not steal focus.
    await store.send(.togglePresentInMode(.worktreeSwitcher)) {
      $0.mode = .worktreeSwitcher
      $0.query = ""
      $0.selectedIndex = nil
    }
  }

  @Test func togglePresentInMode_userKeystrokeSequence() async {
    let store = TestStore(initialState: CommandPaletteFeature.State()) {
      CommandPaletteFeature()
    }
    // ⌘P opens the worktree switcher.
    await store.send(.togglePresentInMode(.worktreeSwitcher)) {
      $0.isPresented = true
      $0.mode = .worktreeSwitcher
    }
    // ⌘⇧P switches to the command palette without closing.
    await store.send(.togglePresentInMode(.commands)) {
      $0.mode = .commands
    }
    // ⌘⇧P again closes it.
    await store.send(.togglePresentInMode(.commands))
    await store.receive(\.setPresented) {
      $0.isPresented = false
    }
    await store.receive(\.delegate.dismissedWithoutSelection)
    // ⌘P reopens the worktree switcher.
    await store.send(.togglePresentInMode(.worktreeSwitcher)) {
      $0.isPresented = true
      $0.mode = .worktreeSwitcher
    }
    // ⌘P again closes it.
    await store.send(.togglePresentInMode(.worktreeSwitcher))
    await store.receive(\.setPresented) {
      $0.isPresented = false
      $0.mode = .commands
    }
    await store.receive(\.delegate.dismissedWithoutSelection)
  }

  @Test func togglePresentInMode_whenClosedOpensInThatMode() async {
    let store = TestStore(initialState: CommandPaletteFeature.State()) {
      CommandPaletteFeature()
    }

    await store.send(.togglePresentInMode(.worktreeSwitcher)) {
      $0.isPresented = true
      $0.mode = .worktreeSwitcher
    }
  }

  @Test func togglePresentInMode_whenClosedInTheSameModeStillOpens() async {
    // Every dismiss resets the mode to `.commands`, so a closed palette usually already
    // sits in the mode being asked for. Closed must always open, never toggle off.
    let store = TestStore(initialState: CommandPaletteFeature.State(mode: .commands)) {
      CommandPaletteFeature()
    }

    await store.send(.togglePresentInMode(.commands)) {
      $0.isPresented = true
    }
  }

  @Test func setPresented_falseFromPresentedEmitsDismissedDelegate() async {
    let store = TestStore(
      initialState: CommandPaletteFeature.State(isPresented: true, mode: .worktreeSwitcher)
    ) {
      CommandPaletteFeature()
    }

    await store.send(.setPresented(false)) {
      $0.isPresented = false
      $0.mode = .commands
    }
    await store.receive(\.delegate.dismissedWithoutSelection)
  }

  @Test func setPresented_falseFromNotPresentedDoesNotEmitDelegate() async {
    let store = TestStore(initialState: CommandPaletteFeature.State()) {
      CommandPaletteFeature()
    }
    await store.send(.setPresented(false))
  }

  // MARK: - Helpers

  private static let featureID = WorktreeID("/tmp/repo/feature")

  /// The main worktree and one for "feature/tiles", which is selected.
  private func makeState(
    _ others: [Worktree] = [], selecting name: String = "feature", pullRequest: ForgePullRequest? = nil
  ) -> AppFeature.State {
    let root = "/tmp/repo"
    let main = makeWorktree(id: root, name: "main", repoRoot: root)
    let feature = makeWorktree(id: Self.featureID.rawValue, name: "feature/tiles", repoRoot: root)
    let repository = makeRepository(rootPath: root, name: "Repo", worktrees: [main, feature] + others)
    var repositories = RepositoriesFeature.State(reconciledRepositories: [repository])
    let selected = name == "main" ? main.id : WorktreeID("\(root)/\(name)")
    repositories.setWorktreeInfoForTesting(id: selected, pullRequest: pullRequest)
    repositories.selection = .worktree(selected)
    repositories.applyPostReduceCacheRecomputes()
    return AppFeature.State(repositories: repositories)
  }

  private func mergeRow(checks: [ForgePullRequestStatusCheck]) -> CommandPalette.Row? {
    var palette = CommandPalette(makeState(pullRequest: makePullRequest(checks: checks)))
    palette.search("merge")
    return palette.rows.first { $0.item.kind == .pullRequest(Self.featureID, .merge) }
  }

  private func makeStore(pullRequest: ForgePullRequest? = nil) -> TestStoreOf<CommandPaletteFeature> {
    var state = CommandPaletteFeature.State(isPresented: true)
    state.commands = CommandPalette(makeState(pullRequest: pullRequest))
    let store = TestStore(initialState: state) {
      CommandPaletteFeature()
    } withDependencies: {
      $0.date.now = Date(timeIntervalSince1970: 1_000)
    }
    store.exhaustivity = .off
    return store
  }
}

extension AppFeature.State {
  fileprivate mutating func setRepoScriptsForTesting(_ scripts: [ScriptDefinition]) {
    guard let source = selectedRepositorySettingsKeyID else { return }
    loadedRepoScripts = LoadedRepositoryScripts(source: source, scripts: scripts)
  }
}

private func makeGhosttyCommand(_ title: String, action: String) -> GhosttyCommand {
  GhosttyCommand(title: title, description: "", action: action, actionKey: action)
}

private func makeWorktree(
  id: String,
  name: String,
  repoRoot: String
) -> Worktree {
  Worktree(
    id: WorktreeID(id),
    name: name,
    detail: "detail",
    workingDirectory: URL(fileURLWithPath: id),
    repositoryRootURL: URL(fileURLWithPath: repoRoot)
  )
}

private func makeRepository(
  rootPath: String,
  name: String,
  worktrees: [Worktree]
) -> Repository {
  let rootURL = URL(fileURLWithPath: rootPath)
  return Repository(
    id: RepositoryID(rootURL.path(percentEncoded: false)),
    rootURL: rootURL,
    name: name,
    worktrees: IdentifiedArray(uniqueElements: worktrees)
  )
}

private func makePullRequest(
  state: PullRequestState = .open,
  isDraft: Bool = false,
  mergeable: String? = "MERGEABLE",
  checks: [ForgePullRequestStatusCheck] = []
) -> ForgePullRequest {
  ForgePullRequest(
    number: 315,
    title: "Upgrade the build tools",
    state: state,
    additions: 0,
    deletions: 0,
    isDraft: isDraft,
    reviewDecision: nil,
    mergeable: mergeable,
    mergeStateStatus: nil,
    updatedAt: nil,
    mergedAt: nil,
    url: "https://example.com/pull/1",
    headRefName: "feature/tiles",
    baseRefName: "main",
    commitsCount: 1,
    authorLogin: "khoi",
    statusCheckRollup: checks.isEmpty ? nil : ForgePullRequestStatusCheckRollup(checks: checks),
    mergeQueueEntry: nil
  )
}
