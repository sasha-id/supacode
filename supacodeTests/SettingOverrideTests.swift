import Clocks
import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Sharing
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared

@MainActor
struct SettingOverrideTests {
  private typealias PageStore = TestStore<RepositorySettingsFeature.State, RepositorySettingsFeature.Action>

  private let rootURL = URL(filePath: "/tmp/override-\(UUID().uuidString)")
  private let storage = RepositoryLocalSettingsTestStorage()

  private var fileURL: URL { SupacodePaths.repositorySettingsURL(for: rootURL) }

  private var overridden: RepositorySettings {
    RepositorySettings(
      setupScript: "npm ci", archiveScript: "", deleteScript: "", openFileScript: "nvim", runScript: "npm start",
      scripts: [ScriptDefinition(kind: .run, command: "npm start")],
      openActionID: OpenWorktreeAction.xcode.settingsID, worktreeBaseRef: "develop",
      copyIgnoredOnWorktreeCreate: true, copyUntrackedOnWorktreeCreate: false, pullRequestMergeStrategy: .squash)
  }

  private func makeStore(
    _ settings: RepositorySettings, host: RemoteHost? = nil, clock: TestClock<Duration> = TestClock()
  ) -> PageStore {
    let store = TestStore(
      initialState: RepositorySettingsFeature.State(rootURL: rootURL, host: host, settings: settings)
    ) {
      RepositorySettingsFeature()
    } withDependencies: {
      $0.repositoryLocalSettingsStorage = storage.storage
      $0.continuousClock = clock
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    return store
  }

  private func save(_ settings: RepositorySettings) throws {
    try storage.save(JSONEncoder().encode(settings), at: fileURL)
  }

  private func written() throws -> [String: Any] {
    let data = try #require(storage.data(at: fileURL))
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  @Test func sameValueAsGlobalIsStillOverridden() {
    var state = RepositorySettingsFeature.State(
      rootURL: rootURL, settings: .default, globalPullRequestMergeStrategy: .squash)
    #expect(SettingOverride.overridden(in: state).isEmpty)
    state.settings.pullRequestMergeStrategy = .squash
    #expect(SettingOverride.overridden(in: state) == [.mergeMethod])
  }

  @Test func overriddenCount() {
    var state = RepositorySettingsFeature.State(rootURL: rootURL, settings: overridden)
    #expect(SettingOverride.overridden(in: state) == [.copy, .mergeMethod, .editor, .openFiles])
    // Nothing is copied into the worktrees of a bare repository.
    state.isBareRepository = true
    #expect(SettingOverride.overridden(in: state) == [.mergeMethod, .editor, .openFiles])
    state.settings.openActionID = "an app nobody knows"
    #expect(SettingOverride.overridden(in: state) == [.mergeMethod, .openFiles])
  }

  @Test(.dependencies) func resetRemovesOnlyItsKey() async throws {
    try save(overridden)
    let before = try written()
    let store = makeStore(overridden)

    await store.send(.reset(.mergeMethod))

    let after = try written()
    #expect(after["pullRequestMergeStrategy"] == nil)
    #expect(Set(before.keys).subtracting(after.keys) == ["pullRequestMergeStrategy"])
    let settings = try JSONDecoder().decode(RepositorySettings.self, from: #require(storage.data(at: fileURL)))
    var expected = overridden
    expected.pullRequestMergeStrategy = nil
    expected.scripts = settings.scripts
    #expect(settings == expected)
  }

  @Test(.dependencies) func resetAllKeepsScripts() async throws {
    let settings = overridden
    try save(settings)
    let store = makeStore(settings)

    await store.send(.resetAll) { $0.question = .reset([.copy, .mergeMethod, .editor], seen: settings) }
    await store.send(.questionAnswered(false)) { $0.question = nil }
    #expect(store.state.settings == settings)

    await store.send(.resetAll)
    await store.send(.questionAnswered(true))
    let result = store.state.settings
    #expect(SettingOverride.overridden(in: store.state) == [.openFiles])
    #expect(result.scripts == settings.scripts)
    #expect(result.setupScript == "npm ci")
    #expect(result.openFileScript == "nvim")
    #expect(result.worktreeBaseRef == "develop")
  }

  @Test(.dependencies) func resettingTheScriptForFilesAsks() async throws {
    let store = makeStore(overridden)
    await store.send(.reset(.openFiles)) { $0.question = .remove(.openFile(command: "nvim")) }
    #expect(store.state.settings.openFileScript == "nvim")
    await store.send(.questionAnswered(true))
    #expect(store.state.settings.openFileScript.isEmpty)
  }

  @Test(.dependencies) func brokenFileIsNeverWritten() async throws {
    let broken = Data("{\n  \"setupScript\": \"npm ci\",\n<<<<<<< HEAD\n}".utf8)
    try storage.save(broken, at: fileURL)
    let store = makeStore(overridden)

    await store.send(.binding(.set(\.settings.setupScript, "rm -rf node_modules")))
    await store.send(.saveTypedText)
    await store.send(.reset(.copy))

    #expect(store.state.file == .broken("supacode.json has a mistake in line 3", usesLastGood: false))
    #expect(store.state.settings == store.state.savedSettings)
    #expect(storage.data(at: fileURL) == broken)
    #expect(storage.saveCount == 0)
    @Shared(.settingsFile) var settingsFile
    #expect(settingsFile.repositories[RepositorySettingsKey(rootURL: rootURL).repositoryID] == nil)
  }

  @Test(arguments: [
    ("{\n  \"scripts\": [],\n  oops\n}", "supacode.json has a mistake in line 3"),
    ("{\n  \"setupScript\": 7\n}", "supacode.json has a wrong value for “setupScript”"),
    ("{\n  \"setupScript\": \"npm ci\"", "supacode.json is not complete"),
  ])
  func brokenFileNamesLine(text: String, problem: String) throws {
    let error = try #require(throws: DecodingError.self) {
      try JSONDecoder().decode(RepositorySettings.self, from: Data(text.utf8))
    }
    #expect(RepositorySettingsFile.problem(in: error) == problem)
  }

  @Test(.dependencies) func repairedFileIsReadWhenTheWindowIsUsedAgain() async throws {
    try storage.save(Data("{".utf8), at: fileURL)
    let store = makeStore(.default)
    await store.send(.windowActivated)
    await store.receive(\.fileRead)
    #expect(store.state.file?.isBroken == true)

    let settings = overridden
    try save(settings)
    await store.send(.windowActivated)
    await store.receive(\.fileRead)
    #expect(store.state.file == .shared)
    #expect(store.state.settings == settings)
  }

  @Test(.dependencies) func lateReadKeepsAnEdit() async throws {
    try save(.default)
    let store = makeStore(.default)
    await store.send(.binding(.set(\.settings.setupScript, "npm ci")))
    await store.send(.saveTypedText)
    await store.send(.fileRead(.default, .shared, since: .default))
    #expect(store.state.settings.setupScript == "npm ci")
  }

  @Test(.dependencies) func failedSaveIsShownAndTriedAgain() async throws {
    try save(.default)
    let store = makeStore(.default)
    let reading = storage.storage
    store.dependencies.repositoryLocalSettingsStorage = RepositoryLocalSettingsStorage(
      load: reading.load, save: { _, _ in throw CocoaError(.fileWriteNoPermission) })
    await store.send(.binding(.set(\.settings.setupScript, "npm ci")))
    await store.send(.saveTypedText)
    #expect(store.state.hasFailedToSave)
    #expect(store.state.settings.setupScript == "npm ci")
    // The same text again is no edit: "Not saved" stays.
    await store.send(.binding(.set(\.settings.setupScript, "npm ci")))
    #expect(store.state.saving == .failed)

    store.dependencies.repositoryLocalSettingsStorage = storage.storage
    await store.send(.binding(.set(\.settings.archiveScript, "make stop")))
    await store.send(.saveTypedText)
    #expect(!store.state.hasFailedToSave)
    #expect(try written()["setupScript"] as? String == "npm ci")
  }

  @Test(.dependencies) func fastTypingWritesOnce() async throws {
    try save(.default)
    let clock = TestClock()
    let store = makeStore(.default, clock: clock)
    for text in ["n", "np", "npm", "npm ci"] {
      await store.send(.binding(.set(\.settings.setupScript, text)))
      await clock.advance(by: .milliseconds(100))
    }
    #expect(storage.saveCount == 0)
    #expect(store.state.saving == .pending)

    await clock.advance(by: .milliseconds(500))
    await store.receive(\.saveTypedText)
    await store.receive(\.delegate, .settingsChanged(rootURL, host: nil, editorChanged: false))
    #expect(storage.saveCount == 1)
    #expect(store.state.saving == .saved)
    #expect(try written()["setupScript"] as? String == "npm ci")
  }

  @Test(.dependencies) func readingTheFileKeepsWhatIsBeingTyped() async throws {
    let store = makeStore(.default)
    await store.send(.binding(.set(\.settings.setupScript, "npm ci")))
    var pulled = RepositorySettings.default
    pulled.archiveScript = "make stop"
    await store.send(.fileRead(pulled, .shared, since: .default))
    #expect(store.state.settings.setupScript == "npm ci")
    #expect(store.state.settings.archiveScript == "make stop")
  }

  @Test(.dependencies) func aValueChangedSinceTheQuestionStays() async throws {
    let settings = overridden
    try save(settings)
    let store = makeStore(settings)
    await store.send(.resetAll)
    var pulled = settings
    pulled.pullRequestMergeStrategy = .rebase
    try save(pulled)
    await store.send(.questionAnswered(true))
    #expect(store.state.settings.pullRequestMergeStrategy == .rebase)
    #expect(store.state.settings.copyIgnoredOnWorktreeCreate == nil)

    let script = settings.scripts[0]
    await store.send(.removeScript(script.id))
    pulled.scripts = [ScriptDefinition(kind: .run, command: "npm run dev")]
    try save(pulled)
    await store.send(.questionAnswered(true))
    #expect(store.state.settings.scripts == pulled.scripts)
  }

  @Test(.dependencies) func renamingAScriptKeepsItsCommandFromTheFile() async throws {
    var settings = RepositorySettings.default
    settings.scripts = [
      ScriptDefinition(kind: .custom, name: "Web", command: "npm start"),
      ScriptDefinition(kind: .test, command: "npm test"),
    ]
    try save(settings)
    let store = makeStore(settings)
    await store.send(.binding(.set(\.settings.scripts[0].name, "Site")))
    var pulled = settings
    pulled.scripts[0].command = "npm run dev"
    pulled.scripts[0].tintColor = .teal
    pulled.scripts.remove(at: 1)
    try save(pulled)
    await store.send(.saveTypedText)

    pulled.scripts[0].name = "Site"
    #expect(store.state.settings.scripts == pulled.scripts)
    let file = try JSONDecoder().decode(RepositorySettings.self, from: #require(storage.data(at: fileURL)))
    #expect(file.scripts == pulled.scripts)
  }

  @Test(.dependencies) func resetCancelsAFolderCheck() async throws {
    let store = makeStore(overridden)
    await store.send(.worktreeFolderEntered("/tmp"))
    await store.send(.reset(.folder))
    await store.finish()
    #expect(store.state.settings.worktreeBaseDirectoryPath == nil)
  }

  @Test(.dependencies) func scriptsPageStartsNoGit() async {
    let store = makeStore(.default)
    let asked = LockIsolated(false)
    store.dependencies[RepositorySettingsGitClient.self].isBareRepository = { _, _ in
      asked.setValue(true)
      return false
    }
    await store.send(.task)
    await store.finish()
    #expect(!asked.value)
  }

  @Test(.dependencies) func unusableFolderIsNotSaved() async throws {
    let store = makeStore(.default)
    await store.send(.worktreeFolderEntered("/dev/null/worktrees"))
    await store.receive(\.worktreeFolderChecked)
    #expect(store.state.refusedWorktreeFolder != nil)
    #expect(store.state.settings.worktreeBaseDirectoryPath == nil)
  }

  @Test(.dependencies) func branchesComeFromTheMachineOfTheRepository() async {
    let host = RemoteHost(alias: "build-box")
    let store = makeStore(.default, host: host)
    store.dependencies[RepositorySettingsGitClient.self] = RepositorySettingsGitClient(
      isBareRepository: { _, asked in
        guard asked == host else { throw CocoaError(.fileNoSuchFile) }
        return false
      },
      branchRefs: { _, _ in ["origin/main"] }, automaticWorktreeBaseRef: { _, _ in "origin/main" })
    await store.send(.loadBranches)
    await store.receive(\.branchDataLoaded)
    #expect(store.state.branches == .loaded(["origin/main"]))
    #expect(store.state.defaultWorktreeBaseRef == "origin/main")

    store.dependencies[RepositorySettingsGitClient.self].branchRefs = { _, _ in throw CocoaError(.fileNoSuchFile) }
    await store.send(.loadBranches)
    await store.receive(\.branchDataFailed)
    #expect(store.state.branches == .failed)
  }
}
