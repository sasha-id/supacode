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
    public var globalDefaultWorktreeBaseDirectoryPath: String?
    public var globalCopyIgnoredOnWorktreeCreate: Bool = false
    public var globalCopyUntrackedOnWorktreeCreate: Bool = false
    public var globalPullRequestMergeStrategy: PullRequestMergeStrategy = .merge
    public var globalMergedWorktreeAction: MergedWorktreeAction = .ignore
    public var isBareRepository = false
    public var branchOptions: [String] = []
    public var defaultWorktreeBaseRef = "origin/main"
    public var isBranchDataLoaded = false

    public var exampleWorktreePath: String {
      SupacodePaths.exampleWorktreePath(
        for: rootURL,
        globalDefaultPath: globalDefaultWorktreeBaseDirectoryPath,
        repositoryOverridePath: settings.worktreeBaseDirectoryPath,
        branchName: "**/*"
      )
    }

    @Presents public var alert: AlertState<Alert>?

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
      isBareRepository: Bool = false,
      branchOptions: [String] = [],
      defaultWorktreeBaseRef: String = "origin/main",
      isBranchDataLoaded: Bool = false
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
      self.branchOptions = branchOptions
      self.defaultWorktreeBaseRef = defaultWorktreeBaseRef
      self.isBranchDataLoaded = isBranchDataLoaded
    }
  }

  @CasePathable
  public enum Alert: Equatable {
    case confirmRemoveScript(ScriptDefinition.ID)
  }

  public enum Action: BindableAction {
    case task
    case bareRepositoryChecked(Bool)
    case branchDataLoaded([String], defaultBaseRef: String)
    case addScript(ScriptKind)
    case removeScript(ScriptDefinition.ID)
    case alert(PresentationAction<Alert>)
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
        let rootURL = state.rootURL
        let isGitRepository = state.isGitRepository
        let gitClient = gitClient
        return .run { send in
          // Folders don't expose the general settings page, so skip
          // the git-only queries (`isBareRepository`, `branchRefs`,
          // `automaticWorktreeBaseRef`) that would otherwise log
          // subprocess warnings against a non-git directory.
          guard isGitRepository else {
            await send(.branchDataLoaded([], defaultBaseRef: "HEAD"))
            return
          }
          await send(.bareRepositoryChecked((try? await gitClient.isBareRepository(rootURL)) ?? false))
          let branches: [String]
          do {
            branches = try await gitClient.branchRefs(rootURL)
          } catch {
            let rootPath = rootURL.path(percentEncoded: false)
            SupaLogger("Settings").warning(
              "Branch refs failed for \(rootPath): \(error.localizedDescription)"
            )
            branches = []
          }
          let defaultBaseRef = await gitClient.automaticWorktreeBaseRef(rootURL) ?? "HEAD"
          await send(.branchDataLoaded(branches, defaultBaseRef: defaultBaseRef))
        }

      case .bareRepositoryChecked(let isBare):
        state.isBareRepository = isBare
        return .none

      case .branchDataLoaded(let branches, let defaultBaseRef):
        state.defaultWorktreeBaseRef = defaultBaseRef
        var options = branches
        if !options.contains(defaultBaseRef) {
          options.append(defaultBaseRef)
        }
        if let selected = state.settings.worktreeBaseRef, !options.contains(selected) {
          options.append(selected)
        }
        state.branchOptions = options
        state.isBranchDataLoaded = true
        return .none

      case .addScript(let kind):
        // Predefined kinds are unique; reject duplicates.
        guard kind == .custom || !state.settings.scripts.contains(where: { $0.kind == kind }) else {
          return .none
        }
        state.settings.scripts.append(ScriptDefinition(kind: kind))
        return persistAndNotify(state: &state)

      case .removeScript(let id):
        guard let script = state.settings.scripts.first(where: { $0.id == id }) else { return .none }
        state.alert = AlertState {
          TextState("Remove \"\(script.displayName)\" script?")
        } actions: {
          ButtonState(role: .destructive, action: .confirmRemoveScript(id)) {
            TextState("Remove")
          }
          ButtonState(role: .cancel) {
            TextState("Cancel")
          }
        } message: {
          TextState(
            "This action cannot be undone. Any running instance keeps running in its terminal "
              + "tab until you close it manually."
          )
        }
        return .none

      case .alert(.presented(.confirmRemoveScript(let id))):
        state.alert = nil
        state.settings.scripts.removeAll { $0.id == id }
        return persistAndNotify(state: &state)

      case .alert:
        return .none

      case .binding:
        if state.isBareRepository {
          state.settings.copyIgnoredOnWorktreeCreate = nil
          state.settings.copyUntrackedOnWorktreeCreate = nil
        }
        return persistAndNotify(state: &state)

      case .delegate:
        return .none
      }
    }
    .ifLet(\.$alert, action: \.alert)
  }

  /// Persists the current settings and notifies the delegate.
  private func persistAndNotify(state: inout State) -> Effect<Action> {
    let rootURL = state.rootURL
    let host = state.host
    let typedPath = state.settings.worktreeBaseDirectoryPath
    var normalizedSettings = state.settings
    if typedPath != state.savedSettings.worktreeBaseDirectoryPath {
      normalizedSettings.worktreeBaseDirectoryPath = SupacodePaths.normalizedWorktreeBaseDirectoryPath(
        typedPath, repositoryRootURL: rootURL)
    }
    // A pull, an agent or the editor menu may have changed the file since the page read it.
    let current = RepositorySettingsKey(rootURL: rootURL, host: host).currentSettings()
    let merged = normalizedSettings.changes(since: state.savedSettings, appliedTo: current)
    @Shared(.repositorySettings(rootURL, host: host)) var repositorySettings
    $repositorySettings.withLock { $0 = merged }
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
