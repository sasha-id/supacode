import ComposableArchitecture
import Foundation
import Sharing
import SupacodeSettingsShared

@Reducer
public struct RepositorySettingsFeature {
  @ObservableState
  public struct State: Equatable {
    public var rootURL: URL
    public var host: RemoteHost?
    public var isGitRepository: Bool
    public var settings: RepositorySettings
    /// What the page last read or wrote: only what differs from it is written.
    var savedSettings: RepositorySettings
    /// Where they are saved, `nil` until it was looked up.
    var file: RepositorySettingsFile?
    /// What he typed a moment ago is not written yet.
    var hasUnsavedText = false
    /// The last change could not be written.
    var hasFailedToSave = false
    /// The folder that he entered, but that cannot be used. The one before stays.
    var refusedWorktreeFolder: String?
    public var question: Question?
    public var globalDefaultWorktreeBaseDirectoryPath: String?
    public var globalCopyIgnoredOnWorktreeCreate: Bool = false
    public var globalCopyUntrackedOnWorktreeCreate: Bool = false
    public var globalPullRequestMergeStrategy: PullRequestMergeStrategy = .merge
    public var globalMergedWorktreeAction: MergedWorktreeAction = .ignore
    public var isBareRepository = false
    /// What "Automatic" stands for, `nil` until Git told.
    public var defaultWorktreeBaseRef: String?
    public var branches = Branches.loading

    public init(
      rootURL: URL,
      host: RemoteHost? = nil,
      isGitRepository: Bool = true,
      settings: RepositorySettings,
      globalDefaultWorktreeBaseDirectoryPath: String? = nil,
      globalCopyIgnoredOnWorktreeCreate: Bool = false,
      globalCopyUntrackedOnWorktreeCreate: Bool = false,
      globalPullRequestMergeStrategy: PullRequestMergeStrategy = .merge,
      globalMergedWorktreeAction: MergedWorktreeAction = .ignore,
      isBareRepository: Bool = false
    ) {
      self.rootURL = rootURL
      self.host = host
      self.isGitRepository = isGitRepository
      self.settings = settings
      savedSettings = settings
      self.globalDefaultWorktreeBaseDirectoryPath = globalDefaultWorktreeBaseDirectoryPath
      self.globalCopyIgnoredOnWorktreeCreate = globalCopyIgnoredOnWorktreeCreate
      self.globalCopyUntrackedOnWorktreeCreate = globalCopyUntrackedOnWorktreeCreate
      self.globalPullRequestMergeStrategy = globalPullRequestMergeStrategy
      self.globalMergedWorktreeAction = globalMergedWorktreeAction
      self.isBareRepository = isBareRepository
    }
  }

  public enum Branches: Equatable {
    case loading
    case loaded([String])
    case failed
  }

  /// What is lost only after he said so.
  public enum Question: Equatable, Identifiable {
    /// Exactly these, while they have the values he saw.
    case reset([SettingOverride], seen: RepositorySettings)
    case remove(ScriptToRemove)

    public var id: String {
      switch self {
      case .reset: "reset"
      case .remove(let script): script.id
      }
    }
  }

  public enum Action: BindableAction {
    case task
    case bareRepositoryChecked(Bool)
    case branchDataLoaded([String], defaultBaseRef: String)
    case branchDataFailed
    case loadBranches
    /// He paused, or closed the editor.
    case saveTypedText
    /// The file may have changed while he was in another window.
    case windowActivated
    /// `since` is what the page had saved when the file was read.
    case fileRead(RepositorySettings, RepositorySettingsFile, since: RepositorySettings)
    case reset(SettingOverride)
    case resetAll
    case questionAnswered(Bool)
    case worktreeFolderEntered(String)
    case worktreeFolderChecked(String, isUsable: Bool)
    case addScript(ScriptKind)
    case removeScript(ScriptDefinition.ID)
    case delegate(Delegate)
    case binding(BindingAction<State>)
  }

  @CasePathable
  public enum Delegate: Equatable {
    case settingsChanged(URL, host: RemoteHost?, editorChanged: Bool)
  }

  @Dependency(RepositorySettingsGitClient.self) private var gitClient
  @Dependency(\.continuousClock) private var clock

  public init() {}

  public var body: some Reducer<State, Action> {
    BindingReducer()
      // A text field writes its unchanged text back when it gets the focus.
      .onChange(of: \.settings) { _, _ in
        Reduce { state, _ in saveEdit(&state) }
      }
    Reduce { state, action in
      switch action {
      // The settings themselves come with the state, so a late answer from Git cannot undo an edit.
      case .task:
        return readFile(state)

      case .loadBranches:
        return loadBranches(&state)

      case .bareRepositoryChecked(let isBare):
        state.isBareRepository = isBare
        return .none

      case .branchDataLoaded(let branches, let defaultBaseRef):
        state.defaultWorktreeBaseRef = defaultBaseRef
        state.branches = .loaded(branches.contains(defaultBaseRef) ? branches : branches + [defaultBaseRef])
        return .none

      case .branchDataFailed:
        state.branches = .failed
        return .none

      case .windowActivated:
        return readFile(state)

      case .fileRead(let settings, let file, let since):
        // An edit made meanwhile has read the file itself.
        guard state.savedSettings == since else { return .none }
        state.file = file
        guard settings != since else { return .none }
        state.adopt(settings)
        return .send(.delegate(state.change(since: since)))

      case .reset(.openFiles):
        state.question = .remove(.openFile(command: state.settings.openFileScript))
        return .none

      case .reset(let setting):
        state.refusedWorktreeFolder = nil
        return .merge(.cancel(id: CancelID.folder), save(&state) { setting.reset(&$0) })

      case .resetAll:
        // Scripts stay.
        let settings = SettingOverride.overridden(in: state).filter { $0 != .openFiles }
        guard !settings.isEmpty else { return .none }
        state.question = .reset(settings, seen: state.settings)
        return .none

      case .questionAnswered(let isApproved):
        guard let question = state.question else { return .none }
        state.question = nil
        guard isApproved else { return .none }
        switch question {
        case .reset(let overrides, let seen):
          state.refusedWorktreeFolder = nil
          let saving = save(&state) { settings in
            for setting in overrides where setting.isSame(in: settings, seen) { setting.reset(&settings) }
          }
          return .merge(.cancel(id: CancelID.folder), saving)
        case .remove(.script(let script)):
          return save(&state) { $0.scripts.removeAll { $0 == script } }
        case .remove(.openFile(let command)):
          return save(&state) { if $0.openFileScript == command { $0.openFileScript = "" } }
        }

      case .worktreeFolderEntered(let text):
        let rootURL = state.rootURL
        func path(_ folder: String?) -> String {
          SupacodePaths.normalizedWorktreeBaseDirectoryPath(folder, repositoryRootURL: rootURL) ?? ""
        }
        let entered = path(text)
        guard entered != path(state.settings.worktreeBaseDirectoryPath) else {
          state.refusedWorktreeFolder = nil
          return .cancel(id: CancelID.folder)
        }
        return .run { send in
          await send(.worktreeFolderChecked(entered, isUsable: SettingsFeature.isUsable(folder: entered)))
        }
        .cancellable(id: CancelID.folder, cancelInFlight: true)

      case .worktreeFolderChecked(let path, let isUsable):
        state.refusedWorktreeFolder = isUsable ? nil : path
        guard isUsable else { return .none }
        state.settings.worktreeBaseDirectoryPath = path.isEmpty ? nil : path
        return save(&state)

      case .addScript(let kind):
        // Predefined kinds are unique; reject duplicates.
        guard kind == .custom || !state.settings.scripts.contains(where: { $0.kind == kind }) else {
          return .none
        }
        state.settings.scripts.append(ScriptDefinition(kind: kind))
        return save(&state)

      case .removeScript(let id):
        guard let script = state.settings.scripts.first(where: { $0.id == id }) else { return .none }
        state.question = .remove(.script(script))
        return .none

      case .binding:
        return .none

      case .saveTypedText:
        return state.hasUnsavedText ? save(&state) : .none

      case .delegate:
        return .none
      }
    }
  }

  private nonisolated enum CancelID: Hashable, Sendable {
    case file
    case branches
    case folder
    case typing
  }

  /// Reads off the main actor, as the folder may be on a slow disk.
  private func readFile(_ state: State) -> Effect<Action> {
    let key = RepositorySettingsKey(rootURL: state.rootURL, host: state.host)
    return .run { [since = state.savedSettings] send in
      let (settings, file) = await Self.read(key)
      await send(.fileRead(settings, file, since: since))
    }
    .cancellable(id: CancelID.file, cancelInFlight: true)
  }

  @concurrent
  private nonisolated static func read(
    _ key: RepositorySettingsKey
  ) async -> (RepositorySettings, RepositorySettingsFile) {
    let result = key.read()
    return (result.settings, result.file)
  }

  private func loadBranches(_ state: inout State) -> Effect<Action> {
    guard state.isGitRepository else { return .none }
    state.branches = .loading
    return .run { [rootURL = state.rootURL, host = state.host, gitClient] send in
      do {
        let isBare = try await gitClient.isBareRepository(rootURL, host)
        await send(.bareRepositoryChecked(isBare))
        let branches = try await gitClient.branchRefs(rootURL, host)
        let defaultBaseRef = await gitClient.automaticWorktreeBaseRef(rootURL, host) ?? "HEAD"
        await send(.branchDataLoaded(branches, defaultBaseRef: defaultBaseRef))
      } catch {
        let path = rootURL.path(percentEncoded: false)
        SupaLogger("Settings").warning("Branch refs failed for \(path): \(error.localizedDescription)")
        await send(.branchDataFailed)
      }
    }
    .cancellable(id: CancelID.branches, cancelInFlight: true)
  }

  private func saveEdit(_ state: inout State) -> Effect<Action> {
    guard state.settings.differsOnlyInText(from: state.savedSettings) else { return save(&state) }
    state.hasUnsavedText = true
    return .run { [clock] send in
      try await clock.sleep(for: .milliseconds(500))
      await send(.saveTypedText)
    }
    .cancellable(id: CancelID.typing, cancelInFlight: true)
  }

  private func save(_ state: inout State, _ edit: (inout RepositorySettings) -> Void = { _ in }) -> Effect<Action> {
    guard let change = state.save(edit) else { return .none }
    return .send(.delegate(change))
  }
}

extension RepositorySettingsFeature.State {
  /// Takes over what a pull, an agent or the editor menu changed in the file, and keeps what he changed here.
  mutating func adopt(_ current: RepositorySettings) {
    settings = settings.changes(since: savedSettings, appliedTo: current)
    savedSettings = current
  }

  func change(since before: RepositorySettings) -> RepositorySettingsFeature.Delegate {
    .settingsChanged(rootURL, host: host, editorChanged: savedSettings.openActionID != before.openActionID)
  }

  /// Writes what he changed, and `edit` made to what the file says now. Changes nothing while the file is broken.
  mutating func save(
    _ edit: (inout RepositorySettings) -> Void = { _ in }
  ) -> RepositorySettingsFeature.Delegate? {
    hasUnsavedText = false
    let before = savedSettings
    let (current, file) = RepositorySettingsKey(rootURL: rootURL, host: host).read()
    self.file = file
    guard !file.isBroken else {
      settings = savedSettings
      return nil
    }
    adopt(current)
    edit(&settings)
    if settings != current {
      @Shared(.repositorySettings(rootURL, host: host)) var repositorySettings
      $repositorySettings.withLock { [settings] in $0 = settings }
      hasFailedToSave = $repositorySettings.saveError != nil
      // The next change tries this one again.
      guard !hasFailedToSave else { return nil }
      savedSettings = settings
    }
    return savedSettings == before ? nil : change(since: before)
  }
}

extension RepositorySettings {
  /// `current` with what differs between `saved` and this. Scripts are merged one by one.
  func changes(since saved: RepositorySettings, appliedTo current: RepositorySettings) -> RepositorySettings {
    var result = current
    func take<Value: Equatable>(_ path: WritableKeyPath<RepositorySettings, Value>) {
      if self[keyPath: path] != saved[keyPath: path] { result[keyPath: path] = self[keyPath: path] }
    }
    take(\.setupScript)
    take(\.archiveScript)
    take(\.deleteScript)
    take(\.openFileScript)
    take(\.openActionID)
    take(\.worktreeBaseRef)
    take(\.worktreeBaseDirectoryPath)
    take(\.copyIgnoredOnWorktreeCreate)
    take(\.copyUntrackedOnWorktreeCreate)
    take(\.pullRequestMergeStrategy)
    take(\.mergedWorktreeAction)
    take(\.forgeID)
    if scripts != saved.scripts {
      result.scripts =
        scripts.compactMap { script in
          guard let before = saved.scripts.first(where: { $0.id == script.id }),
            let now = current.scripts.first(where: { $0.id == script.id })
          else { return saved.scripts.contains(script) ? nil : script }
          return script.changes(since: before, appliedTo: now)
        }
        + current.scripts.filter { script in
          !(saved.scripts + scripts).contains { $0.id == script.id }
        }
    }
    return result
  }

  /// Text is written after a pause, everything else at once.
  func differsOnlyInText(from saved: RepositorySettings) -> Bool {
    guard scripts.count == saved.scripts.count else { return false }
    var typed = saved
    for hook in [\Self.setupScript, \.archiveScript, \.deleteScript, \.openFileScript] {
      typed[keyPath: hook] = self[keyPath: hook]
    }
    for (index, script) in scripts.enumerated() {
      typed.scripts[index].name = script.name
      typed.scripts[index].command = script.command
    }
    return typed == self
  }
}

extension ScriptDefinition {
  /// `current` with what differs between `saved` and this.
  func changes(since saved: ScriptDefinition, appliedTo current: ScriptDefinition) -> ScriptDefinition {
    var result = current
    if kind != saved.kind { result.kind = kind }
    if name != saved.name { result.name = name }
    if command != saved.command { result.command = command }
    if systemImage != saved.systemImage { result.systemImage = systemImage }
    if tintColor != saved.tintColor { result.tintColor = tintColor }
    return result
  }
}
