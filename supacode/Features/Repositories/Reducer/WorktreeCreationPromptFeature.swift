import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

@Reducer
struct WorktreeCreationPromptFeature {
  struct RepositoryChoice: Equatable, Identifiable {
    let id: Repository.ID
    let title: String
  }

  /// What is wrong, shown under its field; without a field it stands at the top.
  struct Problem: Equatable {
    enum Field { case name, folder }
    var field: Field?
    var message: String
  }

  /// The worktree this sheet started and is not closed for.
  struct Creation: Equatable {
    let id: Worktree.ID
    let name: String
    var hasFailed = false
  }

  /// What the main button does.
  enum Step: Equatable {
    case create, openExistingBranch, showWorktree

    var title: String {
      switch self {
      case .create: "Create"
      case .openExistingBranch: "Open Existing Branch"
      case .showWorktree: "Show Worktree"
      }
    }
  }

  @ObservableState
  struct State: Equatable {
    var repositoryID: Repository.ID
    /// Canonical repository root, used to resolve relative path overrides in the
    /// preview the same way the reducer does (not reconstructed from the ID).
    var repositoryRootURL: URL
    var repositoryName: String
    /// Set for a repository on another computer. Its existing branches cannot be opened.
    var hostAlias: String?
    var repositories: [RepositoryChoice] = []
    /// Set while a command-line request waits for its worktree in this repository.
    var isRepositoryFixed = false
    /// Set when a link opened the sheet, which then is the question to the person.
    var linkQuestion: DeeplinkQuestion?
    /// The resolved auto base ref (e.g. `origin/main`); empty while it loads.
    var automaticBaseRef = ""
    /// Configured remote names, used to classify the selected ref as local or remote.
    var remoteNames: [String] = []
    /// `nil` while loading.
    var branches: BranchList?
    var branchName = ""
    /// Shown in the empty name field and used when it stays empty.
    var suggestedName = ""
    var selectedBaseRef: String?
    /// Upstream tracking for the new branch; `.automatic` leaves it to Git.
    var selectedUpstream: WorktreeUpstreamPreference = .automatic
    var fetchOrigin: Bool
    /// Resolved default base directory; empty while a remote one loads.
    var defaultWorktreeBaseDirectory: String
    /// Leaf folder name override; empty falls back to the branch name.
    var worktreeNameOverride = ""
    /// Parent directory override; empty falls back to `defaultWorktreeBaseDirectory`.
    var worktreePathOverride = ""
    var showAdvancedOptions = false
    var addsAnother = false
    var problem: Problem?
    var isValidating = false
    /// Where the current branch name stands, checked as it is typed; `nil` while unknown.
    var branchAvailability: GitBranchAvailability?
    var creation: Creation?
    /// The failed creation this sheet was reopened from. Its row stays until the next try starts.
    var failedCreationID: Worktree.ID?

    /// An edit of one of them clears the last problem.
    fileprivate var texts: [String] { [branchName, worktreeNameOverride, worktreePathOverride] }
    private var typedName: String { branchName.trimmingCharacters(in: .whitespacesAndNewlines) }
    var usesSuggestedName: Bool { typedName.isEmpty }
    /// The name the worktree gets.
    var resolvedBranchName: String { usesSuggestedName ? suggestedName : typedName }

    var step: Step {
      switch branchAvailability {
      case .reusable: .openExistingBranch
      case .checkedOut: .showWorktree
      case .absent, nil: .create
      }
    }

    var nameProblem: String? {
      problem(under: .name) ?? BranchNameRules.problem(in: typedName)
    }

    var folderProblem: String? {
      problem(under: .folder) ?? WorktreePlacementOverride.nameValidationError(worktreeNameOverride)
    }

    /// A chosen branch that is not there stays chosen, so that nothing starts from another one unnoticed.
    var baseRefProblem: String? {
      guard let branches, step != .openExistingBranch, let ref = selectedBaseRef, ref != automaticBaseRef,
        !branches.contains(ref)
      else { return nil }
      return GitReferenceQueries.localBranchName(fromRemoteRef: ref, remoteNames: remoteNames) == nil
        ? "This branch was not found. Pick another one."
        : "This branch is no longer on the server. Pick another one."
    }

    var upstreamProblem: String? {
      // The list has short names only, so the creation checks a qualified one.
      guard let branches, step != .openExistingBranch, case .branch(let ref) = selectedUpstream,
        !ref.hasPrefix("refs/"), !branches.contains(ref)
      else { return nil }
      return "This branch was not found. Pick another one."
    }

    /// Something was typed or is being submitted, so no other request may take the sheet over.
    var isInUse: Bool {
      isValidating || !usesSuggestedName || !worktreeNameOverride.isEmpty || !worktreePathOverride.isEmpty
    }

    func problem(under field: Problem.Field?) -> String? {
      problem.flatMap { $0.field == field ? $0.message : nil }
    }

    var isStepDisabled: Bool {
      isValidating || nameProblem != nil || folderProblem != nil || baseRefProblem != nil || upstreamProblem != nil
    }

    /// Where the worktree will be, mirroring the reducer's resolution.
    var locationPreview: String {
      guard let hostAlias else {
        let folder = SupacodePaths.previewWorktreeDirectory(
          defaultBaseDirectory: URL(filePath: defaultWorktreeBaseDirectory, directoryHint: .isDirectory),
          repositoryRootURL: repositoryRootURL,
          nameOverride: worktreeNameOverride,
          pathOverride: worktreePathOverride,
          branchName: resolvedBranchName
        )
        return Self.displayPath(folder.path(percentEncoded: false))
      }
      let name = worktreeNameOverride.trimmingCharacters(in: .whitespacesAndNewlines)
      let typedParent = worktreePathOverride.trimmingCharacters(in: .whitespacesAndNewlines)
      let parent = typedParent.isEmpty ? defaultWorktreeBaseDirectory : typedParent
      let separator = parent.isEmpty || parent.hasSuffix("/") ? "" : "/"
      return "\(hostAlias):\(parent)\(separator)\(name.isEmpty ? resolvedBranchName : name)"
    }

    var parentFolderPlaceholder: String {
      hostAlias == nil ? Self.displayPath(defaultWorktreeBaseDirectory) : defaultWorktreeBaseDirectory
    }

    /// `~` for the home folder, no slash at the end.
    private static func displayPath(_ path: String) -> String {
      (path as NSString).abbreviatingWithTildeInPath
    }

    var baseRefLabel: String {
      if let selectedBaseRef, !selectedBaseRef.isEmpty { return selectedBaseRef }
      return automaticBaseRef.isEmpty ? "Default branch" : automaticBaseRef
    }

    /// Whether the effective base ref has no remote to fetch from. A name-prefix heuristic: a tag, SHA or
    /// HEAD counts as local too, which is exactly when there is nothing to fetch.
    var isSelectedBaseRefLocal: Bool {
      GitReferenceQueries.localBranchName(
        fromRemoteRef: selectedBaseRef ?? automaticBaseRef, remoteNames: remoteNames) == nil
    }

    /// Unknown until the remotes are loaded; the creation then finds out itself.
    var isFetchOriginDisabled: Bool {
      !automaticBaseRef.isEmpty && isSelectedBaseRefLocal
    }

    /// Records a check of `branch`, unless the field holds another name by now.
    mutating func setBranchAvailability(_ availability: GitBranchAvailability?, for branch: String) {
      guard typedName == branch else { return }
      branchAvailability = availability
    }

    mutating func suggestName(excluding taken: Set<String>) {
      suggestedName = WorktreeNameGenerator.suggestion(excluding: taken.union(branches?.names ?? [])) ?? ""
    }

    /// Takes over what belongs to another repository; what was typed stays.
    mutating func move(to other: Self) {
      repositoryID = other.repositoryID
      repositoryRootURL = other.repositoryRootURL
      repositoryName = other.repositoryName
      hostAlias = other.hostAlias
      automaticBaseRef = other.automaticBaseRef
      remoteNames = other.remoteNames
      branches = other.branches
      suggestedName = other.suggestedName
      selectedBaseRef = other.selectedBaseRef
      defaultWorktreeBaseDirectory = other.defaultWorktreeBaseDirectory
      problem = nil
      isValidating = false
      branchAvailability = nil
    }

    /// Empties the sheet for the next worktree; where it starts and which folder it goes to stay.
    mutating func startNext(after creation: Creation?, excluding taken: Set<String>) {
      branchName = ""
      worktreeNameOverride = ""
      linkQuestion = nil
      selectedUpstream = .automatic
      problem = nil
      isValidating = false
      branchAvailability = nil
      failedCreationID = nil
      self.creation = creation
      suggestName(excluding: taken)
    }
  }

  enum Action: BindableAction, Equatable {
    case binding(BindingAction<State>)
    case repositorySelected(Repository.ID)
    case checkBranch
    case branchAvailabilityLoaded(branch: String, GitBranchAvailability?)
    /// The folder new worktrees go to on another computer.
    case parentFolderLoaded(String)
    case baseRefSelected(String?)
    case upstreamSelected(WorktreeUpstreamPreference)
    case cancelButtonTapped
    case createButtonTapped
    case delegate(Delegate)
  }

  @CasePathable
  enum Delegate: Equatable {
    case cancel
    case selectRepository(Repository.ID)
    case showWorktree(branch: String)
    case submit(
      repositoryID: Repository.ID,
      branchName: String,
      baseRef: String?,
      upstream: WorktreeUpstreamPreference,
      fetchOrigin: Bool,
      placement: WorktreePlacementOverride,
      reuseExistingBranch: Bool = false
    )
  }

  private nonisolated enum CancelID: Hashable, Sendable { case branchCheck }

  @Dependency(GitClientDependency.self) private var gitClient
  @Dependency(\.continuousClock) private var clock

  var body: some Reducer<State, Action> {
    BindingReducer()
      // A text field writes its unchanged text back when it gets the focus.
      .onChange(of: \.texts) { _, _ in
        Reduce { state, _ in
          state.problem = nil
          return .none
        }
      }
      .onChange(of: \.branchName) { _, _ in
        Reduce { state, _ in
          state.branchAvailability = nil
          return checkBranch(state)
        }
      }
    Reduce { state, action in
      switch action {
      case .binding(\.showAdvancedOptions):
        // What is wrong stays in sight.
        if state.folderProblem != nil || state.upstreamProblem != nil { state.showAdvancedOptions = true }
        return .none

      case .binding:
        return .none

      case .repositorySelected(let id):
        guard id != state.repositoryID else { return .none }
        return .send(.delegate(.selectRepository(id)))

      case .checkBranch:
        return checkBranch(state)

      case .branchAvailabilityLoaded(let branch, let availability):
        state.setBranchAvailability(availability, for: branch)
        return .none

      case .parentFolderLoaded(let path):
        state.defaultWorktreeBaseDirectory = path
        return .none

      case .baseRefSelected(let ref):
        state.selectedBaseRef = ref
        state.problem = nil
        return .none

      case .upstreamSelected(let upstream):
        state.selectedUpstream = upstream
        state.problem = nil
        return .none

      case .cancelButtonTapped:
        return .send(.delegate(.cancel))

      case .createButtonTapped:
        return submit(&state)

      case .delegate:
        return .none
      }
    }
  }

  private func submit(_ state: inout State) -> Effect<Action> {
    guard !state.isValidating else { return .none }
    let name = state.resolvedBranchName
    let step = state.step
    guard step != .showWorktree else { return .send(.delegate(.showWorktree(branch: name))) }
    guard !name.isEmpty else {
      state.problem = Problem(field: .name, message: "Type a name.")
      return .none
    }
    if let message = BranchNameRules.problemWhenDone(in: name) {
      state.problem = Problem(field: .name, message: message)
      return .none
    }
    guard state.folderProblem == nil else {
      state.showAdvancedOptions = true
      return .none
    }
    let isReusing = step == .openExistingBranch
    guard state.baseRefProblem == nil, state.upstreamProblem == nil else { return .none }
    state.problem = nil
    let nameOverride = state.worktreeNameOverride.trimmingCharacters(in: .whitespacesAndNewlines)
    let pathOverride = state.worktreePathOverride.trimmingCharacters(in: .whitespacesAndNewlines)
    // The parent checks the submitted name again.
    let submit: Effect<Action> = .send(
      .delegate(
        .submit(
          repositoryID: state.repositoryID,
          branchName: name,
          baseRef: state.selectedBaseRef,
          upstream: state.selectedUpstream,
          fetchOrigin: state.fetchOrigin && !state.isFetchOriginDisabled && !isReusing,
          placement: WorktreePlacementOverride(
            name: nameOverride.isEmpty ? nil : nameOverride,
            path: pathOverride.isEmpty ? nil : pathOverride
          ),
          reuseExistingBranch: isReusing
        )
      )
    )
    return .merge(.cancel(id: CancelID.branchCheck), submit)
  }

  /// Looks the typed name up once typing pauses, so that the sheet can offer the branch or its worktree.
  private func checkBranch(_ state: State) -> Effect<Action> {
    let branch = state.resolvedBranchName
    guard state.hostAlias == nil, !state.usesSuggestedName, BranchNameRules.problemWhenDone(in: branch) == nil else {
      return .cancel(id: CancelID.branchCheck)
    }
    let rootURL = state.repositoryRootURL
    return .run { [clock, gitClient] send in
      try await clock.sleep(for: .milliseconds(250))
      let availability = try? await gitClient.branchAvailability(branch, rootURL)
      await send(.branchAvailabilityLoaded(branch: branch, availability))
    }
    .cancellable(id: CancelID.branchCheck, cancelInFlight: true)
  }
}
