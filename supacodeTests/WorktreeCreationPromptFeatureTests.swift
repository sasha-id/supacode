import ComposableArchitecture
import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct WorktreeCreationPromptFeatureTests {
  private func makeState(
    automaticBaseRef: String = "origin/main",
    remoteNames: [String] = ["origin"],
    selectedBaseRef: String? = nil,
    defaultWorktreeBaseDirectory: String = "/tmp/repo/.worktrees"
  ) -> WorktreeCreationPromptFeature.State {
    WorktreeCreationPromptFeature.State(
      repositoryID: "/tmp/repo/",
      repositoryRootURL: URL(fileURLWithPath: "/tmp/repo"),
      repositoryName: "repo",
      automaticBaseRef: automaticBaseRef,
      remoteNames: remoteNames,
      selectedBaseRef: selectedBaseRef,
      fetchOrigin: true,
      defaultWorktreeBaseDirectory: defaultWorktreeBaseDirectory
    )
  }

  @Test func baseRefSelectedUpdatesSelectionAndClearsValidation() async {
    var state = makeState()
    state.problem = .init(message: "stale")
    let store = TestStore(initialState: state) {
      WorktreeCreationPromptFeature()
    }

    await store.send(.baseRefSelected("origin/feature")) {
      $0.selectedBaseRef = "origin/feature"
      $0.problem = nil
    }
    await store.send(.baseRefSelected(nil)) {
      $0.selectedBaseRef = nil
    }
  }

  @Test func onlyARealEditClearsTheProblem() async {
    var state = makeState()
    state.worktreePathOverride = "/tmp/a"
    state.problem = .init(message: "stale")
    let store = TestStore(initialState: state) {
      WorktreeCreationPromptFeature()
    }

    // What a field does when it gets the focus.
    await store.send(.binding(.set(\.branchName, "")))
    await store.send(.binding(.set(\.worktreePathOverride, "/tmp/a")))
    await store.send(.binding(.set(\.worktreePathOverride, "/tmp/b"))) {
      $0.worktreePathOverride = "/tmp/b"
      $0.problem = nil
    }
  }

  @Test func baseRefLabelPrefersSelectionThenAuto() {
    #expect(makeState(selectedBaseRef: nil).baseRefLabel == "origin/main")
    #expect(makeState(selectedBaseRef: "dev").baseRefLabel == "dev")
    #expect(makeState(automaticBaseRef: "", selectedBaseRef: nil).baseRefLabel == "Default branch")
  }

  @Test func isSelectedBaseRefLocalClassifiesRemoteVsLocal() {
    // Auto resolves to the remote default -> not local.
    #expect(makeState(selectedBaseRef: nil).isSelectedBaseRefLocal == false)
    // A remote-tracking ref -> not local.
    #expect(makeState(selectedBaseRef: "origin/feature").isSelectedBaseRefLocal == false)
    // A local branch -> local.
    #expect(makeState(selectedBaseRef: "main").isSelectedBaseRefLocal == true)
    // Auto resolving to a local branch (no remotes) -> local.
    #expect(
      makeState(automaticBaseRef: "main", remoteNames: [], selectedBaseRef: nil)
        .isSelectedBaseRefLocal == true
    )
  }

  @Test func upstreamSelectedUpdatesSelectionAndClearsValidation() async {
    var state = makeState()
    state.problem = .init(message: "stale")
    let store = TestStore(initialState: state) {
      WorktreeCreationPromptFeature()
    }

    await store.send(.upstreamSelected(.branch("origin/feature"))) {
      $0.selectedUpstream = .branch("origin/feature")
      $0.problem = nil
    }
    await store.send(.upstreamSelected(.unset)) {
      $0.selectedUpstream = .unset
    }
    await store.send(.upstreamSelected(.automatic)) {
      $0.selectedUpstream = .automatic
    }
  }

  @Test func createButtonTappedThreadsSelectedUpstream() async {
    var state = makeState(selectedBaseRef: "origin/dev")
    state.selectedUpstream = .branch("origin/feature")
    let store = TestStore(initialState: state) {
      WorktreeCreationPromptFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
    }

    await store.send(.set(\.branchName, "feature/new")) {
      $0.branchName = "feature/new"
    }
    await store.send(.createButtonTapped)
    await store.receive(
      .delegate(
        .submit(
          repositoryID: "/tmp/repo/",
          branchName: "feature/new",
          baseRef: "origin/dev",
          upstream: .branch("origin/feature"),
          fetchOrigin: true,
          placement: WorktreePlacementOverride(name: nil, path: nil)
        )
      )
    )
  }

  @Test func createButtonTappedThreadsSelectedBaseRef() async {
    let store = TestStore(initialState: makeState(selectedBaseRef: "origin/dev")) {
      WorktreeCreationPromptFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
    }

    await store.send(.set(\.branchName, "feature/new")) {
      $0.branchName = "feature/new"
    }
    await store.send(.createButtonTapped)
    await store.receive(
      .delegate(
        .submit(
          repositoryID: "/tmp/repo/",
          branchName: "feature/new",
          baseRef: "origin/dev",
          upstream: .automatic,
          fetchOrigin: true,
          placement: WorktreePlacementOverride(name: nil, path: nil)
        )
      )
    )
  }

  @Test func createButtonTappedForcesFetchOffForLocalBaseRef() async {
    // fetchOrigin is true but the selected ref is local: submit must coerce it
    // off to match the disabled toggle (there is nothing to fetch).
    let store = TestStore(initialState: makeState(selectedBaseRef: "main")) {
      WorktreeCreationPromptFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
    }

    await store.send(.set(\.branchName, "feature/new")) {
      $0.branchName = "feature/new"
    }
    await store.send(.createButtonTapped)
    await store.receive(
      .delegate(
        .submit(
          repositoryID: "/tmp/repo/",
          branchName: "feature/new",
          baseRef: "main",
          upstream: .automatic,
          fetchOrigin: false,
          placement: WorktreePlacementOverride(name: nil, path: nil)
        )
      )
    )
  }

  @Test func createButtonTappedThreadsTrimmedPlacementOverrides() async {
    let store = TestStore(initialState: makeState(selectedBaseRef: "origin/dev")) {
      WorktreeCreationPromptFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
    }

    await store.send(.set(\.branchName, "feature/new")) {
      $0.branchName = "feature/new"
    }
    await store.send(.set(\.worktreeNameOverride, "  feature_new  ")) {
      $0.worktreeNameOverride = "  feature_new  "
    }
    await store.send(.set(\.worktreePathOverride, " ~/Repos ")) {
      $0.worktreePathOverride = " ~/Repos "
    }
    await store.send(.createButtonTapped)
    await store.receive(
      .delegate(
        .submit(
          repositoryID: "/tmp/repo/",
          branchName: "feature/new",
          baseRef: "origin/dev",
          upstream: .automatic,
          fetchOrigin: true,
          placement: WorktreePlacementOverride(
            name: "feature_new",
            path: "~/Repos"
          )
        )
      )
    )
  }

  @Test func createButtonTappedRejectsNameOverrideWithSlash() async {
    var state = makeState()
    state.branchName = "feature/new"
    state.worktreeNameOverride = "../escape"
    let store = TestStore(initialState: state) {
      WorktreeCreationPromptFeature()
    }

    await store.send(.createButtonTapped) {
      $0.showAdvancedOptions = true
    }
  }

  @Test func createButtonTappedRejectsDotDotNameOverride() async {
    var state = makeState()
    state.branchName = "feature/new"
    state.worktreeNameOverride = ".."
    let store = TestStore(initialState: state) {
      WorktreeCreationPromptFeature()
    }

    await store.send(.createButtonTapped) {
      $0.showAdvancedOptions = true
    }
  }

  @Test func createButtonTappedRejectsDotGitNameOverride() async {
    var state = makeState()
    state.branchName = "feature/new"
    state.worktreeNameOverride = ".GIT"
    let store = TestStore(initialState: state) {
      WorktreeCreationPromptFeature()
    }

    await store.send(.createButtonTapped) {
      $0.showAdvancedOptions = true
    }
  }

  @Test func createButtonTappedRejectsBackslashNameOverride() async {
    var state = makeState()
    state.branchName = "feature/new"
    state.worktreeNameOverride = #"foo\bar"#
    let store = TestStore(initialState: state) {
      WorktreeCreationPromptFeature()
    }

    await store.send(.createButtonTapped) {
      $0.showAdvancedOptions = true
    }
  }

  @Test func advancedStaysOpenWhileAFieldInItIsWrong() async {
    var state = makeState()
    state.showAdvancedOptions = true
    state.worktreeNameOverride = ".."
    state.branches = BranchList(GitBranchInventory(localBranches: ["main"]))
    let store = TestStore(initialState: state) { WorktreeCreationPromptFeature() }

    await store.send(.set(\.showAdvancedOptions, false))
    #expect(store.state.showAdvancedOptions)
    await store.send(.set(\.worktreeNameOverride, "")) { $0.worktreeNameOverride = "" }
    await store.send(.upstreamSelected(.branch("gone"))) { $0.selectedUpstream = .branch("gone") }
    await store.send(.set(\.showAdvancedOptions, false))
    #expect(store.state.showAdvancedOptions)
    await store.send(.upstreamSelected(.automatic)) { $0.selectedUpstream = .automatic }
    await store.send(.set(\.showAdvancedOptions, false)) { $0.showAdvancedOptions = false }
  }

  @Test func nameValidationErrorAcceptsValidLeafAndEmpty() {
    #expect(WorktreePlacementOverride.nameValidationError(nil) == nil)
    #expect(WorktreePlacementOverride.nameValidationError("   ") == nil)
    #expect(WorktreePlacementOverride.nameValidationError("feature_foo") == nil)
    #expect(WorktreePlacementOverride.nameValidationError(".gitignore") == nil)
  }

  @Test func locationPreviewFallsBackToBaseAndBranch() {
    var state = makeState(defaultWorktreeBaseDirectory: "/tmp/repo/.worktrees")
    state.branchName = "feature/foo"
    #expect(state.locationPreview == "/tmp/repo/.worktrees/feature/foo")
  }

  @Test func locationPreviewUsesNameOverride() {
    var state = makeState(defaultWorktreeBaseDirectory: "/tmp/repo/.worktrees")
    state.branchName = "feature/foo"
    state.worktreeNameOverride = "feature_foo"
    #expect(state.locationPreview == "/tmp/repo/.worktrees/feature_foo")
  }

  @Test func existingBranchOffersOpen() async {
    let clock = TestClock()
    let checked = LockIsolated<[String]>([])
    let store = TestStore(initialState: makeState()) {
      WorktreeCreationPromptFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.gitClient.branchAvailability = { branch, _ in
        checked.withValue { $0.append(branch) }
        return .reusable
      }
    }

    await store.send(.set(\.branchName, "feature")) {
      $0.branchName = "feature"
    }
    #expect(store.state.step == .create)
    await store.send(.set(\.branchName, "feature/x")) {
      $0.branchName = "feature/x"
    }
    await clock.advance(by: .milliseconds(250))
    await store.receive(\.branchAvailabilityLoaded) {
      $0.branchAvailability = .reusable
    }
    #expect(checked.value == ["feature/x"])
    #expect(store.state.step == .openExistingBranch)

    // Return in the field writes the same name again, which must not drop what is known.
    await store.send(.set(\.branchName, "feature/x"))
    await store.send(.createButtonTapped)
    await store.receive(
      .delegate(
        .submit(
          repositoryID: "/tmp/repo/",
          branchName: "feature/x",
          baseRef: nil,
          upstream: .automatic,
          fetchOrigin: false,
          placement: WorktreePlacementOverride(name: nil, path: nil),
          reuseExistingBranch: true
        )
      )
    )
  }

  @Test(arguments: [GitBranchAvailability.absent, .checkedOut(worktreePath: "/tmp/busy")])
  func reuseIsNotOfferedForAnyOtherName(_ availability: GitBranchAvailability) async {
    var state = makeState()
    state.branchName = "feature/x"
    let store = TestStore(initialState: state) {
      WorktreeCreationPromptFeature()
    }

    await store.send(.branchAvailabilityLoaded(branch: "feature/x", availability)) {
      $0.branchAvailability = availability
    }
    #expect(store.state.step != .openExistingBranch)
  }

  @Test func anotherNameDropsWhatIsKnownAndIgnoresTheOldResult() async {
    var state = makeState()
    state.branchName = "feature/x"
    state.branchAvailability = .reusable
    let store = TestStore(initialState: state) {
      WorktreeCreationPromptFeature()
    }

    await store.send(.set(\.branchName, "")) {
      $0.branchName = ""
      $0.branchAvailability = nil
    }
    await store.send(.branchAvailabilityLoaded(branch: "feature/x", .reusable))
  }

  @Test func remoteRepositoriesNeverCheckForReuse() async {
    var state = makeState()
    state.hostAlias = "build-box"
    let store = TestStore(initialState: state) {
      WorktreeCreationPromptFeature()
    }

    await store.send(.set(\.branchName, "feature/x")) {
      $0.branchName = "feature/x"
    }
  }

  @Test func blankUsesSuggestion() async {
    var state = makeState()
    state.suggestedName = "swift-otter"
    #expect(state.locationPreview == "/tmp/repo/.worktrees/swift-otter")
    let store = TestStore(initialState: state) {
      WorktreeCreationPromptFeature()
    }

    await store.send(.createButtonTapped)
    await store.receive(
      .delegate(
        .submit(
          repositoryID: "/tmp/repo/",
          branchName: "swift-otter",
          baseRef: nil,
          upstream: .automatic,
          fetchOrigin: true,
          placement: WorktreePlacementOverride(name: nil, path: nil)
        )
      )
    )
  }

  @Test func dotsDisableTheButtonAndSayWhy() {
    var state = makeState()
    state.branchName = "feature/print..view"
    #expect(state.nameProblem == "A branch name cannot contain two dots in a row.")
    #expect(state.isStepDisabled)
  }

  @Test func anUnfinishedNameIsRefusedOnlyWhenUsed() async {
    var state = makeState()
    state.branchName = "feature/"
    #expect(!state.isStepDisabled)
    let store = TestStore(initialState: state) {
      WorktreeCreationPromptFeature()
    }

    await store.send(.createButtonTapped) {
      $0.problem = .init(field: .name, message: "A branch name cannot end with a slash.")
    }
  }

  @Test func existingBranchWithWorktree() async {
    var state = makeState()
    state.branchName = "feature/x"
    state.branchAvailability = .checkedOut(worktreePath: "/tmp/busy")
    let store = TestStore(initialState: state) {
      WorktreeCreationPromptFeature()
    }

    await store.send(.createButtonTapped)
    await store.receive(.delegate(.showWorktree(branch: "feature/x")))
  }

  @Test func aMissingBaseStopsTheCreationUntilAnotherIsPicked() async {
    var state = makeState(selectedBaseRef: "origin/gone")
    state.branches = BranchList(
      GitBranchInventory(
        localBranches: ["main"],
        remotes: [
          GitRemoteBranchGroup(name: "origin", branches: ["main"])
        ]))
    #expect(state.baseRefProblem == "This branch is no longer on the server. Pick another one.")
    #expect(state.isStepDisabled)
    let store = TestStore(initialState: state) {
      WorktreeCreationPromptFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
    }

    await store.send(.set(\.branchName, "feature/x")) {
      $0.branchName = "feature/x"
    }
    await store.send(.createButtonTapped)
    await store.send(.baseRefSelected("origin/main")) {
      $0.selectedBaseRef = "origin/main"
    }
    await store.send(.createButtonTapped)
    await store.receive(\.delegate.submit)
  }

  @Test func remotePathNamesTheComputer() async {
    var state = makeState(defaultWorktreeBaseDirectory: "")
    state.hostAlias = "build-box"
    state.branchName = "feature/early-stopping"
    let store = TestStore(initialState: state) {
      WorktreeCreationPromptFeature()
    }

    await store.send(.parentFolderLoaded("/home/me/worktrees/")) {
      $0.defaultWorktreeBaseDirectory = "/home/me/worktrees/"
    }
    #expect(store.state.locationPreview == "build-box:/home/me/worktrees/feature/early-stopping")
    await store.send(.set(\.worktreePathOverride, "~/other")) {
      $0.worktreePathOverride = "~/other"
    }
    #expect(store.state.locationPreview == "build-box:~/other/feature/early-stopping")
  }
}
