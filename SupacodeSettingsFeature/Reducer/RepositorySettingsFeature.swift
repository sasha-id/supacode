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
    /// Exactly these, as he sees them.
    case reset([SettingOverride])
    case removeScript(ScriptDefinition)
    case removeOpenFileScript

    public var id: String {
      switch self {
      case .reset: "reset"
      case .removeScript(let script): script.id.uuidString
      case .removeOpenFileScript: "openFileScript"
      }
    }
  }

  public enum Action: BindableAction {
    case task
    case bareRepositoryChecked(Bool)
    case branchDataLoaded([String], defaultBaseRef: String)
    case branchDataFailed
    case loadBranchesAgain
    /// The file may have changed while he was in another window.
    case windowActivated
    /// `since` is what the page had saved when the file was read.
    case fileRead(RepositorySettings, RepositorySettingsFile, since: RepositorySettings)
    case reset(SettingOverride)
    case resetAll
    case questionAnswered(Bool)
    case filesToCopyChosen(ignored: Bool, untracked: Bool)
    case worktreeFolderEntered(String)
    case worktreeFolderChecked(String, isUsable: Bool)
    case addScript(ScriptKind)
    case removeScript(ScriptDefinition.ID)
    case delegate(Delegate)
    case binding(BindingAction<State>)
  }

  @CasePathable
  public enum Delegate: Equatable {
    case settingsChanged(URL, host: RemoteHost?)
  }

  @Dependency(RepositorySettingsGitClient.self) private var gitClient

  public init() {}

  public var body: some Reducer<State, Action> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      // The settings themselves come with the state, so a late answer from Git cannot undo an edit.
      case .task:
        return .merge(readFile(state), loadBranches(&state))

      case .loadBranchesAgain:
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
        state.settings = settings
        state.savedSettings = settings
        return .send(.delegate(.settingsChanged(state.rootURL, host: state.host)))

      case .reset(.openFiles):
        state.question = .removeOpenFileScript
        return .none

      case .reset(let setting):
        state.refusedWorktreeFolder = nil
        setting.reset(&state.settings)
        return persistAndNotify(state: &state)

      case .resetAll:
        // Scripts stay.
        let settings = SettingOverride.overridden(in: state).filter { $0 != .openFiles }
        guard !settings.isEmpty else { return .none }
        state.question = .reset(settings)
        return .none

      case .questionAnswered(let isApproved):
        guard let question = state.question else { return .none }
        state.question = nil
        guard isApproved else { return .none }
        switch question {
        case .reset(let settings):
          state.refusedWorktreeFolder = nil
          for setting in settings { setting.reset(&state.settings) }
        case .removeScript(let script): state.settings.scripts.removeAll { $0.isSameScript(as: script) }
        case .removeOpenFileScript: SettingOverride.openFiles.reset(&state.settings)
        }
        return persistAndNotify(state: &state)

      case .filesToCopyChosen(let ignored, let untracked):
        state.settings.copyIgnoredOnWorktreeCreate = ignored
        state.settings.copyUntrackedOnWorktreeCreate = untracked
        return persistAndNotify(state: &state)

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
        return persistAndNotify(state: &state)

      case .addScript(let kind):
        // Predefined kinds are unique; reject duplicates.
        guard kind == .custom || !state.settings.scripts.contains(where: { $0.kind == kind }) else {
          return .none
        }
        state.settings.scripts.append(ScriptDefinition(kind: kind))
        return persistAndNotify(state: &state)

      case .removeScript(let id):
        guard let script = state.settings.scripts.first(where: { $0.id == id }) else { return .none }
        state.question = .removeScript(script)
        return .none

      case .binding:
        return persistAndNotify(state: &state)

      case .delegate:
        return .none
      }
    }
  }

  private nonisolated enum CancelID: Hashable, Sendable {
    case file
    case branches
    case folder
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

  /// Persists the current settings and notifies the delegate. Changes nothing while the file is broken.
  private func persistAndNotify(state: inout State) -> Effect<Action> {
    let rootURL = state.rootURL
    let host = state.host
    let typedPath = state.settings.worktreeBaseDirectoryPath
    var normalizedSettings = state.settings
    if typedPath != state.savedSettings.worktreeBaseDirectoryPath {
      normalizedSettings.worktreeBaseDirectoryPath = SupacodePaths.normalizedWorktreeBaseDirectoryPath(
        typedPath, repositoryRootURL: rootURL)
    }
    let (current, file) = RepositorySettingsKey(rootURL: rootURL, host: host).read()
    state.file = file
    guard !file.isBroken else {
      state.settings = state.savedSettings
      return .none
    }
    // A pull, an agent or the editor menu may have changed the file since the page read it.
    let merged = normalizedSettings.changes(since: state.savedSettings, appliedTo: current)
    @Shared(.repositorySettings(rootURL, host: host)) var repositorySettings
    $repositorySettings.withLock { $0 = merged }
    state.hasFailedToSave = $repositorySettings.saveError != nil
    // The next change tries this one again.
    guard !state.hasFailedToSave else { return .none }
    state.settings = merged
    // The folder stays as it was typed while it means the same.
    if merged.worktreeBaseDirectoryPath == normalizedSettings.worktreeBaseDirectoryPath {
      state.settings.worktreeBaseDirectoryPath = typedPath
    }
    state.savedSettings = merged
    return .send(.delegate(.settingsChanged(rootURL, host: host)))
  }
}

extension RepositorySettings {
  /// `current` with what differs between `saved` and this. Scripts are compared one by one.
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
          saved.scripts.contains(script) ? current.scripts.first { $0.isSameScript(as: script) } : script
        }
        + current.scripts.filter { script in
          !(saved.scripts + scripts).contains { $0.isSameScript(as: script) }
        }
    }
    return result
  }
}

extension ScriptDefinition {
  /// Kinds other than `custom` exist once, and a script from an old file gets a new ID with every read.
  fileprivate func isSameScript(as other: ScriptDefinition) -> Bool {
    id == other.id || (kind != .custom && kind == other.kind)
  }
}
