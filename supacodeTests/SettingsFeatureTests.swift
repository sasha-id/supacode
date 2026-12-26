import Carbon.HIToolbox
import ComposableArchitecture
import CustomDump
import DependenciesTestSupport
import Foundation
import Sharing
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct SettingsFeatureTests {
  @Test(.dependencies) func loadSettings() async {
    let loaded = GlobalSettings(
      appearanceMode: .dark,
      defaultEditorID: OpenWorktreeAction.automaticSettingsID,
      inAppNotificationsEnabled: false,
      systemNotificationsEnabled: true,
      githubIntegrationEnabled: true,
      deleteBranchOnDeleteWorktree: false,
      mergedWorktreeAction: .archive,
      promptForWorktreeCreation: true,
      terminalThemeSyncEnabled: false,
      automatedActionPolicy: .never,
      confirmCloseSurface: false,
    )
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = loaded }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    } withDependencies: {
      $0[CLIInstallerClient.self].checkInstalled = { false }
    }

    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.task)
    await store.receive(\.settingsLoaded) {
      $0.appearanceMode = .dark
      $0.defaultEditorID = OpenWorktreeAction.automaticSettingsID
      $0.inAppNotificationsEnabled = false
      $0.systemNotificationsEnabled = true
      $0.githubIntegrationEnabled = true
      $0.deleteBranchOnDeleteWorktree = false
      $0.mergedWorktreeAction = .archive
      $0.promptForWorktreeCreation = true
      $0.fetchOriginBeforeWorktreeCreation = true
      $0.terminalThemeSyncEnabled = false
      $0.automatedActionPolicy = .never
      $0.confirmCloseSurface = false
    }
    await store.skipReceivedActions()
    receiveStartupHookChecks(from: store)
  }

  @Test(.dependencies) func savesUpdatesChanges() async {
    let initialSettings = GlobalSettings(
      appearanceMode: .system,
      defaultEditorID: OpenWorktreeAction.automaticSettingsID,
      inAppNotificationsEnabled: false,
      systemNotificationsEnabled: false,
      githubIntegrationEnabled: true,
      deleteBranchOnDeleteWorktree: true,
      mergedWorktreeAction: .ignore,
      promptForWorktreeCreation: false
    )
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = initialSettings }

    let store = TestStore(initialState: SettingsFeature.State(settings: initialSettings)) {
      SettingsFeature()
    }

    await store.send(.binding(.set(\.appearanceMode, .light))) {
      $0.appearanceMode = .light
    }
    let expectedSettings = GlobalSettings(
      appearanceMode: .light,
      defaultEditorID: initialSettings.defaultEditorID,
      inAppNotificationsEnabled: initialSettings.inAppNotificationsEnabled,
      systemNotificationsEnabled: initialSettings.systemNotificationsEnabled,
      githubIntegrationEnabled: initialSettings.githubIntegrationEnabled,
      deleteBranchOnDeleteWorktree: initialSettings.deleteBranchOnDeleteWorktree,
      mergedWorktreeAction: initialSettings.mergedWorktreeAction,
      promptForWorktreeCreation: initialSettings.promptForWorktreeCreation
    )
    await store.receive(\.delegate.settingsChanged)

    expectNoDifference(settingsFile.global, expectedSettings)
  }

  @Test(.dependencies) func togglingTerminalHibernationPersistsChanges() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }

    await store.send(.binding(.set(\.terminalHibernationEnabled, false))) {
      $0.terminalHibernationEnabled = false
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.terminalHibernationEnabled == false)
  }

  @Test(.dependencies) func chromeTextSizePersistsChanges() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }

    await store.send(.binding(.set(\.chromeTextSize, .extraLarge))) {
      $0.chromeTextSize = .extraLarge
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.chromeTextSize == .extraLarge)
  }

  @Test(.dependencies) func settingsLoadedAppliesChromeTextSize() async {
    // The write path is covered above; this covers the read side, that a size
    // on disk reaches feature state instead of showing Default in the picker.
    var loaded = GlobalSettings.default
    loaded.chromeTextSize = .extraLarge
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = loaded }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.settingsLoaded(loaded))
    #expect(store.state.chromeTextSize == .extraLarge)
    await store.skipReceivedActions()
  }

  @Test(.dependencies) func unrelatedSettingsChangeKeepsChromeTextSize() async {
    // `persist` assigns `$0.global` wholesale, so a field missing from this
    // feature's state would be written back as its default on every unrelated
    // change.
    var initialSettings = GlobalSettings.default
    initialSettings.chromeTextSize = .large
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = initialSettings }

    let store = TestStore(initialState: SettingsFeature.State(settings: initialSettings)) {
      SettingsFeature()
    }

    await store.send(.binding(.set(\.terminalHibernationEnabled, false))) {
      $0.terminalHibernationEnabled = false
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.chromeTextSize == .large)
  }

  @Test(.dependencies) func togglingAnimationsPersistsChanges() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }

    await store.send(.binding(.set(\.animationsEnabled, false))) {
      $0.animationsEnabled = false
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.animationsEnabled == false)
  }

  @Test(.dependencies) func settingsLoadedAppliesAnimationsEnabled() async {
    // The read side: a disabled file value must reach feature state, or the
    // picker shows Enabled while every guarded animation is held still.
    var loaded = GlobalSettings.default
    loaded.animationsEnabled = false
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = loaded }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.settingsLoaded(loaded))
    #expect(store.state.animationsEnabled == false)
    await store.skipReceivedActions()
  }

  @Test(.dependencies) func unrelatedSettingsChangeKeepsAnimationsEnabled() async {
    // `persist` assigns `$0.global` wholesale, so a field missing from this
    // feature's state would be written back as its default on every unrelated
    // change.
    var initialSettings = GlobalSettings.default
    initialSettings.animationsEnabled = false
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = initialSettings }

    let store = TestStore(initialState: SettingsFeature.State(settings: initialSettings)) {
      SettingsFeature()
    }

    await store.send(.binding(.set(\.terminalHibernationEnabled, false))) {
      $0.terminalHibernationEnabled = false
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.animationsEnabled == false)
  }

  @Test(.dependencies) func togglingAutomaticRepositoryRefreshPersistsChanges() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }

    await store.send(.binding(.set(\.automaticRepositoryRefreshEnabled, false))) {
      $0.automaticRepositoryRefreshEnabled = false
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.automaticRepositoryRefreshEnabled == false)
  }

  @Test(.dependencies) func togglingHoverFocusModePersistsChanges() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }

    await store.send(.binding(.set(\.hoverFocusMode, .terminals))) {
      $0.hoverFocusMode = .terminals
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.hoverFocusMode == .terminals)
  }

  @Test(.dependencies) func settingsLoadedAppliesHoverFocusMode() async {
    var loaded = GlobalSettings.default
    loaded.hoverFocusMode = .terminals
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = loaded }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.settingsLoaded(loaded))
    #expect(store.state.hoverFocusMode == .terminals)
    await store.skipReceivedActions()
  }

  @Test(.dependencies) func settingGlobalToggleHotkeyPersistsChanges() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }

    let chord = AppShortcutOverride(keyCode: 49, modifiers: [.command, .shift])
    await store.send(.changeShortcuts(.anyApp(chord))) {
      $0.globalToggleVisibilityHotkey = chord
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.globalToggleVisibilityHotkey == chord)
  }

  @Test(.dependencies) func clearingGlobalToggleHotkeyPersistsNil() async {
    let chord = AppShortcutOverride(keyCode: 49, modifiers: [.command, .shift])
    var initial = GlobalSettings.default
    initial.globalToggleVisibilityHotkey = chord
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = initial }

    let store = TestStore(initialState: SettingsFeature.State(settings: initial)) {
      SettingsFeature()
    }

    await store.send(.changeShortcuts(.anyApp(nil))) {
      $0.globalToggleVisibilityHotkey = nil
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.globalToggleVisibilityHotkey == nil)
  }

  @Test(.dependencies) func settingUnchangedGlobalToggleHotkeyIsNoOp() async {
    let chord = AppShortcutOverride(keyCode: 49, modifiers: [.command, .shift])
    var initial = GlobalSettings.default
    initial.globalToggleVisibilityHotkey = chord
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = initial }

    let store = TestStore(initialState: SettingsFeature.State(settings: initial)) {
      SettingsFeature()
    }

    // No state mutation and no persist effect when the chord is unchanged.
    await store.send(.changeShortcuts(.anyApp(chord)))
  }

  @Test(.dependencies) func settingDisabledGlobalToggleHotkeyStoresNil() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }

    // A disabled override is unbound; it must collapse to nil, not a phantom chord.
    await store.send(.changeShortcuts(.anyApp(.disabled)))
    #expect(store.state.globalToggleVisibilityHotkey == nil)
  }

  @Test(.dependencies) func recordingGlobalToggleHotkeyClearsFailureFlag() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }

    await store.send(.setGlobalHotkeyRegistrationFailed(true)) {
      $0.globalHotkeyRegistrationFailed = true
    }
    let chord = AppShortcutOverride(keyCode: 49, modifiers: [.command, .shift])
    await store.send(.changeShortcuts(.anyApp(chord))) {
      $0.globalToggleVisibilityHotkey = chord
      $0.globalHotkeyRegistrationFailed = false
    }
    await store.receive(\.delegate.settingsChanged)
  }

  @Test(.dependencies) func confirmCloseSurfacePersistsChanges() async {
    var initialSettings = GlobalSettings.default
    initialSettings.confirmCloseSurface = true
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = initialSettings }

    let store = TestStore(initialState: SettingsFeature.State(settings: initialSettings)) {
      SettingsFeature()
    }

    await store.send(.binding(.set(\.confirmCloseSurface, false))) {
      $0.confirmCloseSurface = false
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(!settingsFile.global.confirmCloseSurface)
  }

  /// Both settings of before stay in the file; the page shows them as one choice.
  @Test func alertChoiceMapsOldSettings() {
    #expect(Self.deliveryState(system: false, sound: false).alertChoice == .nothing)
    #expect(Self.deliveryState(system: true, sound: false).alertChoice == .notifications)
    #expect(Self.deliveryState(system: false, sound: true).alertChoice == .sound)
    #expect(Self.deliveryState(system: true, sound: true).alertChoice == .notifications)
  }

  @Test(.dependencies) func alertChoiceIsSavedAsBothSettings() async {
    @Shared(.settingsFile) var settingsFile
    var initialSettings = GlobalSettings.default
    initialSettings.notificationSound = .glass
    $settingsFile.withLock { $0.global = initialSettings }
    let store = TestStore(initialState: SettingsFeature.State(settings: initialSettings)) {
      SettingsFeature()
    }

    await store.send(.binding(.set(\.alertChoice, .notifications))) {
      $0.systemNotificationsEnabled = true
    }
    await store.receive(\.delegate.settingsChanged)
    // Still there for when macOS blocks notifications.
    #expect(settingsFile.global.notificationSound == .glass)

    await store.send(.binding(.set(\.alertChoice, .nothing))) {
      $0.systemNotificationsEnabled = false
      $0.notificationSound = .never
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.notificationSound == .never)

    await store.send(.binding(.set(\.alertChoice, .sound))) {
      $0.notificationSound = GlobalSettings.default.notificationSound
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(!settingsFile.global.systemNotificationsEnabled)
  }

  @Test(.dependencies, arguments: [true, false]) func testAlertUsesChoice(isAllowed: Bool) async {
    let sent = LockIsolated<[String]>([])
    let played = LockIsolated<[NotificationSound]>([])
    var state = Self.deliveryState(system: true, sound: true)
    // What the check found before is out of date.
    state.areNotificationsBlocked = isAllowed
    let store = TestStore(initialState: state) {
      SettingsFeature()
    } withDependencies: {
      $0[SystemNotificationClient.self].authorizationStatus = { isAllowed ? .authorized : .denied }
      $0[SystemNotificationClient.self].send = { message in
        sent.withValue { $0.append(message.title) }
        return isAllowed
      }
      $0[NotificationSoundClient.self].play = { sound in played.withValue { $0.append(sound) } }
    }

    await store.send(.testAlertTapped)
    await store.receive(\.notificationPermissionCheckRequested)
    await store.receive(\.notificationPermissionChecked) {
      $0.areNotificationsBlocked = !isAllowed
    }
    await store.finish()
    #expect(sent.value == ["Supacode"])
    #expect(played.value == (isAllowed ? [] : [.hero]))
  }

  @Test(.dependencies) func testAlertWithSoundOnlySendsNoBanner() async {
    let played = LockIsolated<[NotificationSound]>([])
    let store = TestStore(initialState: Self.deliveryState(system: false, sound: true)) {
      SettingsFeature()
    } withDependencies: {
      $0[SystemNotificationClient.self].send = { _ in
        Issue.record("No banner was asked for")
        return true
      }
      $0[NotificationSoundClient.self].play = { sound in played.withValue { $0.append(sound) } }
    }

    await store.send(.testAlertTapped)
    await store.finish()
    #expect(played.value == [.hero])
  }

  @Test(.dependencies) func settingAppVisibilityPersistsChanges() async {
    var initialSettings = GlobalSettings.default
    initialSettings.appVisibility = .dockAndMenuBar
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = initialSettings }

    let store = TestStore(initialState: SettingsFeature.State(settings: initialSettings)) {
      SettingsFeature()
    }

    await store.send(.setAppVisibility(.menuBar)) {
      $0.appVisibility = .menuBar
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.appVisibility == .menuBar)
  }

  @Test(.dependencies) func setAppVisibilityPersistsOnlyRealFlips() async {
    var initialSettings = GlobalSettings.default
    initialSettings.appVisibility = .dockAndMenuBar
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = initialSettings }

    let store = TestStore(initialState: SettingsFeature.State(settings: initialSettings)) {
      SettingsFeature()
    }

    // Echo of the current value (MenuBarExtra scene evaluation) is a no-op.
    await store.send(.setAppVisibility(.dockAndMenuBar))

    await store.send(.setAppVisibility(.dock)) {
      $0.appVisibility = .dock
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.appVisibility == .dock)
  }

  @Test(.dependencies) func selectingNotificationSoundPlaysPreview() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }

    let played = LockIsolated<[NotificationSound]>([])
    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    } withDependencies: {
      $0[NotificationSoundClient.self].play = { sound in
        played.withValue { $0.append(sound) }
      }
    }

    await store.send(.binding(.set(\.notificationSound, .glass))) {
      $0.notificationSound = .glass
    }
    await store.receive(\.delegate.settingsChanged)

    // Picking a sound auditions it through the in-app player.
    #expect(played.value == [.glass])
  }

  @Test(.dependencies) func doesNotPreviewWhenSystemNotificationsEnabled() async {
    var settings = GlobalSettings.default
    settings.systemNotificationsEnabled = true
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = settings }

    let played = LockIsolated<[NotificationSound]>([])
    let store = TestStore(initialState: SettingsFeature.State(settings: settings)) {
      SettingsFeature()
    } withDependencies: {
      $0[NotificationSoundClient.self].play = { sound in
        played.withValue { $0.append(sound) }
      }
    }

    await store.send(.binding(.set(\.notificationSound, .glass))) {
      $0.notificationSound = .glass
    }
    await store.receive(\.delegate.settingsChanged)

    // With system notifications on the in-app path is unused, so no preview.
    #expect(played.value.isEmpty)
  }

  @Test(.dependencies) func doesNotPreviewWhenNeverSelected() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }

    let played = LockIsolated<[NotificationSound]>([])
    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    } withDependencies: {
      $0[NotificationSoundClient.self].play = { sound in
        played.withValue { $0.append(sound) }
      }
    }

    await store.send(.binding(.set(\.notificationSound, .never))) {
      $0.notificationSound = .never
    }
    await store.receive(\.delegate.settingsChanged)

    // "Never" has nothing to audition.
    #expect(played.value.isEmpty)
  }

  @Test(.dependencies) func enablingDisabledByDefaultShortcutBindsItsDefault() async {
    let initialSettings = GlobalSettings.default
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = initialSettings }

    let store = TestStore(initialState: SettingsFeature.State(settings: initialSettings)) {
      SettingsFeature()
    }
    let expected = AppShortcuts.defaultEnabledOverride(for: .cloneRepository)
    await store.send(.changeShortcuts(.setEnabled([.cloneRepository], true))) {
      $0.shortcutOverrides[.cloneRepository] = expected
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.shortcutOverrides[.cloneRepository] == expected)
  }

  @Test(.dependencies) func settingsPersistDoesNotTouchRemoteRepositoryRoots() async {
    let remote = TestRemoteRepo(host: RemoteHost(alias: "devbox"), remotePath: "/home/me/proj")
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.remoteRepositoryRoots = [remote.id.rawValue] }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }

    await store.send(.binding(.set(\.appearanceMode, .light))) {
      $0.appearanceMode = .light
    }
    await store.receive(\.delegate.settingsChanged)

    #expect(settingsFile.global.appearanceMode == .light)
    #expect(settingsFile.remoteRepositoryRoots == [remote.id.rawValue])
  }

  @Test(.dependencies) func settingsLoadedNormalizationDoesNotTouchRemoteRepositoryRoots() async {
    let remote = TestRemoteRepo(host: RemoteHost(alias: "devbox"), remotePath: "/home/me/proj")
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.remoteRepositoryRoots = [remote.id.rawValue] }

    var loaded = GlobalSettings.default
    loaded.defaultWorktreeBaseDirectoryPath = " ~/worktrees "
    let expectedPath = FileManager.default.homeDirectoryForCurrentUser
      .appending(path: "worktrees", directoryHint: .isDirectory)
      .standardizedFileURL
      .path(percentEncoded: false)
    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }

    await store.send(.settingsLoaded(loaded)) {
      $0.defaultWorktreeBaseDirectoryPath = expectedPath
    }
    await store.receive(\.delegate.settingsChanged)

    #expect(settingsFile.global.defaultWorktreeBaseDirectoryPath == expectedPath)
    #expect(settingsFile.remoteRepositoryRoots == [remote.id.rawValue])
  }

  @Test(.dependencies) func selectionBuildsRepositorySettingsFromRepositorySummary() async {
    let summary = SettingsRepositorySummary(id: "/tmp/repo", name: "Repo")
    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }

    await store.send(.repositoriesChanged([summary])) {
      $0.repositorySummaries = [summary]
    }

    await store.send(.setSelection(.repository(summary.id))) {
      $0.selection = .repository(summary.id)
    }
    await store.receive(\.repositorySettingsRead) {
      $0.repositorySettingsByID = [summary.id: .default]
      $0.repositorySettings = RepositorySettingsFeature.State(
        rootURL: summary.rootURL,
        settings: .default
      )
    }
  }

  @Test(.dependencies) func repositoriesChangedFlipsIsGitRepositoryWithoutRebuildingState() async {
    let summary = SettingsRepositorySummary(id: "/tmp/repo", name: "Repo", isGitRepository: true)
    let scriptsSelection = SettingsSection.repositoryScripts(summary.id)
    var initial = SettingsFeature.State()
    initial.selection = scriptsSelection
    initial.repositorySummaries = [summary]
    initial.repositorySettingsByID = [summary.id: .default]
    initial.repositorySettings = RepositorySettingsFeature.State(
      rootURL: summary.rootURL,
      isGitRepository: true,
      settings: .default
    )
    let store = TestStore(initialState: initial) {
      SettingsFeature()
    }

    // Same path, kind flipped git → folder: the feature state must
    // mutate in place so the scripts page picks the folder render
    // path without discarding the loaded `RepositorySettings`.
    let flipped = SettingsRepositorySummary(id: summary.id, name: summary.name, isGitRepository: false)
    await store.send(.repositoriesChanged([flipped])) {
      $0.repositorySummaries = [flipped]
      $0.repositorySettings?.isGitRepository = false
    }
  }

  @Test(.dependencies) func setSelectionNilClosesSettingsWindow() async {
    var state = SettingsFeature.State()
    state.selection = .general
    let store = TestStore(initialState: state) {
      SettingsFeature()
    }

    await store.send(.setSelection(nil)) {
      $0.selection = nil
      $0.lastSelection = .general
    }
  }

  @Test(.dependencies) func loadingSettingsDoesNotResetSelection() async {
    let rootURL = URL(fileURLWithPath: "/tmp/repo")
    let selection = SettingsSection.repository(rootURL.path(percentEncoded: false))
    var state = SettingsFeature.State()
    state.selection = selection
    state.repositorySummaries = [
      SettingsRepositorySummary(id: rootURL.path(percentEncoded: false), name: "Repo")
    ]
    state.repositorySettings = RepositorySettingsFeature.State(
      rootURL: rootURL,
      settings: .default
    )
    let store = TestStore(initialState: state) {
      SettingsFeature()
    }

    let loaded = GlobalSettings(
      appearanceMode: .light,
      defaultEditorID: OpenWorktreeAction.automaticSettingsID,
      inAppNotificationsEnabled: false,
      systemNotificationsEnabled: true,
      githubIntegrationEnabled: true,
      deleteBranchOnDeleteWorktree: true,
      mergedWorktreeAction: .archive,
      promptForWorktreeCreation: false
    )

    await store.send(.settingsLoaded(loaded)) {
      $0.appearanceMode = .light
      $0.defaultEditorID = OpenWorktreeAction.automaticSettingsID
      $0.inAppNotificationsEnabled = false
      $0.systemNotificationsEnabled = true
      $0.githubIntegrationEnabled = true
      $0.deleteBranchOnDeleteWorktree = true
      $0.mergedWorktreeAction = .archive
      $0.promptForWorktreeCreation = false
      $0.selection = selection
      $0.repositorySummaries = [
        SettingsRepositorySummary(id: rootURL.path(percentEncoded: false), name: "Repo")
      ]
      $0.repositorySettings = RepositorySettingsFeature.State(
        rootURL: rootURL,
        settings: .default,
        globalMergedWorktreeAction: .archive
      )
    }
    await store.receive(\.delegate.settingsChanged)
  }

  @Test(.dependencies) func settingsLoadedNormalizesDefaultWorktreeBaseDirectoryPath() async {
    var loaded = GlobalSettings.default
    loaded.defaultWorktreeBaseDirectoryPath = " ~/worktrees "
    let expectedPath = FileManager.default.homeDirectoryForCurrentUser
      .appending(path: "worktrees", directoryHint: .isDirectory)
      .standardizedFileURL
      .path(percentEncoded: false)
    let storage = SettingsTestStorage()
    let settingsFileURL = URL(fileURLWithPath: "/tmp/supacode-settings-\(UUID().uuidString).json")
    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    } withDependencies: {
      $0.settingsFileStorage = storage.storage
      $0.settingsFileURL = settingsFileURL
    }

    await store.send(.settingsLoaded(loaded)) {
      $0.defaultWorktreeBaseDirectoryPath = expectedPath
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(store.state.defaultWorktreeBaseDirectoryPath == expectedPath)
  }

  @Test(.dependencies) func changingDefaultWorktreeBaseDirectoryUpdatesRepositorySettingsState() async {
    let rootURL = URL(fileURLWithPath: "/tmp/repo")
    let expectedPath = FileManager.default.homeDirectoryForCurrentUser
      .appending(path: "worktrees", directoryHint: .isDirectory)
      .standardizedFileURL
      .path(percentEncoded: false)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }
    var state = SettingsFeature.State()
    state.repositorySettings = RepositorySettingsFeature.State(
      rootURL: rootURL,
      settings: .default
    )
    let store = TestStore(initialState: state) {
      SettingsFeature()
    }

    await store.send(.binding(.set(\.defaultWorktreeBaseDirectoryPath, " ~/worktrees "))) {
      $0.defaultWorktreeBaseDirectoryPath = " ~/worktrees "
      $0.repositorySettings?.globalDefaultWorktreeBaseDirectoryPath = expectedPath
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(store.state.repositorySettings?.globalDefaultWorktreeBaseDirectoryPath == expectedPath)
    #expect(settingsFile.global.defaultWorktreeBaseDirectoryPath == expectedPath)
  }

  @Test(.dependencies) func changingGlobalCopyIgnoredUpdatesRepositorySettingsState() async {
    let rootURL = URL(fileURLWithPath: "/tmp/repo")
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }
    var state = SettingsFeature.State()
    state.repositorySettings = RepositorySettingsFeature.State(
      rootURL: rootURL,
      settings: .default
    )
    let store = TestStore(initialState: state) {
      SettingsFeature()
    }

    await store.send(.binding(.set(\.copyIgnoredOnWorktreeCreate, true))) {
      $0.copyIgnoredOnWorktreeCreate = true
      $0.repositorySettings?.globalCopyIgnoredOnWorktreeCreate = true
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(store.state.repositorySettings?.globalCopyIgnoredOnWorktreeCreate == true)
    #expect(settingsFile.global.copyIgnoredOnWorktreeCreate == true)
  }

  @Test(.dependencies) func changingGlobalMergeStrategyUpdatesRepositorySettingsState() async {
    let rootURL = URL(fileURLWithPath: "/tmp/repo")
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }
    var state = SettingsFeature.State()
    state.repositorySettings = RepositorySettingsFeature.State(
      rootURL: rootURL,
      settings: .default
    )
    let store = TestStore(initialState: state) {
      SettingsFeature()
    }

    await store.send(.binding(.set(\.pullRequestMergeStrategy, .squash))) {
      $0.pullRequestMergeStrategy = .squash
      $0.repositorySettings?.globalPullRequestMergeStrategy = .squash
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(store.state.repositorySettings?.globalPullRequestMergeStrategy == .squash)
    #expect(settingsFile.global.pullRequestMergeStrategy == .squash)
  }

  @Test(.dependencies) func changingGlobalMergedWorktreeActionUpdatesRepositorySettingsState() async {
    let rootURL = URL(fileURLWithPath: "/tmp/repo")
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }
    var state = SettingsFeature.State()
    state.repositorySettings = RepositorySettingsFeature.State(
      rootURL: rootURL,
      settings: .default
    )
    let store = TestStore(initialState: state) {
      SettingsFeature()
    }

    await store.send(.binding(.set(\.mergedWorktreeAction, .archive))) {
      $0.mergedWorktreeAction = .archive
      $0.repositorySettings?.globalMergedWorktreeAction = .archive
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(store.state.repositorySettings?.globalMergedWorktreeAction == .archive)
    #expect(settingsFile.global.mergedWorktreeAction == .archive)
  }

  // MARK: - Global scripts.

  @Test(.dependencies) func addGlobalScriptAppendsCustomKindAndPersists() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.addGlobalScript)
    await store.receive(\.delegate.settingsChanged)
    #expect(store.state.globalScripts.count == 1)
    #expect(store.state.globalScripts.first?.kind == .custom)
    #expect(settingsFile.global.globalScripts.count == 1)
  }

  @Test(.dependencies) func removeGlobalScriptAsks() async {
    let script = ScriptDefinition(kind: .custom, name: "Lint", command: "make lint")
    var initial = SettingsFeature.State()
    initial.globalScripts = [script]
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }

    let store = TestStore(initialState: initial) {
      SettingsFeature()
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.removeGlobalScript(script.id))
    #expect(store.state.globalScriptToRemove == .script(script))
    await store.send(.removeGlobalScriptAnswered(false))
    #expect(store.state.globalScriptToRemove == nil)
    #expect(store.state.globalScripts == [script])
  }

  @Test(.dependencies) func settingsLoadedSyncsGlobalScriptsFromDisk() async {
    // Without this sync, the Settings UI binds to an empty array even though
    // disk has user-defined globals — the user opens the pane, sees nothing,
    // and any binding write clobbers the disk content.
    let onDisk = ScriptDefinition(kind: .custom, name: "Disk", command: "echo disk")
    var settings = GlobalSettings.default
    settings.globalScripts = [onDisk]

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.settingsLoaded(settings))
    #expect(store.state.globalScripts == [onDisk])
  }

  @Test(.dependencies) func confirmRemoveGlobalScriptRemovesAndPersists() async {
    let kept = ScriptDefinition(kind: .custom, name: "Keep", command: "echo keep")
    let removed = ScriptDefinition(kind: .custom, name: "Drop", command: "echo drop")
    var initial = SettingsFeature.State()
    initial.globalScripts = [kept, removed]
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.globalScripts = [kept, removed] }

    let store = TestStore(initialState: initial) {
      SettingsFeature()
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.removeGlobalScript(removed.id))
    await store.send(.removeGlobalScriptAnswered(true))
    await store.receive(\.delegate.settingsChanged)
    #expect(store.state.globalScripts == [kept])
    #expect(settingsFile.global.globalScripts == [kept])
  }

  // MARK: - Order of the repositories.

  @Test(.dependencies) func repositoriesChangedKeepsTheOrderOfTheSidebar() async {
    let repoC = SettingsRepositorySummary(id: "/tmp/charlie", name: "Charlie")
    let repoA = SettingsRepositorySummary(id: "/tmp/alpha", name: "alpha")
    let repoB = SettingsRepositorySummary(id: "/tmp/bravo", name: "Bravo")

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }

    await store.send(.repositoriesChanged([repoC, repoA, repoB])) {
      $0.repositorySummaries = [repoC, repoA, repoB]
    }
  }

  @Test(.dependencies) func repositoriesChangedClearsMissingRepositorySelection() async {
    let summary = SettingsRepositorySummary(id: "/tmp/repo", name: "Repo")
    var state = SettingsFeature.State()
    state.selection = .repository(summary.id)
    state.repositorySummaries = [summary]
    state.repositorySettings = RepositorySettingsFeature.State(
      rootURL: summary.rootURL,
      settings: .default
    )
    let store = TestStore(initialState: state) {
      SettingsFeature()
    }

    await store.send(.repositoriesChanged([])) {
      $0.selection = .general
      $0.repositorySummaries = []
      $0.repositorySettings = nil
    }
  }

  @Test(.dependencies) func setSelectionToNonRepositoryClearsRepositorySettings() async {
    let summary = SettingsRepositorySummary(id: "/tmp/repo", name: "Repo")
    var state = SettingsFeature.State()
    state.selection = .repository(summary.id)
    state.repositorySummaries = [summary]
    state.repositorySettings = RepositorySettingsFeature.State(
      rootURL: summary.rootURL,
      settings: .default
    )
    let store = TestStore(initialState: state) {
      SettingsFeature()
    }

    await store.send(.setSelection(.general)) {
      $0.selection = .general
      $0.repositorySettings = nil
    }
  }

  // MARK: - Keyboard shortcut overrides.

  @Test(.dependencies) func updateShortcutPersistsOverride() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }

    let override = AppShortcutOverride(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command])
    await store.send(.changeShortcuts(.record([.newWorktree: override]))) {
      $0.shortcutOverrides[.newWorktree] = override
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.shortcutOverrides[.newWorktree] == override)
  }

  /// "Use Here Instead": two things on the same keys would leave one of them dead.
  @Test(.dependencies) func newKeysAreTakenFromWhoeverHasThem() async {
    let hotkey = AppShortcutOverride(keyCode: UInt16(kVK_Space), modifiers: [.control, .option])
    var initialSettings = GlobalSettings.default
    initialSettings.globalToggleVisibilityHotkey = hotkey
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = initialSettings }
    let store = TestStore(initialState: SettingsFeature.State(settings: initialSettings)) {
      SettingsFeature()
    }

    let splitKeys = AppShortcutOverride(keyCode: UInt16(kVK_ANSI_D), modifiers: [.command])
    await store.send(.changeShortcuts(.record([.splitLeft: splitKeys]))) {
      $0.shortcutOverrides = [.splitLeft: splitKeys, .splitRight: .disabled]
    }
    await store.receive(\.delegate.settingsChanged)

    await store.send(.changeShortcuts(.record([.previousAgent: hotkey]))) {
      $0.shortcutOverrides[.previousAgent] = hotkey
      $0.globalToggleVisibilityHotkey = nil
    }
    await store.receive(\.delegate.settingsChanged)

    await store.send(.changeShortcuts(.anyApp(splitKeys))) {
      $0.globalToggleVisibilityHotkey = splitKeys
      $0.shortcutOverrides[.splitLeft]?.isEnabled = false
    }
    await store.receive(\.delegate.settingsChanged)
  }

  @Test(.dependencies) func updateShortcutRemovesOverride() async {
    let override = AppShortcutOverride(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command])
    var initialSettings = GlobalSettings.default
    initialSettings.shortcutOverrides = [.newWorktree: override]
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = initialSettings }

    let store = TestStore(initialState: SettingsFeature.State(settings: initialSettings)) {
      SettingsFeature()
    }

    await store.send(.changeShortcuts(.reset([.newWorktree]))) {
      $0.shortcutOverrides.removeValue(forKey: .newWorktree)
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.shortcutOverrides[.newWorktree] == nil)
  }

  @Test(.dependencies) func updateShortcutIgnoresNonCustomizableShortcut() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }

    let override = AppShortcutOverride(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command])
    await store.send(.changeShortcuts(.record([.closeTab: override])))
    #expect(settingsFile.global.shortcutOverrides[.closeTab] == nil)
  }

  @Test(.dependencies) func toggleShortcutEnabledIgnoresNonCustomizableShortcut() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }

    await store.send(.changeShortcuts(.setEnabled([.closeTab], false)))
    #expect(settingsFile.global.shortcutOverrides[.closeTab] == nil)
  }

  @Test(.dependencies) func nonCustomizableGuardLeavesASeededOverrideUntouched() async {
    // A stale persisted override must be preserved verbatim, not deleted.
    let stale = AppShortcutOverride(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command])
    var initialSettings = GlobalSettings.default
    initialSettings.shortcutOverrides = [.closeTab: stale]
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = initialSettings }

    let store = TestStore(initialState: SettingsFeature.State(settings: initialSettings)) {
      SettingsFeature()
    }

    await store.send(.changeShortcuts(.setEnabled([.closeTab], false)))
    await store.send(.changeShortcuts(.reset([.closeTab])))
    #expect(settingsFile.global.shortcutOverrides[.closeTab] == stale)
  }

  @Test(.dependencies) func resetAllShortcutsClearsOverrides() async {
    let override = AppShortcutOverride(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command])
    var initialSettings = GlobalSettings.default
    initialSettings.shortcutOverrides = [
      .newWorktree: override,
      .openSettings: override,
    ]
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = initialSettings }

    let store = TestStore(initialState: SettingsFeature.State(settings: initialSettings)) {
      SettingsFeature()
    }

    await store.send(.changeShortcuts(.resetAll)) {
      $0.shortcutOverrides = [:]
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.shortcutOverrides.isEmpty)
  }

  // MARK: - Toggle shortcut enabled.

  @Test(.dependencies) func toggleShortcutDisabledInsertsDisabledSentinel() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    }

    await store.send(.changeShortcuts(.setEnabled([.newWorktree], false))) {
      $0.shortcutOverrides[.newWorktree] = .disabled
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.shortcutOverrides[.newWorktree] == .disabled)
  }

  @Test(.dependencies) func toggleShortcutDisabledWithExistingOverrideFlipsFlag() async {
    let override = AppShortcutOverride(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command])
    var initialSettings = GlobalSettings.default
    initialSettings.shortcutOverrides = [.newWorktree: override]
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = initialSettings }

    let store = TestStore(initialState: SettingsFeature.State(settings: initialSettings)) {
      SettingsFeature()
    }

    let expected = AppShortcutOverride(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command], isEnabled: false)
    await store.send(.changeShortcuts(.setEnabled([.newWorktree], false))) {
      $0.shortcutOverrides[.newWorktree] = expected
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.shortcutOverrides[.newWorktree] == expected)
  }

  @Test(.dependencies) func toggleShortcutEnabledRemovesDisabledSentinel() async {
    var initialSettings = GlobalSettings.default
    initialSettings.shortcutOverrides = [.newWorktree: .disabled]
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = initialSettings }

    let store = TestStore(initialState: SettingsFeature.State(settings: initialSettings)) {
      SettingsFeature()
    }

    await store.send(.changeShortcuts(.setEnabled([.newWorktree], true))) {
      $0.shortcutOverrides.removeValue(forKey: .newWorktree)
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.shortcutOverrides[.newWorktree] == nil)
  }

  @Test(.dependencies) func toggleShortcutEnabledBindsDefaultForDisabledByDefaultSentinel() async {
    // A disabled-by-default shortcut can pick up a `.disabled` sentinel (e.g. a
    // group toggle off). Re-enabling must bind its default key, not just drop the
    // sentinel, which would leave it off ("no override" == disabled for it).
    var initialSettings = GlobalSettings.default
    initialSettings.shortcutOverrides = [.cloneRepository: .disabled]
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = initialSettings }

    let store = TestStore(initialState: SettingsFeature.State(settings: initialSettings)) {
      SettingsFeature()
    }

    let expected = AppShortcuts.defaultEnabledOverride(for: .cloneRepository)
    await store.send(.changeShortcuts(.setEnabled([.cloneRepository], true))) {
      $0.shortcutOverrides[.cloneRepository] = expected
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.shortcutOverrides[.cloneRepository] == expected)
    #expect(expected?.isEnabled == true)
  }

  @Test(.dependencies) func toggleShortcutEnabledReEnablesCustomOverride() async {
    let override = AppShortcutOverride(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command], isEnabled: false)
    var initialSettings = GlobalSettings.default
    initialSettings.shortcutOverrides = [.newWorktree: override]
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = initialSettings }

    let store = TestStore(initialState: SettingsFeature.State(settings: initialSettings)) {
      SettingsFeature()
    }

    let expected = AppShortcutOverride(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command], isEnabled: true)
    await store.send(.changeShortcuts(.setEnabled([.newWorktree], true))) {
      $0.shortcutOverrides[.newWorktree] = expected
    }
    await store.receive(\.delegate.settingsChanged)
    #expect(settingsFile.global.shortcutOverrides[.newWorktree] == expected)
  }

  // MARK: - Settings loaded includes overrides.

  @Test(.dependencies) func settingsLoadedIncludesShortcutOverrides() async {
    let override = AppShortcutOverride(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command])
    var loaded = GlobalSettings.default
    loaded.shortcutOverrides = [.openSettings: override]
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = loaded }

    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    } withDependencies: {
      $0[CLIInstallerClient.self].checkInstalled = { false }
    }

    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.task)
    await store.receive(\.settingsLoaded) {
      $0.shortcutOverrides = [.openSettings: override]
    }
    await store.skipReceivedActions()
    receiveStartupHookChecks(from: store)
  }

  // MARK: - Auto-Delete Archived Worktrees Setting

  @Test(.dependencies) func requestAutoDeleteDaysChangeDisablingAppliesImmediately() async {
    var settings = GlobalSettings.default
    settings.autoDeleteArchivedWorktreesAfterDays = .sevenDays
    let store = TestStore(initialState: SettingsFeature.State(settings: settings)) {
      SettingsFeature()
    }

    await store.send(.requestAutoDeleteDaysChange(nil)) {
      $0.autoDeleteArchivedWorktreesAfterDays = nil
    }
    await store.receive(\.delegate.settingsChanged)
  }

  @Test(.dependencies) func requestAutoDeleteDaysChangeIncreasingAppliesImmediately() async {
    var settings = GlobalSettings.default
    settings.autoDeleteArchivedWorktreesAfterDays = .sevenDays
    let store = TestStore(initialState: SettingsFeature.State(settings: settings)) {
      SettingsFeature()
    }

    await store.send(.requestAutoDeleteDaysChange(.fourteenDays)) {
      $0.autoDeleteArchivedWorktreesAfterDays = .fourteenDays
    }
    await store.receive(\.delegate.settingsChanged)
  }

  @Test(.dependencies) func shorterPeriodIsAskedAboutBeforeItApplies() async {
    var settings = GlobalSettings.default
    settings.autoDeleteArchivedWorktreesAfterDays = .sevenDays
    let store = TestStore(initialState: SettingsFeature.State(settings: settings)) { SettingsFeature() }

    await store.send(.requestAutoDeleteDaysChange(.oneDay))
    await store.receive(\.delegate.shorterArchivePeriodRequested)
    await store.send(.archivePeriodAccepted(.oneDay)) { $0.autoDeleteArchivedWorktreesAfterDays = .oneDay }
    await store.receive(\.delegate.settingsChanged)
  }

  @Test(.dependencies) func aFolderThatCannotBeUsedIsNotSaved() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "folder-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "file")
    try Data().write(to: file)
    let good = try #require(
      SupacodePaths.normalizedWorktreeBaseDirectoryPath(folder.appending(path: "new").path(percentEncoded: false)))
    let bad = try #require(
      SupacodePaths.normalizedWorktreeBaseDirectoryPath(file.appending(path: "in").path(percentEncoded: false)))
    let store = TestStore(initialState: SettingsFeature.State()) { SettingsFeature() }

    await store.send(.worktreeFolderEntered(good))
    await store.receive(\.worktreeFolderChecked) { $0.defaultWorktreeBaseDirectoryPath = good }
    await store.receive(\.delegate.settingsChanged)
    await store.send(.worktreeFolderEntered(bad))
    await store.receive(\.worktreeFolderChecked) { $0.refusedWorktreeFolder = bad }
    @Shared(.settingsFile) var settingsFile
    #expect(settingsFile.global.defaultWorktreeBaseDirectoryPath == good)
    await store.send(.worktreeFolderEntered(good)) { $0.refusedWorktreeFolder = nil }
  }

  // MARK: - After a merge.

  @Test func sentenceAfterMerge() {
    #expect(
      WorktreeSettingsView.summary(afterMerge: .archive, period: .sevenDays, deletesBranch: true)
        == "After a merge the worktree is archived. It is deleted 7 days later, with its local branch.")
    #expect(
      WorktreeSettingsView.summary(afterMerge: .ignore, period: nil, deletesBranch: false)
        == "After a merge the worktree stays. Archived worktrees are kept until you delete them.")
    #expect(
      WorktreeSettingsView.summary(afterMerge: .delete, period: .oneDay, deletesBranch: false)
        == "After a merge the worktree is deleted. Archived worktrees are deleted after 1 day.")
  }

  @Test(.dependencies) func differsCount() async {
    let repositories = ["same", "global", "delete"].map { SettingsRepositorySummary(id: "/tmp/\($0)", name: $0) }
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      for (repository, action) in zip(repositories, [MergedWorktreeAction.archive, nil, .delete]) {
        var settings = RepositorySettings.default
        settings.mergedWorktreeAction = action
        settings.openActionID = action == .delete ? OpenWorktreeAction.finder.settingsID : settings.openActionID
        $0.repositories[RepositorySettingsKey(rootURL: repository.rootURL).repositoryID] = settings
      }
    }
    var state = SettingsFeature.State()
    state.mergedWorktreeAction = .archive
    state.repositorySummaries = repositories
    let store = TestStore(initialState: state) { SettingsFeature() }
    store.exhaustivity = .off

    await store.send(.setSelection(.general))
    await store.receive(\.repositorySettingsRead)
    #expect(WorktreeSettingsView.repositories(in: store.state).map(\.repository.name) == ["delete"])
    #expect(WorktreeSettingsView.repositories(in: store.state).map(\.value) == ["Delete"])
    #expect(OpeningFilesSection.repositories(in: store.state).map(\.repository.name) == ["delete"])
  }

  // MARK: - Window.

  @Test(.dependencies) func opensWhereItWasLeft() async {
    let store = TestStore(initialState: SettingsFeature.State()) { SettingsFeature() }

    await store.send(.openTapped)
    await store.receive(\.setSelection) { $0.selection = .general }
    await store.send(.setSelection(.notifications)) { $0.selection = .notifications }
    await store.send(.openTapped)
    await store.send(.setSelection(nil)) {
      $0.selection = nil
      $0.lastSelection = .notifications
    }
    await store.send(.setSelection(nil))
    await store.send(.openTapped)
    await store.receive(\.setSelection) { $0.selection = .notifications }
  }

  // MARK: - supacode.json changed while the window is open.

  @Test(.dependencies) func repositoryPageKeepsWhatChangedInTheFile() async throws {
    let rootURL = URL(filePath: "/tmp/repo-\(UUID().uuidString)")
    let summary = SettingsRepositorySummary(id: rootURL.path, name: "Repo", rootURL: rootURL)
    let fileURL = SupacodePaths.repositorySettingsURL(for: rootURL)
    let storage = RepositoryLocalSettingsTestStorage()
    let run = ScriptDefinition(kind: .run, command: "npm start")
    let test = ScriptDefinition(kind: .test, command: "npm test")
    var saved = RepositorySettings.default
    saved.scripts = [run]
    try storage.save(JSONEncoder().encode(saved), at: fileURL)
    var state = SettingsFeature.State()
    state.repositorySummaries = [summary]

    try await withDependencies {
      $0.repositoryLocalSettingsStorage = storage.storage
      $0.continuousClock = TestClock()
    } operation: {
      // A terminal holds the shared value from before.
      @Shared(.repositorySettings(rootURL)) var held
      #expect(held.scripts == [run])
      saved.setupScript = "npm ci"
      try storage.save(JSONEncoder().encode(saved), at: fileURL)

      let store = TestStore(initialState: state) { SettingsFeature() }
      store.exhaustivity = .off
      await store.send(.setSelection(.repository(summary.id)))
      await store.receive(\.repositorySettingsRead)
      #expect(store.state.repositorySettings?.settings.setupScript == "npm ci")

      await store.send(.repositorySettings(.binding(.set(\.settings.worktreeBaseDirectoryPath, "/tmp/mine"))))
      #expect(store.state.repositorySettings?.settings.worktreeBaseDirectoryPath == "/tmp/mine")

      // A pull while the page is open.
      saved.archiveScript = "docker compose down"
      saved.worktreeBaseDirectoryPath = "/tmp/theirs/"
      saved.scripts = [run, test]
      try storage.save(JSONEncoder().encode(saved), at: fileURL)
      await store.send(.repositorySettings(.binding(.set(\.settings.mergedWorktreeAction, .delete))))
      await store.send(.repositorySettings(.binding(.set(\.settings.scripts[0].command, "npm run dev"))))
      // Leaving the page before the pause.
      await store.send(.setSelection(.general))
      await store.receive(\.delegate.repositorySettingsChanged)

      let written = try JSONDecoder().decode(RepositorySettings.self, from: #require(storage.data(at: fileURL)))
      #expect(written.setupScript == "npm ci")
      #expect(written.archiveScript == "docker compose down")
      #expect(written.worktreeBaseDirectoryPath == "/tmp/theirs/")
      await store.skipReceivedActions(strict: false)
      // The file takes its old `runScript` from the scripts, so compare what each of them writes.
      let shown = try JSONEncoder().encode(#require(store.state.repositorySettingsByID[summary.id]))
      #expect(try JSONDecoder().decode(RepositorySettings.self, from: shown) == written)
      #expect(written.mergedWorktreeAction == .delete)
      #expect(written.scripts.map(\.command) == ["npm run dev", "npm test"])
    }
  }

  @Test(.dependencies) func typingAGlobalScriptWritesOnce() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global = .default }
    let clock = TestClock()
    let store = TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    } withDependencies: {
      $0.continuousClock = clock
    }
    store.exhaustivity = .off

    await store.send(.binding(.set(\.openFileScript, "nv")))
    await clock.advance(by: .milliseconds(100))
    await store.send(.binding(.set(\.openFileScript, "nvim")))
    #expect(settingsFile.global.openFileScript.isEmpty)
    await clock.advance(by: .milliseconds(500))
    await store.receive(\.saveTypedText)
    #expect(settingsFile.global.openFileScript == "nvim")

    // The same text again is no edit.
    await store.send(.binding(.set(\.openFileScript, "nvim")))
    #expect(!store.state.hasUnsavedText)

    // Quitting before the pause.
    await store.send(.binding(.set(\.openFileScript, "vim")))
    await store.send(.saveTypedText)
    #expect(settingsFile.global.openFileScript == "vim")
  }

  @Test(.dependencies) func lateAnswerFromGitKeepsAnEdit() async {
    var settings = RepositorySettings.default
    settings.setupScript = "npm ci"
    var state = RepositorySettingsFeature.State(rootURL: URL(filePath: "/tmp/repo"), settings: .default)
    state.settings = settings
    let store = TestStore(initialState: state) { RepositorySettingsFeature() }

    await store.send(.bareRepositoryChecked(true)) { $0.isBareRepository = true }
    #expect(store.state.settings == settings)
  }

  // MARK: - GlobalSettings Decoding Validation

  #if DEBUG
    @Test func decodingAutoDeleteAcceptsZeroInDebug() throws {
      let json = try makeGlobalSettingsJSON(autoDeleteDays: 0)
      let settings = try JSONDecoder().decode(GlobalSettings.self, from: json)
      #expect(settings.autoDeleteArchivedWorktreesAfterDays == .immediately)
    }
  #else
    @Test func decodingAutoDeleteRejectsZero() throws {
      let json = try makeGlobalSettingsJSON(autoDeleteDays: 0)
      let settings = try JSONDecoder().decode(GlobalSettings.self, from: json)
      #expect(settings.autoDeleteArchivedWorktreesAfterDays == nil)
    }
  #endif

  @Test func decodingAutoDeleteRejectsNegative() throws {
    let json = try makeGlobalSettingsJSON(autoDeleteDays: -5)
    let settings = try JSONDecoder().decode(GlobalSettings.self, from: json)
    #expect(settings.autoDeleteArchivedWorktreesAfterDays == nil)
  }

  @Test func decodingAutoDeleteRejectsUnrecognizedPositive() throws {
    let json = try makeGlobalSettingsJSON(autoDeleteDays: 99)
    let settings = try JSONDecoder().decode(GlobalSettings.self, from: json)
    #expect(settings.autoDeleteArchivedWorktreesAfterDays == nil)
  }

  @Test func decodingAutoDeleteAcceptsValidPeriod() throws {
    let json = try makeGlobalSettingsJSON(autoDeleteDays: 7)
    let settings = try JSONDecoder().decode(GlobalSettings.self, from: json)
    #expect(settings.autoDeleteArchivedWorktreesAfterDays == .sevenDays)
  }

  private func makeGlobalSettingsJSON(autoDeleteDays: Int) throws -> Data {
    let base = GlobalSettings.default
    let encoded = try JSONEncoder().encode(base)
    var dict = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] ?? [:]
    dict["autoDeleteArchivedWorktreesAfterDays"] = autoDeleteDays
    return try JSONSerialization.data(withJSONObject: dict)
  }

  // MARK: - AutomatedActionPolicy migration.

  @Test func decodingNewPolicyFieldIsUsed() throws {
    let json = try makeGlobalSettingsJSONWithPolicy(policy: "never")
    let settings = try JSONDecoder().decode(GlobalSettings.self, from: json)
    #expect(settings.automatedActionPolicy == .never)
  }

  @Test(arguments: [("always", AutomatedActionPolicy.cliOnly), ("deeplinksOnly", .never), ("cliOnly", .cliOnly)])
  func decodingPolicyOfAnOlderVersionNeverLetsLinksRun(saved: String, policy: AutomatedActionPolicy) throws {
    let json = try makeGlobalSettingsJSONWithPolicy(policy: saved)
    let settings = try JSONDecoder().decode(GlobalSettings.self, from: json)
    #expect(settings.automatedActionPolicy == policy)
    #expect(!settings.automatedActionPolicy.allowsBypass(from: .urlScheme))
  }

  @Test func decodingLegacyBoolTrueMigratedToCLIOnly() throws {
    let json = try makeGlobalSettingsJSONWithLegacyBool(true)
    let settings = try JSONDecoder().decode(GlobalSettings.self, from: json)
    #expect(settings.automatedActionPolicy == .cliOnly)
  }

  @Test func decodingLegacyBoolFalseMigratedToNever() throws {
    let json = try makeGlobalSettingsJSONWithLegacyBool(false)
    let settings = try JSONDecoder().decode(GlobalSettings.self, from: json)
    #expect(settings.automatedActionPolicy == .never)
  }

  @Test func decodingNeitherFieldUsesDefault() throws {
    let json = try makeGlobalSettingsJSONWithoutPolicy()
    let settings = try JSONDecoder().decode(GlobalSettings.self, from: json)
    #expect(settings.automatedActionPolicy == GlobalSettings.default.automatedActionPolicy)
  }

  private func makeGlobalSettingsJSONWithPolicy(policy: String) throws -> Data {
    let base = GlobalSettings.default
    let encoded = try JSONEncoder().encode(base)
    var dict = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] ?? [:]
    dict["automatedActionPolicy"] = policy
    return try JSONSerialization.data(withJSONObject: dict)
  }

  private func makeGlobalSettingsJSONWithLegacyBool(_ value: Bool) throws -> Data {
    let base = GlobalSettings.default
    let encoded = try JSONEncoder().encode(base)
    var dict = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] ?? [:]
    dict.removeValue(forKey: "automatedActionPolicy")
    dict["allowArbitraryDeeplinkInput"] = value
    return try JSONSerialization.data(withJSONObject: dict)
  }

  private static func deliveryState(system: Bool, sound: Bool) -> SettingsFeature.State {
    var settings = GlobalSettings.default
    settings.systemNotificationsEnabled = system
    settings.notificationSound = sound ? .hero : .never
    return SettingsFeature.State(settings: settings)
  }

  private func makeGlobalSettingsJSONWithoutPolicy() throws -> Data {
    let base = GlobalSettings.default
    let encoded = try JSONEncoder().encode(base)
    var dict = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] ?? [:]
    dict.removeValue(forKey: "automatedActionPolicy")
    dict.removeValue(forKey: "allowArbitraryDeeplinkInput")
    return try JSONSerialization.data(withJSONObject: dict)
  }
}

@MainActor
private func receiveStartupHookChecks(from store: TestStoreOf<SettingsFeature>) {
  // CLI + per-agent integration checks run in parallel via .merge.
  // Caller must drain effects before calling this. Assert final state only.
  #expect(store.state.cliInstallState == .notInstalled)
  for agent in SkillAgent.allCases {
    #expect(store.state.agentIntegrationStates[agent] == .ready(.notInstalled))
  }
}
